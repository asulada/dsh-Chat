/// 视频磁盘缓存代理（`bridge/video_cache.dart`）的回归：
/// Range 分段续传只追加连续前缀、二次打开读盘不算新下载、重启后仍命中、
/// etag 变化清旧重取、非法 Range 回 416、不满足条件退回 null。
library;

import 'dart:io';

import 'package:dshchat/bridge/video_cache.dart';
import 'package:flutter_test/flutter_test.dart';

class _Resp {
  _Resp(this.status, this.body, {this.contentRange, this.etag});

  final int status;
  final List<int> body;
  final String? contentRange;
  final String? etag;
}

Future<_Resp> _get(Uri uri, {String? range}) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(uri);
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final resp = await req.close();
    final body = <int>[];
    await for (final chunk in resp) {
      body.addAll(chunk);
    }
    return _Resp(
      resp.statusCode,
      body,
      contentRange: resp.headers.value(HttpHeaders.contentRangeHeader),
      etag: resp.headers.value(HttpHeaders.etagHeader),
    );
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('Range 续传落盘：二次读取不走上游，重启后仍命中，etag 变则重取', () async {
    var body = List<int>.generate(16, (i) => i);
    var hits = 0;
    var lastRange = '';
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final root = Directory.systemTemp.createTempSync('video_cache');
    VideoStreamCache? cache;
    VideoStreamCache? cache2;
    try {
      upstream.listen((req) async {
        final res = req.response;
        if (!req.uri.path.endsWith('/content')) {
          res.statusCode = 404;
          await res.close();
          return;
        }
        hits++;
        final raw = req.headers.value(HttpHeaders.rangeHeader);
        lastRange = raw ?? '';
        var start = 0;
        var end = body.length - 1;
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(raw ?? '');
        if (m != null) {
          start = int.parse(m[1]!);
          end = int.parse(m[2]!);
        }
        res
          ..statusCode = raw == null ? 200 : 206
          ..headers.set(HttpHeaders.contentTypeHeader, 'video/mp4')
          ..headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${body.length}',
          )
          ..headers.contentLength = end - start + 1
          ..add(body.sublist(start, end + 1));
        await res.close();
      });
      final dir = Directory('${root.path}/video_cache');
      final upstreamUri =
          Uri.parse('http://127.0.0.1:${upstream.port}/api/v1/roots/r/content');
      cache = await VideoStreamCache.start(dir, maxBytes: 1 << 20);
      final local = await cache.attach(
        path: r'C:\work\clip.mp4',
        etag: 'W/"g-1"',
        size: 16,
        contentType: 'video/mp4',
        upstream: upstreamUri,
        headers: {'Authorization': 'Bearer t0k3n'},
      );
      expect(local, isNotNull);
      expect(local!.host, '127.0.0.1');

      // 0-3：上游取 0-3，写入前缀。
      final r1 = await _get(local, range: 'bytes=0-3');
      expect(r1.status, 206);
      expect(r1.body, [0, 1, 2, 3]);
      expect(r1.contentRange, 'bytes 0-3/16');
      expect(r1.etag, 'W/"g-1"');
      expect(hits, 1);
      expect(lastRange, 'bytes=0-3');

      // 4-7：从已缓存前缀后继续追加。
      final r2 = await _get(local, range: 'bytes=4-7');
      expect(r2.status, 206);
      expect(r2.body, [4, 5, 6, 7]);
      expect(hits, 2);
      expect(lastRange, 'bytes=4-7');

      // 0-7 已经全部在盘：不再找上游。
      final r3 = await _get(local, range: 'bytes=0-7');
      expect(r3.status, 206);
      expect(r3.body, List<int>.generate(8, (i) => i));
      expect(hits, 2);

      // 8-15 补齐后半段。
      final r4 = await _get(local, range: 'bytes=8-15');
      expect(r4.status, 206);
      expect(r4.body, List<int>.generate(8, (i) => i + 8));
      expect(hits, 3);
      expect(lastRange, 'bytes=8-15');

      // 整段命中磁盘。
      final full = await _get(local, range: 'bytes=0-15');
      expect(full.status, 206);
      expect(full.body, body);
      expect(hits, 3);

      // 模拟进程重启：新代理指向同一目录，同 etag/size 直接读盘。
      await cache.dispose();
      cache = null;
      cache2 = await VideoStreamCache.start(dir, maxBytes: 1 << 20);
      final local2 = await cache2.attach(
        path: r'C:\work\clip.mp4',
        etag: 'W/"g-1"',
        size: 16,
        contentType: 'video/mp4',
        upstream: upstreamUri,
        headers: {'Authorization': 'Bearer t0k3n'},
      );
      expect(local2, isNotNull);
      final r5 = await _get(local2!, range: 'bytes=0-15');
      expect(r5.status, 206);
      expect(r5.body, body);
      expect(hits, 3);
      // 无 Range 请求：200 全文件也从盘出。
      final r6 = await _get(local2);
      expect(r6.status, 200);
      expect(r6.body, body);
      expect(hits, 3);

      // 文件被改写（etag+size 变）：旧缓存作废，重新取新内容。
      body = List<int>.generate(8, (i) => 100 + i);
      final local3 = await cache2.attach(
        path: r'C:\work\clip.mp4',
        etag: 'W/"g-2"',
        size: 8,
        contentType: 'video/mp4',
        upstream: upstreamUri,
        headers: {'Authorization': 'Bearer t0k3n'},
      );
      final r7 = await _get(local3!, range: 'bytes=0-7');
      expect(r7.status, 206);
      expect(r7.body, [100, 101, 102, 103, 104, 105, 106, 107]);
      expect(r7.contentRange, 'bytes 0-7/8');
      expect(hits, 4);

      // 越界 Range 回 416。
      final bad = await _get(local3, range: 'bytes=99-');
      expect(bad.status, 416);
      expect(bad.contentRange, 'bytes */8');
    } finally {
      await cache?.dispose();
      await cache2?.dispose();
      await upstream.close(force: true);
      try {
        root.deleteSync(recursive: true);
      } catch (_) {
        // ignore
      }
    }
  });

  test('没有 etag/size 或超过总量上限时不缓存（attach 回 null）', () async {
    final root = Directory.systemTemp.createTempSync('video_cache_skip');
    VideoStreamCache? cache;
    try {
      cache = await VideoStreamCache.start(
        Directory('${root.path}/video_cache'),
        maxBytes: 8,
      );
      final upstream = Uri.parse('http://127.0.0.1:1/content');
      expect(
        await cache.attach(
          path: '/v/a.mp4',
          etag: null,
          size: 4,
          contentType: 'video/mp4',
          upstream: upstream,
          headers: const {},
        ),
        isNull,
      );
      expect(
        await cache.attach(
          path: '/v/a.mp4',
          etag: 'W/"1-1"',
          size: null,
          contentType: 'video/mp4',
          upstream: upstream,
          headers: const {},
        ),
        isNull,
      );
      expect(
        await cache.attach(
          path: '/v/a.mp4',
          etag: 'W/"1-1"',
          size: 9,
          contentType: 'video/mp4',
          upstream: upstream,
          headers: const {},
        ),
        isNull,
      );
    } finally {
      await cache?.dispose();
      try {
        root.deleteSync(recursive: true);
      } catch (_) {
        // ignore
      }
    }
  });

  test('同一路径两条播放同时开读：只让一条追加缓存，另一条直通，落盘不错序', () async {
    final body = List<int>.generate(64, (i) => (i * 7 + 3) % 256);
    var hits = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final root = Directory.systemTemp.createTempSync('video_cache_race');
    VideoStreamCache? cache;
    try {
      upstream.listen((req) async {
        final res = req.response;
        hits++;
        final raw = req.headers.value(HttpHeaders.rangeHeader);
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(raw ?? '');
        final start = m == null ? 0 : int.parse(m[1]!);
        final end = m == null ? body.length - 1 : int.parse(m[2]!);
        res
          ..statusCode = 206
          ..headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${body.length}',
          )
          ..headers.contentLength = end - start + 1;
        // 第一条（正在追加的那条）晚一点回：让第二条在它写盘途中进来。
        if (hits == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        }
        res.add(body.sublist(start, end + 1));
        await res.close();
      });
      final dir = Directory('${root.path}/video_cache');
      final upstreamUri = Uri.parse(
        'http://127.0.0.1:${upstream.port}/api/v1/roots/r/content',
      );
      cache = await VideoStreamCache.start(dir, maxBytes: 1 << 20);
      Future<Uri?> attach() => cache!.attach(
        path: r'C:\work\clip.mp4',
        etag: 'W/"g-1"',
        size: body.length,
        contentType: 'video/mp4',
        upstream: upstreamUri,
        headers: const {},
      );
      final one = await attach();
      final two = await attach();
      expect(one, isNotNull);
      expect(two, isNotNull);
      expect(two, isNot(one), reason: '每次播放一条 entry（同路径共享同一份缓存）');

      final both = await Future.wait([_get(one!), _get(two!)]);
      expect(both[0].body, body);
      expect(both[1].body, body, reason: '后到的那条走直通，字节也要完整');
      expect(
        cache.debugAppendStarts,
        1,
        reason: '同键并发只允许一条在追加写盘，第二条必须直通上游',
      );
      final data = dir
          .listSync()
          .whereType<File>()
          .firstWhere((f) => f.path.endsWith('.data'));
      expect(
        data.readAsBytesSync(),
        body,
        reason: '两条同时追加会把同一个 .data 交错写坏（长度翻倍）',
      );
    } finally {
      await cache?.dispose();
      await upstream.close(force: true);
      try {
        root.deleteSync(recursive: true);
      } catch (_) {
        // ignore
      }
    }
  });
}
