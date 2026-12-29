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
  const ApkDownload({
    required this.file,
    required this.bytes,
    this.reused = false,
  });

  /// 落盘的临时文件。
  final File file;

  /// 实际写入字节数（Content-Length 缺失时没有总数可对，只能靠这个）。
  final int bytes;

  /// 复用缓存里已下完的整包（用户上次取消安装后再点更新），没走网络。
  final bool reused;
}

/// 下载 [url] 到缓存目录，返回落盘文件。
///
/// [onProgress]（可选）在每收到一块时回调：`got` 已下载字节、`total` 总字节
/// （服务器没给 Content-Length 时为 null）。命中已下完的整包时只回调一次
/// `(整包字节, 整包字节)`。
///
/// [expectedBytes]（可选）远端发布页给的资源大小；给了就按「文件大小等于它」
/// 认整包，没给就看下载完成时写的 `.done` 标记（url + 字节数）。
///
/// 2026-12-29：用户取消安装后再点更新，以前每次都 `openWrite()` 把上次下完的
/// 整包截断重下。现在先看 [dir] 里有没有完整整包，命中就直接返回（[ApkDownload.reused]）。
///
/// 重定向由本函数手动跟（最多 5 跳）：`HttpClient` 的自动重定向不跨协议，
/// 而 GitHub 的 Release 附件是 `github.com` → `objects.githubusercontent.com`
/// 这样的跨主机跳转。
Future<ApkDownload> downloadApkTo({
  required String url,
  required String fileName,
  String? proxy,
  int? expectedBytes,
  void Function(int got, int? total)? onProgress,
  HttpClient? client,
  Directory? dir,
}) async {
  final target =
      dir ??
      Directory('${Directory.systemTemp.path}${Platform.pathSeparator}update');
  target.createSync(recursive: true);
  // 文件名只保留最后一段并做字符白名单，避免路径穿越（与 PlatformFile 同口径）。
  final safe = fileName
      .split(RegExp(r'[\\/]'))
      .last
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final file = File('${target.path}${Platform.pathSeparator}$safe');
  final marker = File('${file.path}.done');
  final cached = _reusableBytes(file, marker, url: url, expectedBytes: expectedBytes);
  if (cached != null) {
    onProgress?.call(cached, cached);
    return ApkDownload(file: file, bytes: cached, reused: true);
  }
  final http = client ?? httpClientFor(proxy, timeout: const Duration(seconds: 20));
  final ownsClient = client == null;
  final sink = file.openWrite();
  var got = 0;
  var complete = false;
  try {
    final response = await _open(http, Uri.parse(url));
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException('下载失败：HTTP ${response.statusCode}', uri: Uri.parse(url));
    }
    final total = response.contentLength > 0 ? response.contentLength : null;
    await for (final chunk in response) {
      sink.add(chunk);
      got += chunk.length;
      onProgress?.call(got, total);
    }
    await sink.flush();
    complete = true;
  } catch (_) {
    // 半截文件留着没意义，还占着缓存。
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
    try {
      if (marker.existsSync()) marker.deleteSync();
    } catch (_) {}
    rethrow;
  } finally {
    await sink.close();
    if (ownsClient) http.close(force: true);
  }
  if (complete) {
    try {
      marker.writeAsStringSync('$url\n$got', flush: true);
    } catch (_) {
      // 标记写不进就下次按大小或重下，不影响这次结果。
    }
  }
  return ApkDownload(file: file, bytes: got);
}

/// 缓存里的整包是否完整：大小对得上 [expectedBytes]（有就按它），
/// 否则看 [marker] 记的 url + 字节数与实际文件长度一致。不完整返回 null。
int? _reusableBytes(
  File file,
  File marker, {
  required String url,
  int? expectedBytes,
}) {
  try {
    if (!file.existsSync()) return null;
    final length = file.lengthSync();
    if (length <= 0) return null;
    if (expectedBytes != null && expectedBytes > 0) {
      return length == expectedBytes ? length : null;
    }
    if (!marker.existsSync()) return null;
    final lines = marker.readAsStringSync().split('\n');
    if (lines.length < 2 || lines[0] != url) return null;
    return int.tryParse(lines[1].trim()) == length ? length : null;
  } catch (_) {
    return null;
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
