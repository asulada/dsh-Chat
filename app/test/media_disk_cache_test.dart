/// 媒体磁盘缓存端到端（2026-12-17 用户要求）：
/// 图片：一次下载落盘，清内存后第二次不再联网；etag 变了才重取。
/// 视频：真实 `gatewayMediaSource` 给出的地址打到本机缓存代理，分段续传只追加上游，
/// 重开直接读盘。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/asset_cache.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/media.dart';
import 'package:dshchat/bridge/video_cache.dart';
import 'package:dshchat/ui/chat_media.dart';
import 'package:dshchat/ui/media_player.dart';

class _RangeResp {
  _RangeResp(this.status, this.body, {this.contentRange});

  final int status;
  final List<int> body;
  final String? contentRange;
}

Future<_RangeResp> _get(Uri uri, {String? range}) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(uri);
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final resp = await req.close();
    final body = <int>[];
    await for (final chunk in resp) {
      body.addAll(chunk);
    }
    return _RangeResp(
      resp.statusCode,
      body,
      contentRange: resp.headers.value(HttpHeaders.contentRangeHeader),
    );
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('gatewayMediaFetcher：清内存后第二次读盘不再请求桥，清缓存后能取到新图', () async {
    clearMediaCache();
    AssetCache.debugReset();
    final dir = Directory.systemTemp.createTempSync('media_disk_img');
    AssetCache.init(filesDir: dir.path);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    const absPath = '/home/u/out/figure.png';
    var content = utf8.encode('OLD-IMAGE');
    var modifiedAt = 1000;
    var resolveHits = 0;
    var contentHits = 0;
    try {
      server.listen((req) async {
        final uri = req.uri;
        if (uri.path.endsWith('/roots/resolve')) {
          resolveHits++;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'rootId': 'root-1',
                'path': 'out/figure.png',
                'kind': 'file',
                'size': content.length,
                'modifiedAt': modifiedAt,
                'contentType': 'image/png',
              }),
            );
          await req.response.close();
          return;
        }
        if (uri.path.contains('/content')) {
          contentHits++;
          req.response
            ..statusCode = 200
            ..add(content);
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });
      final gw = GatewayClient(baseUrl: 'http://127.0.0.1:${server.port}')
        ..token = 't0k3n';
      final fetch = gatewayMediaFetcher(gw);
      const ref = ContentMediaRef(
        mediaType: 'image/png',
        path: absPath,
        name: 'figure.png',
      );

      expect(utf8.decode(await fetch(ref)), 'OLD-IMAGE');
      expect(resolveHits, 1);
      expect(contentHits, 1);

      // 清掉进程内缓存模拟重启：磁盘命中只核 resolve，不重取字节。
      clearMediaCache();
      expect(utf8.decode(await fetch(ref)), 'OLD-IMAGE');
      expect(resolveHits, 2);
      expect(contentHits, 1);

      // 同路径被改写：每次 resolve 核 etag，变了就重取并覆盖磁盘。
      content = utf8.encode('NEW-IMAGE');
      modifiedAt = 2000;
      expect(utf8.decode(await fetch(ref)), 'NEW-IMAGE');
      expect(resolveHits, 3);
      expect(contentHits, 2);
    } finally {
      await server.close(force: true);
      clearMediaCache();
      AssetCache.debugReset();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {
        // ignore
      }
    }
  });

  test('gatewayMediaSource：指向本机缓存代理，分段续传与重开读盘', () async {
    clearMediaCache();
    AssetCache.debugReset();
    final dir = Directory.systemTemp.createTempSync('media_disk_video');
    AssetCache.init(filesDir: dir.path);
    final body = List<int>.generate(16, (i) => i);
    var contentHits = 0;
    var resolveHits = 0;
    var lastRange = '';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      server.listen((req) async {
        final uri = req.uri;
        if (uri.path.endsWith('/roots/resolve')) {
          resolveHits++;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'rootId': 'root-1',
                'path': 'v/clip.mp4',
                'kind': 'file',
                'size': body.length,
                'modifiedAt': 1000,
                'contentType': 'video/mp4',
              }),
            );
          await req.response.close();
          return;
        }
        if (uri.path.contains('/content')) {
          contentHits++;
          final raw = req.headers.value(HttpHeaders.rangeHeader);
          lastRange = raw ?? '';
          var start = 0;
          var end = body.length - 1;
          final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(raw ?? '');
          if (m != null) {
            start = int.parse(m[1]!);
            end = int.parse(m[2]!);
          }
          req.response
            ..statusCode = raw == null ? 200 : 206
            ..headers.set(HttpHeaders.contentTypeHeader, 'video/mp4')
            ..headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${body.length}',
            )
            ..headers.contentLength = end - start + 1
            ..add(body.sublist(start, end + 1));
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });
      final gw = GatewayClient(baseUrl: 'http://127.0.0.1:${server.port}')
        ..token = 't0k3n';
      final resolver = gatewayMediaSource(gw);
      const ref = ContentMediaRef(
        mediaType: 'video/mp4',
        path: '/v/clip.mp4',
        name: 'clip.mp4',
      );

      final source = await resolver(ref);
      expect(source.uri.host, '127.0.0.1');
      expect(source.uri.port, isNot(server.port));
      expect(source.headers, isEmpty);

      final r1 = await _get(source.uri, range: 'bytes=0-7');
      expect(r1.status, 206);
      expect(r1.body, [0, 1, 2, 3, 4, 5, 6, 7]);
      expect(r1.contentRange, 'bytes 0-7/16');
      expect(contentHits, 1);
      expect(lastRange, 'bytes=0-7');

      final r2 = await _get(source.uri, range: 'bytes=8-15');
      expect(r2.status, 206);
      expect(r2.body, [8, 9, 10, 11, 12, 13, 14, 15]);
      expect(contentHits, 2);
      expect(lastRange, 'bytes=8-15');

      final r3 = await _get(source.uri, range: 'bytes=0-15');
      expect(r3.status, 206);
      expect(r3.body, body);
      expect(contentHits, 2);

      // 再次打开（同 etag/size）：重新 resolve 拿到代理地址，字节从盘出。
      final source2 = await resolver(ref);
      expect(source2.uri.host, '127.0.0.1');
      expect(resolveHits, 2);
      final r4 = await _get(source2.uri, range: 'bytes=0-15');
      expect(r4.body, body);
      expect(contentHits, 2);
    } finally {
      await server.close(force: true);
      await VideoStreamCache.debugStopShared();
      clearMediaCache();
      AssetCache.debugReset();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {
        // ignore
      }
    }
  });
}
