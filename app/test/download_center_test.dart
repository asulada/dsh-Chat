/// 下载中心（bridge/download_center.dart）回归，2026-12-31。
///
/// 本地 HttpServer 模拟桥的 `GET /api/v1/roots/{id}/content?path=`：支持
/// Range/206、慢速分块发送（用来中途暂停）、中途掐断（模拟断网）与 404，
/// 验证任务登记、暂停/续传、中断恢复、重启扫盘恢复与删除。
library;

import 'dart:convert';
import 'dart:io';

import 'package:dshchat/bridge/download_center.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/large_file_download.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _payload(int size, [int seed = 7]) =>
    List<int>.generate(size, (i) => (i * 31 + seed) & 0xff);

class _Server {
  _Server(this.payload);

  List<int> payload;

  /// 正常发送时每块多少字节、块间延迟多少毫秒（慢速模式用于测试暂停）。
  int chunkSize = 16 * 1024;
  int chunkDelayMs = 0;

  /// 每个应答写到这么多字节就掐断连接；-1 = 正常写完。
  int breakAfter = -1;
  bool failAfterBreak = false;
  bool _dead = false;
  bool notFound = false;
  final List<String?> ranges = [];
  HttpServer? _server;

  Future<String> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handle);
    return 'http://127.0.0.1:${server.port}';
  }

  Future<void> close() async => _server?.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final resp = req.response;
    if (_dead) {
      final socket = await resp.detachSocket(writeHeaders: false);
      socket.destroy();
      return;
    }
    if (notFound) {
      resp
        ..statusCode = 404
        ..write('{"error":{"code":"FILE_404","message":"not found"}}');
      await resp.close();
      return;
    }
    final range = req.headers.value('range');
    ranges.add(range);
    var from = 0;
    if (range != null) {
      final m = RegExp(r'^bytes=(\d+)-$').firstMatch(range);
      if (m == null || int.parse(m.group(1)!) >= payload.length) {
        resp
          ..statusCode = 416
          ..write('{"error":{"code":"RANGE_INVALID","message":"range"}}');
        await resp.close();
        return;
      }
      from = int.parse(m.group(1)!);
      resp.statusCode = 206;
      resp.headers.set(
        'content-range',
        'bytes $from-${payload.length - 1}/${payload.length}',
      );
    } else {
      resp.statusCode = 200;
      resp.headers.set('accept-ranges', 'bytes');
    }
    resp.contentLength = payload.length - from;
    final slice = payload.sublist(from);
    if (breakAfter >= 0) {
      final cut = breakAfter > slice.length ? slice.length : breakAfter;
      if (failAfterBreak) _dead = true;
      breakAfter = -1;
      final socket = await resp.detachSocket(writeHeaders: true);
      if (cut > 0) socket.add(slice.sublist(0, cut));
      await socket.flush();
      socket.destroy();
      return;
    }
    try {
      for (var i = 0; i < slice.length; i += chunkSize) {
        final end = i + chunkSize > slice.length ? slice.length : i + chunkSize;
        resp.add(slice.sublist(i, end));
        await resp.flush();
        if (chunkDelayMs > 0) {
          await Future<void>.delayed(Duration(milliseconds: chunkDelayMs));
        }
      }
      await resp.close();
    } on Object catch (_) {
      // 客户端中途暂停/断开后写已关的连接会抛：测试只关心客户端侧状态。
    }
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('dsh_dl_center_'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  const rootId = 'root-1';
  const wire = 'out/big file.bin';
  const name = 'big file.bin';
  final id = largeFileTargetName(rootId, name);

  test('开始→登记任务→完成；元数据落盘，新实例扫盘恢复为已完成', () async {
    final data = _payload(120 * 1024);
    final srv = _Server(data);
    final url = await srv.start();
    try {
      final center = DownloadCenter(rootDir: dir);
      final gw = GatewayClient(baseUrl: url)..token = 't';
      final got = <int>[];
      final res = await center.start(
        gateway: gw,
        rootId: rootId,
        wirePath: wire,
        name: name,
        mime: 'application/octet-stream',
        expectedBytes: data.length,
        onProgress: (n, total) => got.add(n),
      );
      expect(res.bytes, data.length);
      expect(got.last, data.length);
      expect(center.jobs, hasLength(1));
      final job = center.byId(id)!;
      expect(job.status, DownloadStatus.done);
      expect(job.receivedBytes, data.length);
      expect(job.mime, 'application/octet-stream');
      final meta = File('${dir.path}/downloads/$id.meta.json');
      expect(meta.existsSync(), isTrue);
      expect(
        (jsonDecode(meta.readAsStringSync()) as Map<String, Object?>)['name'],
        'big_file.bin',
      );

      final reopened = DownloadCenter(rootDir: dir);
      await reopened.ensureLoaded();
      expect(reopened.jobs, hasLength(1));
      expect(reopened.byId(id)!.status, DownloadStatus.done);
      expect(reopened.byId(id)!.receivedBytes, data.length);
    } finally {
      await srv.close();
    }
  });

  test('中途暂停：.part 保留、任务已暂停；继续从断点续传直到完成', () async {
    final data = _payload(300 * 1024);
    final srv = _Server(data)
      ..chunkSize = 16 * 1024
      ..chunkDelayMs = 15;
    final url = await srv.start();
    try {
      final center = DownloadCenter(rootDir: dir);
      final gw = GatewayClient(baseUrl: url)..token = 't';
      final fut = center.start(
        gateway: gw,
        rootId: rootId,
        wirePath: wire,
        name: name,
        expectedBytes: data.length,
      );
      // 等到确实有字节落盘再暂停。
      final part = File('${dir.path}/downloads/$id.part');
      for (var i = 0; i < 200 && !(part.existsSync() && part.lengthSync() > 0); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(part.existsSync(), isTrue);
      await center.pause(id);
      await expectLater(fut, throwsA(isA<LargeFileDownloadCancelled>()));
      final job = center.byId(id)!;
      expect(job.status, DownloadStatus.paused);
      final kept = part.lengthSync();
      expect(kept, greaterThan(0));
      expect(kept, lessThan(data.length));
      expect(center.isRunning(id), isFalse);

      srv.chunkDelayMs = 0;
      await center.resume(id, gateway: gw);
      expect(job.status, DownloadStatus.done);
      expect(job.receivedBytes, data.length);
      final target = File('${dir.path}/downloads/$id');
      expect(target.readAsBytesSync(), data);
      expect(part.existsSync(), isFalse);
      expect(srv.ranges.last, 'bytes=$kept-');
    } finally {
      await srv.close();
    }
  });

  test('断网中断：状态为已中断且保留断点；继续后从断点续传完成', () async {
    final data = _payload(200 * 1024);
    final srv = _Server(data)
      ..breakAfter = 64 * 1024
      ..failAfterBreak = true;
    final url = await srv.start();
    try {
      final center = DownloadCenter(rootDir: dir);
      final gw = GatewayClient(baseUrl: url)..token = 't';
      await expectLater(
        center.start(
          gateway: gw,
          rootId: rootId,
          wirePath: wire,
          name: name,
          expectedBytes: data.length,
        ),
        throwsA(isA<LargeFileDownloadInterrupted>()),
      );
      final job = center.byId(id)!;
      expect(job.status, DownloadStatus.interrupted);
      expect(job.receivedBytes, 64 * 1024);

      // 重启（新实例扫盘）：中断记录在盘上有 .part → 保留断点字节数，仍可继续。
      final reopened = DownloadCenter(rootDir: dir);
      await reopened.ensureLoaded();
      expect(reopened.byId(id)!.status, DownloadStatus.interrupted);
      expect(reopened.byId(id)!.receivedBytes, 64 * 1024);

      srv
        ..breakAfter = -1
        ..failAfterBreak = false
        .._dead = false
        ..ranges.clear();
      await reopened.resume(id, gateway: gw);
      expect(reopened.byId(id)!.status, DownloadStatus.done);
      expect(
        File('${dir.path}/downloads/$id').readAsBytesSync(),
        data,
      );
      expect(srv.ranges.first, 'bytes=${64 * 1024}-');
    } finally {
      await srv.close();
    }
  });

  test('404 记为失败并带原因；没有可用连接时继续会报未连接', () async {
    final data = _payload(64 * 1024);
    final srv = _Server(data)..notFound = true;
    final url = await srv.start();
    try {
      final center = DownloadCenter(rootDir: dir);
      final gw = GatewayClient(baseUrl: url)..token = 't';
      await expectLater(
        center.start(
          gateway: gw,
          rootId: rootId,
          wirePath: wire,
          name: name,
          expectedBytes: data.length,
        ),
        throwsA(isA<RequestException>()),
      );
      final job = center.byId(id)!;
      expect(job.status, DownloadStatus.failed);
      expect(job.error, contains('404'));

      // 新实例扫盘：失败记录没有整包也没有 .part，但失败记录保留（可删除）。
      final reopened = DownloadCenter(rootDir: dir);
      await reopened.ensureLoaded();
      expect(reopened.byId(id)!.status, DownloadStatus.failed);
      expect(reopened.byId(id)!.error, contains('404'));
      await expectLater(
        reopened.resume(id),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('未连接'),
          ),
        ),
      );
    } finally {
      await srv.close();
    }
  });

  test('删除任务会清掉整包、.part 与元数据；清除已完成只删已完成', () async {
    final data = _payload(40 * 1024);
    final srv = _Server(data);
    final url = await srv.start();
    try {
      final center = DownloadCenter(rootDir: dir);
      final gw = GatewayClient(baseUrl: url)..token = 't';
      await center.start(
        gateway: gw,
        rootId: rootId,
        wirePath: wire,
        name: name,
        expectedBytes: data.length,
      );
      final target = File('${dir.path}/downloads/$id');
      expect(target.existsSync(), isTrue);

      await center.remove('no-such-id'); // 不存在也不炸
      expect(center.jobs, hasLength(1));
      await center.clearDone();
      expect(center.jobs, isEmpty);
      expect(target.existsSync(), isFalse);
      expect(File('${dir.path}/downloads/$id.meta.json').existsSync(), isFalse);

      final reopened = DownloadCenter(rootDir: dir);
      await reopened.ensureLoaded();
      expect(reopened.jobs, isEmpty);
    } finally {
      await srv.close();
    }
  });
}
