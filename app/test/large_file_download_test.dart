/// 大文件下载通道（bridge/large_file_download.dart）回归，2026-12-31。
///
/// 真起一个本地 HttpServer 模拟桥的 `GET /api/v1/roots/{id}/content?path=`：
/// 支持 Range/206、越界 416、中途掐断连接，验证分块落盘、断点续传、整包复用、
/// 取消与 416 清理。
library;

import 'dart:async';
import 'dart:io';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/large_file_download.dart';
import 'package:flutter_test/flutter_test.dart';

/// 300 KB 的伪随机内容（每个字节按位置算出，便于逐字节比对）。
List<int> _payload(int size, [int seed = 7]) =>
    List<int>.generate(size, (i) => (i * 31 + seed) & 0xff);

class _RangeServer {
  _RangeServer(this.payload);

  List<int> payload;

  /// 每个应答写到这么多字节就掐断连接；-1 = 正常写完。
  int breakAfter = -1;

  /// 只断第一次应答（之后自动恢复）。
  bool breakOnce = false;

  /// 第一次掐断后服务端就「下线」：后面的连接直接断，不再给任何字节。
  bool failAfterBreak = false;
  bool _dead = false;

  /// 对任何 Range 请求都回 416（模拟本地 .part 落在远端区间外）。
  bool force416 = false;

  /// 强制回 404。
  bool notFound = false;

  /// >0 时按块 flush 慢慢发（配 [chunkDelayMs]），让取消/暂停能落在传输中途。
  int chunkSize = 0;
  int chunkDelayMs = 0;

  /// 每次请求带的 Range 头（null = 没带）。
  final List<String?> ranges = [];
  int hits = 0;
  HttpServer? _server;

  Future<String> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handle);
    return 'http://127.0.0.1:${server.port}';
  }

  Future<void> close() async {
    await _server?.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    hits++;
    final resp = req.response;
    if (_dead) {
      // 对端直接掐线：不回状态行、不发字节。
      final socket = await resp.detachSocket(writeHeaders: false);
      socket.destroy();
      return;
    }
    if (req.headers.value('authorization') != 'Bearer t') {
      resp
        ..statusCode = 401
        ..write('{"error":{"code":"UNAUTHORIZED","message":"bad token"}}');
      await resp.close();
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
    if (force416) {
      resp
        ..statusCode = 416
        ..write('{"error":{"code":"RANGE_INVALID","message":"range"}}');
      await resp.close();
      return;
    }
    var start = 0;
    if (range != null) {
      final m = RegExp(r'^bytes=(\d+)-$').firstMatch(range);
      if (m == null) {
        resp
          ..statusCode = 416
          ..write('{"error":{"code":"RANGE_INVALID","message":"range"}}');
        await resp.close();
        return;
      }
      start = int.parse(m.group(1)!);
      if (start >= payload.length) {
        resp
          ..statusCode = 416
          ..write('{"error":{"code":"RANGE_INVALID","message":"range"}}');
        await resp.close();
        return;
      }
      resp.statusCode = 206;
      resp.headers.set(
        'content-range',
        'bytes $start-${payload.length - 1}/${payload.length}',
      );
    } else {
      resp.statusCode = 200;
      resp.headers.set('accept-ranges', 'bytes');
    }
    resp.contentLength = payload.length - start;
    final slice = payload.sublist(start);
    if (breakAfter >= 0) {
      final cut = breakAfter > slice.length ? slice.length : breakAfter;
      if (breakOnce) breakAfter = -1;
      if (failAfterBreak) _dead = true;
      // 先把响应头写出去，再只写 cut 字节就掐线：客户端会看到
      // 「流在中途断了」（比声明的 contentLength 少）。
      final socket = await resp.detachSocket(writeHeaders: true);
      if (cut > 0) socket.add(slice.sublist(0, cut));
      await socket.flush();
      socket.destroy();
      return;
    }
    if (chunkSize > 0) {
      // 慢速发送：客户端中途取消时对端写已关的连接会抛，吞掉即可（测试只关心客户端）。
      try {
        for (var i = 0; i < slice.length; i += chunkSize) {
          final end = i + chunkSize > slice.length
              ? slice.length
              : i + chunkSize;
          resp.add(slice.sublist(i, end));
          await resp.flush();
          if (chunkDelayMs > 0) {
            await Future<void>.delayed(Duration(milliseconds: chunkDelayMs));
          }
        }
        await resp.close();
      } on Object catch (_) {
        // 对端（客户端）已断开。
      }
      return;
    }
    resp.add(slice);
    await resp.close();
  }
}

LargeFileDownload _task(
  String baseUrl,
  Directory dir, {
  List<int>? expected,
  LargeFileProgress? onProgress,
}) {
  final t = LargeFileDownload(
    gateway: GatewayClient(baseUrl: baseUrl)..token = 't',
    rootId: 'root-1',
    wirePath: 'out/big file.bin',
    dir: dir,
    fileName: 'big file.bin',
    expectedBytes: expected?.length,
    onProgress: onProgress,
    stallTimeout: const Duration(seconds: 5),
  );
  return t;
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('dsh_large_dl_'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('整包分块落盘；下完再下一次直接复用，不再请求上游', () async {
    final data = _payload(300 * 1024);
    final srv = _RangeServer(data);
    final url = await srv.start();
    try {
      final got = <int>[];
      final first = await _task(url, dir, expected: data, onProgress: (gotBytes, total) {
        got.add(gotBytes);
        expect(total, data.length);
      }).run();
      expect(srv.hits, 1);
      expect(srv.ranges, [null], reason: '首次没有 .part，应该整份请求');
      expect(first.reused, isFalse);
      expect(first.resumedFrom, 0);
      expect(first.bytes, data.length);
      expect(first.file.readAsBytesSync(), data);
      expect(first.fileName, 'big_file.bin');
      expect(first.file.path, contains('downloads'));
      expect(got.last, data.length);

      final second = await _task(url, dir, expected: data).run();
      expect(srv.hits, 1, reason: '整包已在盘上，不该再走网');
      expect(second.reused, isTrue);
      expect(second.file.path, first.file.path);
      expect(second.bytes, data.length);
    } finally {
      await srv.close();
    }
  });

  test('响应中途被掐断：自动接着要剩余区间，一次 run 下完', () async {
    final data = _payload(200 * 1024);
    final srv = _RangeServer(data)
      ..breakAfter = 64 * 1024
      ..breakOnce = true;
    final url = await srv.start();
    try {
      // 第一次连接 64KB 后断开；放开后客户端应带上 Range 接着要剩余区间。
      final res = await _task(url, dir, expected: data).run();
      expect(res.file.readAsBytesSync(), data);
      expect(res.resumedFrom, 0);
      expect(srv.hits, greaterThanOrEqualTo(2));
      expect(srv.ranges.first, isNull);
      expect(srv.ranges[1], isNotNull);
      expect(srv.ranges[1], startsWith('bytes='));
    } finally {
      await srv.close();
    }
  });

  test('一直断：抛可续传的中断，.part 留盘；再跑一次从断点续传', () async {
    final data = _payload(300 * 1024);
    final srv = _RangeServer(data)
      ..breakAfter = 64 * 1024
      ..failAfterBreak = true;
    final url = await srv.start();
    try {
      Object? err;
      try {
        await _task(url, dir, expected: data).run();
      } on Object catch (e) {
        err = e;
      }
      expect(err, isA<LargeFileDownloadInterrupted>());
      final interrupted = err as LargeFileDownloadInterrupted;
      expect(interrupted.received, greaterThan(0));
      expect(interrupted.total, data.length);
      final partLen = interrupted.received;
      final parts = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.part'))
          .toList();
      expect(parts, hasLength(1), reason: '中断必须保留 .part 供续传');
      expect(parts.single.lengthSync(), partLen);

      // 上游恢复：再点一次，应从 .part 现有长度续传。
      srv
        ..breakAfter = -1
        ..failAfterBreak = false
        .._dead = false
        ..ranges.clear();
      final res = await _task(url, dir, expected: data).run();
      expect(res.resumedFrom, partLen);
      expect(res.resumedFrom, greaterThan(0));
      expect(srv.ranges.single, 'bytes=$partLen-');
      expect(res.file.readAsBytesSync(), data);
      expect(res.file.path.endsWith('.part'), isFalse);
      expect(parts.single.existsSync(), isFalse, reason: '下完改名，.part 不该留在盘上');
    } finally {
      await srv.close();
    }
  });

  test('416（.part 落在远端区间外）：清掉 .part 从头下，不报错', () async {
    final data = _payload(128 * 1024);
    final srv = _RangeServer(data);
    final url = await srv.start();
    try {
      final once = await _task(url, dir, expected: data).run();
      // 伪造一个超长的 .part（比远端还大）
      final part = File('${once.file.path}.part');
      await once.file.rename(part.path);
      part.writeAsBytesSync(List<int>.filled(data.length + 100, 9));

      // 不给期望大小（总长未知）：客户端会带着 Range 去问，撞 416 后清掉重下。
      final res = await _task(url, dir).run();
      expect(res.reused, isFalse);
      expect(res.file.readAsBytesSync(), data);
      expect(srv.hits, greaterThanOrEqualTo(3), reason: '整包不在了 → 带 Range → 416 → 从头 200');
      expect(srv.ranges.last, isNull);
      expect(part.existsSync(), isFalse);
    } finally {
      await srv.close();
    }
  });

  test('404 抛 FILE_404', () async {
    final srv = _RangeServer(_payload(1024))..notFound = true;
    final url = await srv.start();
    try {
      await expectLater(
        _task(url, dir, expected: _payload(1024)).run(),
        throwsA(
          isA<RequestException>().having((e) => e.code, 'code', 'FILE_404'),
        ),
      );
    } finally {
      await srv.close();
    }
  });

  test('cancel()：抛 LargeFileDownloadCancelled，已落盘的 .part 保留', () async {
    final data = _payload(2 * 1024 * 1024);
    // 慢速分块发：保证取消落在传输中途，而不是整份已在缓冲区里一把收完
    // （2027-01-01 CI 偶发：整份一次到达，onProgress 在流结束后才触发取消）。
    final srv = _RangeServer(data)
      ..chunkSize = 32 * 1024
      ..chunkDelayMs = 10;
    final url = await srv.start();
    try {
      late LargeFileDownload task;
      task = LargeFileDownload(
        gateway: GatewayClient(baseUrl: url)..token = 't',
        rootId: 'root-1',
        wirePath: 'out/big.bin',
        dir: dir,
        fileName: 'big.bin',
        expectedBytes: data.length,
        onProgress: (got, total) {
          if (got > 0) unawaited(task.cancel());
        },
        stallTimeout: const Duration(seconds: 5),
      );
      await expectLater(
        task.run(),
        throwsA(isA<LargeFileDownloadCancelled>()),
      );
      final parts = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.part'))
          .toList();
      expect(parts, hasLength(1));
      expect(parts.single.lengthSync(), greaterThan(0));
      expect(parts.single.lengthSync(), lessThan(data.length));
    } finally {
      await srv.close();
    }
  });

  test('远端换了文件（大小变了）：旧整包作废重下', () async {
    final v1 = _payload(64 * 1024, 7);
    final v2 = _payload(128 * 1024, 9);
    final srv = _RangeServer(v1);
    final url = await srv.start();
    try {
      final first = await _task(url, dir, expected: v1).run();
      expect(first.file.readAsBytesSync(), v1);

      srv.payload = v2;
      final second = await _task(url, dir, expected: v2).run();
      expect(second.reused, isFalse);
      expect(second.bytes, v2.length);
      expect(second.file.readAsBytesSync(), v2);
      expect(srv.hits, 2);
    } finally {
      await srv.close();
    }
  });
}
