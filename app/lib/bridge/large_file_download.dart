/// 大文件下载通道：HTTP Range 分块落盘 + 断点续传（设置「大文件下载阈值」，默认 50 MB）。
///
/// 为什么另起一条通道：
/// - WS 的 `FileDownloadSession`（`ui/file_ops_actions.dart`）整份读进内存，几百 MB
///   的附件在手机上会 OOM；且它 open 总从 offset 0 开始、read 的 offset 必须等于
///   「下一个未读字节」—— 跨连接续传得从头重读。
/// - 桥只有 `GET /api/v1/roots/{rootId}/content?path=` 支持 Range/206
///   （`dsh-remote-bridge/src/host/routes/files.ts:406` 设 `Accept-Ranges: bytes`）；
///   `/api/v1/attachments/{id}` 固定 200，不在本通道范围。
///
/// 落点：`<dir>/downloads/<rootId 前 8 位 sha1>-<文件名>.part`，下完改名去掉
/// `.part`（`dir` 传 `Directory.systemTemp`，Android 上就是应用 `cacheDir`，
/// 与 `file_paths.xml` 的 `downloads/` 和原生 `openFilePath`/`shareFilePath`
/// 校验的目录一致）；同一文件再下一次直接复用整包（仍以 `expectedBytes` 核对长度）。
/// 中断时 `.part` 留在盘上，下次从它的长度发 `Range: bytes=N-` 续传；
/// 服务端回 416（.part 落在远端区间外）就清掉 .part 从头来。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

import '../design/l10n.dart';
import 'client_brief.dart';
import 'gateway.dart';
import 'gateway_retry.dart';

/// 进度回调：已落盘字节数 + 远端总长（服务端没给总长时为 null）。
typedef LargeFileProgress = void Function(int received, int? total);

/// 用户点了取消（`FileOpCancelled` 的通道版，`.part` 保留，下次续传）。
class LargeFileDownloadCancelled implements Exception {
  const LargeFileDownloadCancelled();

  @override
  String toString() => 'LargeFileDownloadCancelled';
}

/// 传输中断（断网 / 超时 / 服务端提前收尾）：`.part` 已保留，重试即续传。
class LargeFileDownloadInterrupted implements Exception {
  const LargeFileDownloadInterrupted(this.received, this.total, this.cause);

  final int received;
  final int? total;
  final Object cause;

  @override
  String toString() => 'LargeFileDownloadInterrupted($received/$total): $cause';
}

class LargeFileDownloadResult {
  const LargeFileDownloadResult({
    required this.file,
    required this.fileName,
    required this.bytes,
    required this.reused,
    required this.resumedFrom,
  });

  final File file;
  final String fileName;
  final int bytes;

  /// 整包已在盘上（上次下完的），本次没走网。
  final bool reused;

  /// 本次开工时 `.part` 已有多少字节（>0 且 [reused] 为假 = 断点续传）。
  final int resumedFrom;
}

/// 一次大文件下载：构造 → [run]；随时可 [cancel]。
class LargeFileDownload {
  LargeFileDownload({
    required this.gateway,
    required this.rootId,
    required this.wirePath,
    required this.dir,
    this.fileName,
    this.expectedBytes,
    this.onProgress,
    this.stallTimeout = const Duration(seconds: 30),
  });

  final GatewayClient gateway;
  final String rootId;
  final String wirePath;

  /// 落盘根目录（生产传 `Directory.systemTemp`，测试传临时目录）。
  final Directory dir;
  final String? fileName;
  final int? expectedBytes;
  final LargeFileProgress? onProgress;
  final Duration stallTimeout;

  bool _cancelled = false;
  HttpClient? _client;

  Future<void> cancel() async {
    _cancelled = true;
    _client?.close(force: true);
  }

  Uri get _uri {
    final base = gateway.baseUrl.replaceAll(RegExp(r'/+$'), '');
    return Uri.parse(
      '$base/api/v1/roots/${Uri.encodeComponent(rootId)}/content'
      '?path=${Uri.encodeComponent(wirePath)}',
    );
  }

  Future<LargeFileDownloadResult> run() async {
    final token = gateway.token;
    if (token == null || token.isEmpty) {
      throw RequestException('NO_TOKEN', L10n.tr('bridge-net.s12'));
    }
    final safe = largeFileSafeName(fileName ?? wirePath.split('/').last);
    final outDir = Directory('${dir.path}${Platform.pathSeparator}downloads');
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    final target = File(
      '${outDir.path}${Platform.pathSeparator}${largeFileTargetName(rootId, safe)}',
    );
    final part = File('${target.path}.part');

    // 1) 整包已在盘上（上次下完没删）：长度对得上就直接复用。
    if (target.existsSync()) {
      final len = await target.length();
      if (expectedBytes == null || len == expectedBytes) {
        onProgress?.call(len, len);
        return LargeFileDownloadResult(
          file: target,
          fileName: safe,
          bytes: len,
          reused: true,
          resumedFrom: len,
        );
      }
      await target.delete();
    }

    // 2) 续传起点 = `.part` 现有长度；比远端还大说明远端换了文件，清掉重来。
    var resumedFrom = await _length(part);
    var total = expectedBytes;
    if (total != null && resumedFrom > total) {
      await part.writeAsBytes(const <int>[], flush: true);
      resumedFrom = 0;
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    _client = client;
    final extra = await ClientBrief.headers();
    var rateRetries = 0;
    var rounds = 0;
    var dryFailures = 0; // 连续「一轮下来一个字节也没多」的失败次数
    try {
      while (true) {
        if (_cancelled) throw const LargeFileDownloadCancelled();
        if (++rounds > 256) {
          throw LargeFileDownloadInterrupted(
            await _length(part),
            total,
            'too many rounds',
          );
        }
        var from = await _length(part);
        if (total != null && from >= total) break;

        final req = await client.getUrl(_uri);
        req.headers.set('Authorization', 'Bearer $token');
        // 不让 HttpClient 自动加 gzip：偏移必须严格等于文件里的字节位置。
        req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        final lang = L10n.acceptLanguage;
        if (lang.isNotEmpty) req.headers.set('Accept-Language', lang);
        extra.forEach(req.headers.set);
        if (from > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
        final resp = await req.close();
        if (_cancelled) {
          await resp.drain<void>();
          throw const LargeFileDownloadCancelled();
        }
        final status = resp.statusCode;

        if (status == 429 && rateRetries < 3) {
          rateRetries++;
          final waitMs =
              _retryAfterMs(resp.headers) ?? const [1000, 2000, 4000][rateRetries - 1];
          await resp.drain<void>();
          await Future<void>.delayed(Duration(milliseconds: waitMs));
          continue;
        }
        if (status == 416 && from > 0) {
          // 本地 .part 落在远端区间外（文件变小/换了）：清掉从头来。
          await resp.drain<void>();
          await part.writeAsBytes(const <int>[], flush: true);
          continue;
        }
        if (status != 200 && status != 206) {
          final body = await resp.transform(utf8.decoder).join();
          if (status == 404) {
            throw RequestException('FILE_404', '文件不存在（HTTP 404）', statusCode: 404);
          }
          if (status == 403) {
            throw RequestException(
              'FORBIDDEN_SCOPE',
              '没有读取该文件的权限（HTTP 403）',
              statusCode: 403,
            );
          }
          throw httpFailure(
            _asResponse(resp, status, body),
            message: L10n.tr('bridge-net.s58', {'status': status}),
          );
        }

        var startAt = from;
        if (status == 206) {
          final cr = resp.headers.value(HttpHeaders.contentRangeHeader);
          final parsed = _parseContentRange(cr);
          if (parsed == null || parsed.start != from) {
            await resp.drain<void>();
            throw LargeFileDownloadInterrupted(
              from,
              total,
              'bad content-range: $cr (asked $from)',
            );
          }
          if (parsed.total != null) total = parsed.total;
        } else {
          // 200：要么本来就是从头下，要么服务端忽略了 Range（桥不会）→ 清空重下。
          if (from > 0) await part.writeAsBytes(const <int>[], flush: true);
          startAt = 0;
          final cl = resp.contentLength;
          if (cl >= 0) total = cl;
        }

        var got = startAt;
        final sink = part.openWrite(
          mode: startAt == 0 ? FileMode.write : FileMode.append,
        );
        var sinceFlush = 0;
        var lastTick = DateTime.now();
        Object? streamError;
        try {
          await for (final chunk in resp.timeout(stallTimeout)) {
            if (_cancelled) throw const LargeFileDownloadCancelled();
            sink.add(chunk);
            got += chunk.length;
            sinceFlush += chunk.length;
            final now = DateTime.now();
            if (sinceFlush >= 64 * 1024 ||
                now.difference(lastTick).inMilliseconds >= 120) {
              await sink.flush();
              onProgress?.call(got, total);
              sinceFlush = 0;
              lastTick = now;
            }
          }
          await sink.flush();
          await sink.close();
        } on Object catch (error) {
          try {
            await sink.flush();
            await sink.close();
          } on Object catch (_) {
            // 落盘已不可用（磁盘满/被删）：下面按中断处理，.part 能留多少留多少。
          }
          if (_cancelled || error is LargeFileDownloadCancelled) {
            throw const LargeFileDownloadCancelled();
          }
          streamError = error;
        }
        onProgress?.call(got, total);
        // 取消可能正好落在最后一次进度回调里（整份刚到齐的那一下）：
        // 当场认取消，不把 .part 改名成整包、也不回报成功（2027-01-01 CI 偶发）。
        if (_cancelled) throw const LargeFileDownloadCancelled();
        if (streamError != null) {
          // 流在中途断了（对端断开/超时）：已落盘的字节就是断点。
          // 本轮有进展 → 立刻带 Range 接着要（一次 run 内自动续传）；
          // 连续 3 轮没进展 → 上抛，界面提示「再点一次接着下」。
          if (got > from) {
            dryFailures = 0;
            continue;
          }
          dryFailures++;
          if (dryFailures >= 3) {
            throw LargeFileDownloadInterrupted(got, total, streamError);
          }
          await Future<void>.delayed(Duration(milliseconds: 300 * dryFailures));
          continue;
        }
        dryFailures = 0;
        if (total == null) break; // 服务端没给总长（chunked）：流结束即完成
        if (got < total) continue; // 提前收尾：接着要剩余区间
        break;
      }

      if (_cancelled) throw const LargeFileDownloadCancelled();
      final len = await part.length();
      if (total != null && len != total) {
        throw LargeFileDownloadInterrupted(len, total, 'size mismatch');
      }
      if (target.existsSync()) await target.delete();
      await part.rename(target.path);
      onProgress?.call(len, len);
      return LargeFileDownloadResult(
        file: target,
        fileName: safe,
        bytes: len,
        reused: false,
        resumedFrom: resumedFrom,
      );
    } on Object catch (error) {
      if (_cancelled) throw const LargeFileDownloadCancelled();
      if (error is LargeFileDownloadInterrupted) rethrow;
      // 建连失败/对端断开等 IO 错误：统一按「可续传的中断」上抛。
      if (error is IOException || error is TimeoutException) {
        throw LargeFileDownloadInterrupted(
          await _length(part),
          total,
          error,
        );
      }
      rethrow;
    } finally {
      _client = null;
      client.close(force: true);
    }
  }
}

/// 解析绝对路径后走大文件通道（`roots/resolve` 失败照常抛 `RequestException`）。
Future<LargeFileDownloadResult> downloadLargeFilePath({
  required GatewayClient gateway,
  required String absolutePath,
  required Directory dir,
  String? name,
  LargeFileProgress? onProgress,
}) async {
  final resolved = await gatewayResolvePath(gateway, absolutePath);
  final base = resolved.path.split('/').last;
  final task = LargeFileDownload(
    gateway: gateway,
    rootId: resolved.rootId,
    wirePath: resolved.path,
    dir: dir,
    fileName: (name != null && name.trim().isNotEmpty) ? name : base,
    expectedBytes: resolved.size,
    onProgress: onProgress,
  );
  return task.run();
}

/// 落盘文件名前缀：`rootId` 的 sha1 前 8 位（防不同根下同名文件互撞）。
String largeFileTag(String rootId) =>
    crypto.sha1.convert(utf8.encode(rootId)).toString().substring(0, 8);

/// `downloads/` 下的目标文件名（`<tag>-<安全文件名>`）；也是下载管理里的任务 id。
String largeFileTargetName(String rootId, String name) =>
    '${largeFileTag(rootId)}-${largeFileSafeName(name)}';

/// 把文件名里的路径分隔符与不安全字符换掉，只留盘上能用的名字（2026-12-31 公开给
/// `bridge/download_center.dart` 共用，两处必须同一口径）。
String largeFileSafeName(String raw) {
  final base = raw.split('/').last.split('\\').last;
  final safe = base.replaceAll(RegExp(r'[^A-Za-z0-9._\-\u4e00-\u9fa5]'), '_');
  if (safe.isEmpty || safe == '.' || safe == '..') return 'download.bin';
  return safe.length > 120 ? safe.substring(safe.length - 120) : safe;
}

Future<int> _length(File f) async => f.existsSync() ? f.length() : 0;

({int start, int end, int? total})? _parseContentRange(String? raw) {
  if (raw == null) return null;
  final m = RegExp(r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$').firstMatch(raw.trim());
  if (m == null) return null;
  final start = int.parse(m.group(1)!);
  final end = int.parse(m.group(2)!);
  if (end < start) return null;
  return (
    start: start,
    end: end,
    total: m.group(3) == '*' ? null : int.parse(m.group(3)!),
  );
}

int? _retryAfterMs(HttpHeaders headers) {
  final raw = headers.value(HttpHeaders.retryAfterHeader);
  final seconds = raw == null ? null : int.tryParse(raw.trim());
  if (seconds != null && seconds >= 0) return seconds * 1000;
  return null;
}

http.Response _asResponse(
  HttpClientResponse resp,
  int status,
  String body,
) {
  final headers = <String, String>{};
  resp.headers.forEach((name, values) => headers[name] = values.join(','));
  return http.Response(body, status, headers: headers);
}
