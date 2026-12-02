/// APK 下载（2026-12-02）：从 GitHub Release 拉安装包，落盘到应用缓存目录。
///
/// 为什么要自己下：之前交给 Android 的 `DownloadManager`，它跟随系统代理、
/// 但**没有 per-request 代理 API**——App 内配了代理也对它无效，于是
/// 「检查更新通了、下载依旧卡死」两套规则并存。改成走 dart:io 的 HttpClient，
/// 与检查更新共用 [proxyDirective] 那一份口径，代理只配一次。
///
/// 落盘位置是 `Directory.systemTemp`（Android 上是应用 cacheDir），不需要任何
/// 存储权限；装的时候由原生 `installApkFile` 拷贝到 `cacheDir/install/` 再用
/// FileProvider 交给系统安装器（见 PlatformFile.kt / file_paths.xml）。
library;

import 'dart:io';

import 'proxy.dart';

/// 下载完成的结果。
class ApkDownload {
  const ApkDownload({required this.file, required this.bytes});

  /// 落盘的临时文件。
  final File file;

  /// 实际写入字节数（Content-Length 缺失时没有总数可对，只能靠这个）。
  final int bytes;
}

/// 下载 [url] 到缓存目录，返回落盘文件。
///
/// [onProgress]（可选）在每收到一块时回调：`got` 已下载字节、`total` 总字节
/// （服务器没给 Content-Length 时为 null）。
///
/// 重定向由本函数手动跟（最多 5 跳）：`HttpClient` 的自动重定向不跨协议，
/// 而 GitHub 的 Release 附件是 `github.com` → `objects.githubusercontent.com`
/// 这样的跨主机跳转。
Future<ApkDownload> downloadApkTo({
  required String url,
  required String fileName,
  String? proxy,
  void Function(int got, int? total)? onProgress,
  HttpClient? client,
}) async {
  final http = client ?? httpClientFor(proxy, timeout: const Duration(seconds: 20));
  final ownsClient = client == null;
  final dir = Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}update',
  )..createSync(recursive: true);
  // 文件名只保留最后一段并做字符白名单，避免路径穿越（与 PlatformFile 同口径）。
  final safe = fileName
      .split(RegExp(r'[\\/]'))
      .last
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final file = File('${dir.path}${Platform.pathSeparator}$safe');
  final sink = file.openWrite();
  try {
    final response = await _open(http, Uri.parse(url));
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException('下载失败：HTTP ${response.statusCode}', uri: Uri.parse(url));
    }
    final total = response.contentLength > 0 ? response.contentLength : null;
    var got = 0;
    await for (final chunk in response) {
      sink.add(chunk);
      got += chunk.length;
      onProgress?.call(got, total);
    }
    await sink.flush();
    return ApkDownload(file: file, bytes: got);
  } catch (_) {
    // 半截文件留着没意义，还占着缓存。
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // 删不掉就算了，别盖住原来的错误。
    }
    rethrow;
  } finally {
    await sink.close();
    if (ownsClient) http.close(force: true);
  }
}

/// 手动跟跳转：最多 5 跳，超出抛异常。
Future<HttpClientResponse> _open(HttpClient http, Uri url) async {
  var target = url;
  for (var hop = 0; hop < 5; hop++) {
    final request = await http.getUrl(target);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'dshchat-update/1');
    final response = await request.close();
    if (!response.isRedirect) return response;
    final location = response.headers.value(HttpHeaders.locationHeader);
    await response.drain<void>();
    if (location == null) {
      throw HttpException('重定向缺少 Location', uri: target);
    }
    target = target.resolve(location);
  }
  throw HttpException('重定向次数过多', uri: url);
}
