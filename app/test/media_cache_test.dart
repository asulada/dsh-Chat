/// 媒体字节缓存的新鲜度（2026-12-04 反馈）：
/// 「上一个回复的图片，在下一个回复修改了，一样的路径，但界面还是旧图」。
///
/// 缓存键是服务器绝对路径，所以「同路径 = 同内容」的假设必须靠桥的
/// `size` / `modifiedAt` 现核。这里两层都测：纯函数判据 + 真 fetcher 走一遍
/// 本地 HTTP（先给旧图，再原地换成新图）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/media.dart';
import 'package:dshchat/ui/chat_media.dart';

void main() {
  group('mediaContentUnchanged', () {
    test('mtime 变了就是新内容（哪怕大小一模一样）', () {
      expect(
        mediaContentUnchanged(
          cachedSize: 1024,
          cachedModifiedAt: 1000,
          size: 1024,
          modifiedAt: 2000,
        ),
        isFalse,
      );
    });

    test('mtime 与 size 都没变才算同一份', () {
      expect(
        mediaContentUnchanged(
          cachedSize: 1024,
          cachedModifiedAt: 1000,
          size: 1024,
          modifiedAt: 1000,
        ),
        isTrue,
      );
    });

    test('mtime 相同但 size 变了：也不是同一份', () {
      expect(
        mediaContentUnchanged(
          cachedSize: 1024,
          cachedModifiedAt: 1000,
          size: 2048,
          modifiedAt: 1000,
        ),
        isFalse,
      );
    });

    test('只有 size 可比时按 size 判', () {
      expect(
        mediaContentUnchanged(
          cachedSize: 1024,
          size: 2048,
          cachedModifiedAt: null,
          modifiedAt: null,
        ),
        isFalse,
      );
      expect(
        mediaContentUnchanged(
          cachedSize: 1024,
          size: 1024,
          cachedModifiedAt: null,
          modifiedAt: null,
        ),
        isTrue,
      );
    });

    test('桥什么都没给（老桥）时退回「命中即复用」', () {
      expect(
        mediaContentUnchanged(
          cachedSize: null,
          cachedModifiedAt: null,
          size: null,
          modifiedAt: null,
        ),
        isTrue,
      );
    });
  });

  test('gatewayMediaFetcher：同一路径换成新图后重下，没换时不重复取字节', () async {
    clearMediaCache();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    const absPath = '/home/u/out/figure.png';
    var content = utf8.encode('OLD-IMAGE');
    var modifiedAt = 1000;
    var contentHits = 0;

    server.listen((req) async {
      final uri = req.uri;
      if (uri.path.endsWith('/roots/resolve')) {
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
        contentHits += 1;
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
    expect(contentHits, 1);

    // 没变：第二次只打 resolve，字节不再取。
    expect(utf8.decode(await fetch(ref)), 'OLD-IMAGE');
    expect(contentHits, 1);

    // 模型把同一路径的图重画了：内容与 mtime 都变。
    content = utf8.encode('NEW-IMAGE');
    modifiedAt = 2000;
    expect(utf8.decode(await fetch(ref)), 'NEW-IMAGE');
    expect(contentHits, 2);

    await server.close(force: true);
    clearMediaCache();
  });
}
