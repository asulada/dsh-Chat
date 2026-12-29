/// APK 更新包缓存复用（`bridge/apk_download.dart`）的回归：
/// 用户「下载完成 → 取消安装 → 再点更新」不该重新下载。
/// 整包认法：远端给了大小就按文件长度等于它；没给就看完成标记（url + 字节数）。
library;

import 'dart:io';

import 'package:dshchat/bridge/apk_download.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('下完一次后再次更新不再走网络（按远端大小认整包）', () async {
    final payload = List<int>.generate(64 * 1024, (i) => (i * 31 + 7) & 0xff);
    var hits = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dir = Directory.systemTemp.createTempSync('dsh_apk_dl_');
    try {
      upstream.listen((req) async {
        hits++;
        req.response
          ..statusCode = HttpStatus.ok
          ..contentLength = payload.length
          ..add(payload);
        await req.response.close();
      });
      final url = 'http://127.0.0.1:${upstream.port}/dsh-Chat-v9.apk';

      final first = await downloadApkTo(
        url: url,
        fileName: 'dsh-Chat-v9.apk',
        expectedBytes: payload.length,
        dir: dir,
      );
      expect(hits, 1);
      expect(first.reused, isFalse);
      expect(first.bytes, payload.length);
      expect(first.file.readAsBytesSync(), payload);

      var progressCalls = 0;
      final second = await downloadApkTo(
        url: url,
        fileName: 'dsh-Chat-v9.apk',
        expectedBytes: payload.length,
        dir: dir,
        onProgress: (got, total) {
          progressCalls++;
          expect(got, payload.length);
          expect(total, payload.length);
        },
      );
      expect(hits, 1, reason: '第二次不该再请求上游');
      expect(second.reused, isTrue);
      expect(second.bytes, payload.length);
      expect(second.file.path, first.file.path);
      expect(progressCalls, 1);
    } finally {
      await upstream.close(force: true);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test('远端没给大小时按完成标记认整包，被截断就重新下载', () async {
    final payload = List<int>.generate(8 * 1024, (i) => (i * 17 + 3) & 0xff);
    var hits = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dir = Directory.systemTemp.createTempSync('dsh_apk_dl_');
    try {
      upstream.listen((req) async {
        hits++;
        req.response
          ..statusCode = HttpStatus.ok
          ..contentLength = payload.length
          ..add(payload);
        await req.response.close();
      });
      final url = 'http://127.0.0.1:${upstream.port}/app.apk';

      final first = await downloadApkTo(
        url: url,
        fileName: 'app.apk',
        dir: dir,
      );
      expect(first.reused, isFalse);
      expect(hits, 1);

      final second = await downloadApkTo(
        url: url,
        fileName: 'app.apk',
        dir: dir,
      );
      expect(second.reused, isTrue);
      expect(hits, 1);

      // 缓存文件被截成半截：标记里的字节数对不上，必须重下。
      first.file.writeAsBytesSync(payload.sublist(0, 100), flush: true);
      final third = await downloadApkTo(
        url: url,
        fileName: 'app.apk',
        dir: dir,
      );
      expect(third.reused, isFalse);
      expect(hits, 2);
      expect(third.bytes, payload.length);
      expect(third.file.readAsBytesSync(), payload);
    } finally {
      await upstream.close(force: true);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test('旧半截文件 + 给了远端大小：认出不完整并重新下载', () async {
    final payload = List<int>.generate(4 * 1024, (i) => i & 0xff);
    var hits = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dir = Directory.systemTemp.createTempSync('dsh_apk_dl_');
    try {
      upstream.listen((req) async {
        hits++;
        req.response
          ..statusCode = HttpStatus.ok
          ..contentLength = payload.length
          ..add(payload);
        await req.response.close();
      });
      final stale = File('${dir.path}${Platform.pathSeparator}app.apk');
      stale.writeAsBytesSync(payload.sublist(0, 50), flush: true);
      final got = await downloadApkTo(
        url: 'http://127.0.0.1:${upstream.port}/app.apk',
        fileName: 'app.apk',
        expectedBytes: payload.length,
        dir: dir,
      );
      expect(hits, 1);
      expect(got.reused, isFalse);
      expect(got.bytes, payload.length);
      expect(got.file.readAsBytesSync(), payload);
    } finally {
      await upstream.close(force: true);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });
}
