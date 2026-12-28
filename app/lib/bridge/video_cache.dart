/// 视频磁盘缓存：本机 loopback HTTP 代理 + 只追加的连续前缀缓存。
///
/// 桥的 `GET /api/v1/roots/{rootId}/content` 支持 Range（206），播放器边下边播；
/// 这里不改桥、也不把几百 MB 读进内存，而是让 `VideoPlayerController` 指向
/// `http://127.0.0.1:<port>/v/<id>`：
/// - 本地有连续前缀 `0..cached-1` 就先直接从盘回；缺的部分再带 Range 找桥续传，
///   续传到的字节边发播放器边 `append` 到 `<sha1(路径)>.data`（写完才算，断在
///   哪个 chunk 之后，文件长度就是有效前缀长度）。
/// - 同一路径/etag/size 再次打开时校验 `.meta`，命中前缀直接读盘；`resolve`
///   命中的 etag 变了就清掉旧 data/meta 重来。
/// - 只在明确需要时（有 size/etag、大小 ≤ [maxVideoCacheBytes]、`AssetCache.enabled`）
///   由 `media_player.dart` 接管；代理起不来/写盘失败一律退回原始 content 地址。
///
/// 缓存文件在 `<应用私有目录>/asset_cache/video_cache/`，与图片 `.bin` 分开，
/// 由设置页「清理媒体缓存」一起清掉（[videoCacheBytes]/[clearVideoCache]）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'dlog.dart';

/// 视频缓存总量上限（跨进程重启仍按磁盘文件计）。
const int maxVideoCacheBytes = 512 << 20;

Directory _videoDir(Directory cacheRoot) =>
    Directory('${cacheRoot.path}/video_cache');

/// 设置页显示用：视频缓存目录当前占用（扫描失败按 0）。
Future<int> videoCacheBytes(Directory cacheRoot) async {
  var total = 0;
  try {
    final d = _videoDir(cacheRoot);
    if (!await d.exists()) return 0;
    await for (final e in d.list(followLinks: false)) {
      if (e is! File) continue;
      try {
        total += await e.length();
      } catch (_) {
        // 文件刚被删/不可读：不计入。
      }
    }
  } catch (_) {
    return total;
  }
  return total;
}

/// 清空视频缓存目录（与图片缓存一起由 `AssetCache.clear()` 调），返回删掉的
/// 视频数据文件数；顺手让当前进程里已登记的代理条目作废。
Future<int> clearVideoCache(Directory cacheRoot) async {
  final shared = VideoStreamCache._shared;
  if (shared != null &&
      shared.dir.path == _videoDir(cacheRoot).path) {
    shared._entries.clear();
  }
  var removed = 0;
  try {
    final d = _videoDir(cacheRoot);
    if (!await d.exists()) return 0;
    await for (final e in d.list(followLinks: false)) {
      if (e is! File) continue;
      final name = e.path.split(RegExp(r'[\\/]')).last;
      try {
        await e.delete();
        if (name.endsWith('.data')) removed++;
      } catch (_) {
        // 正在写/删不掉的留着下次清。
      }
    }
  } catch (_) {
    // 目录不可用按无缓存。
  }
  return removed;
}

class _Entry {
  _Entry({
    required this.id,
    required this.key,
    required this.path,
    required this.etag,
    required this.size,
    required this.upstream,
    required this.headers,
    required this.contentType,
    required this.dataFile,
  });

  final int id;
  final String key;
  final String path;
  final String etag;
  final int size;
  final Uri upstream;
  final Map<String, String> headers;
  final String? contentType;
  final File dataFile;
  bool writing = false;
}

/// 进程内一个 loopback 代理；测试可直接 `VideoStreamCache.start(dir)`，
/// 应用里只走 [shared] 单例。
class VideoStreamCache {
  VideoStreamCache._(
    this._server,
    this._client,
    this.dir, {
    required this.maxBytes,
  });

  final HttpServer _server;
  final Directory dir;
  final int maxBytes;
  final HttpClient _client;
  final Map<int, _Entry> _entries = {};
  int _nextId = 0;

  /// 诊断/测试用：本代理进入「边下边追加写盘」分支的累计次数。
  /// 同一路径两条播放同时开读时只应有 1 条在追加、另一条直通上游。
  int debugAppendStarts = 0;

  /// 正在往 `.data` 末尾追加的缓存键（`attach` 每次播放一条 entry，同路径
  /// 可能挂着多条 entry；只靠 entry 自己的 `writing` 挡不住第二条一起追加——
  /// 两条各开一个追加句柄交错写，文件就再也回不到正确字节序）。
  final Set<String> _appending = <String>{};

  static VideoStreamCache? _shared;
  static Future<VideoStreamCache>? _sharedFuture;
  static String? _sharedPath;

  /// 启动/复用一个以 `<cacheRoot>/video_cache` 为目录的代理。
  static Future<VideoStreamCache> shared(
    Directory cacheRoot, {
    int maxBytes = maxVideoCacheBytes,
  }) async {
    final dir = _videoDir(cacheRoot);
    final existing = _sharedFuture;
    if (existing != null && _sharedPath == dir.path) return existing;
    _sharedPath = dir.path;
    final future = start(dir, maxBytes: maxBytes);
    _sharedFuture = future;
    try {
      final cache = await future;
      _shared = cache;
      return cache;
    } catch (_) {
      if (identical(_sharedFuture, future)) {
        _sharedFuture = null;
        _sharedPath = null;
      }
      rethrow;
    }
  }

  /// 测试/内部用：给定目录启动独立代理（端口随机、只听 127.0.0.1）。
  static Future<VideoStreamCache> start(
    Directory dir, {
    int maxBytes = maxVideoCacheBytes,
    HttpClient? client,
  }) async {
    await dir.create(recursive: true);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final c = VideoStreamCache._(
      server,
      client ?? HttpClient(),
      dir,
      maxBytes: maxBytes,
    );
    c._client.connectionTimeout = const Duration(seconds: 15);
    server.listen(c._handle);
    return c;
  }

  /// 登记一条播放：返回播放器该用的 loopback 地址；不能/不该缓存时返回 null。
  Future<Uri?> attach({
    required String path,
    required String? etag,
    required int? size,
    required String? contentType,
    required Uri upstream,
    required Map<String, String> headers,
  }) async {
    if (etag == null || etag.isEmpty) return null;
    if (size == null || size <= 0 || size > maxBytes) return null;
    if (path.isEmpty) return null;
    final normalized = path.replaceAll('\\', '/');
    final key = sha1.convert(utf8.encode(normalized)).toString();
    final data = File('${dir.path}/$key.data');
    final meta = File('${dir.path}/$key.meta');
    try {
      await dir.create(recursive: true);
      final same = await _metaMatches(meta, normalized, etag, size);
      if (!same) {
        await _deleteQuiet(data);
        await _deleteQuiet(meta);
        await _writeMeta(meta, normalized, etag, size);
      } else if (await data.exists()) {
        final len = await data.length();
        if (len > size) {
          await _deleteQuiet(data);
        }
      }
    } catch (e) {
      DshLog.w('video cache attach failed: $e');
      return null;
    }
    final id = ++_nextId;
    _entries[id] = _Entry(
      id: id,
      key: key,
      path: normalized,
      etag: etag,
      size: size,
      upstream: upstream,
      headers: headers,
      contentType: contentType,
      dataFile: data,
    );
    unawaited(_evictIfNeeded(keepKey: key));
    return Uri.parse('http://127.0.0.1:${_server.port}/v/$id');
  }

  Future<void> dispose() async {
    _entries.clear();
    await _server.close(force: true);
    _client.close(force: true);
    if (identical(_shared, this)) {
      _shared = null;
      _sharedFuture = null;
      _sharedPath = null;
    }
  }

  /// 测试用：停掉 [shared] 单例（生产进程不需要反复重启代理）。
  static Future<void> debugStopShared() async {
    final s = _shared;
    _shared = null;
    _sharedFuture = null;
    _sharedPath = null;
    if (s != null) await s.dispose();
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      if (req.method != 'GET' && req.method != 'HEAD') {
        res.statusCode = HttpStatus.methodNotAllowed;
        await res.close();
        return;
      }
      final seg = req.uri.pathSegments;
      final entry = seg.length == 2 && seg[0] == 'v'
          ? _entries[int.tryParse(seg[1])]
          : null;
      if (entry == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final rawRange = req.headers.value(HttpHeaders.rangeHeader);
      final range = rawRange == null ? null : _parseRange(rawRange, entry.size);
      if (rawRange != null && range == null) {
        res
          ..statusCode = HttpStatus.requestedRangeNotSatisfiable
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes */${entry.size}');
        await res.close();
        return;
      }
      final start = range?.start ?? 0;
      final end = range?.end ?? (entry.size - 1);
      var cached = await _fileLength(entry.dataFile);
      if (cached > entry.size) {
        await _deleteQuiet(entry.dataFile);
        cached = 0;
      }
      final status = rawRange == null ? HttpStatus.ok : HttpStatus.partialContent;
      res.statusCode = status;
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      res.headers.set(HttpHeaders.contentTypeHeader,
          entry.contentType ?? 'application/octet-stream');
      res.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
      if (status == HttpStatus.partialContent) {
        res.headers.set(HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${entry.size}');
      }
      res.headers.set(HttpHeaders.etagHeader, entry.etag);
      if (req.method == 'HEAD') {
        await res.close();
        return;
      }
      await res.addStream(_body(entry, start, end, cached));
      await res.close();
    } catch (e) {
      // 播放器 seek/取消会直接掐连接，这类不是错误。
      final text = '$e';
      if (!text.contains('closed') && !text.contains('reset')) {
        DshLog.w('video cache proxy: $text');
      }
      try {
        await res.close();
      } catch (_) {
        // response 已经发出/断开。
      }
    }
  }

  Stream<List<int>> _body(_Entry entry, int start, int end, int cached) async* {
    final prefixEnd = cached < end + 1 ? cached : end + 1;
    final hasPrefix = start < prefixEnd;
    if (hasPrefix) {
      yield* entry.dataFile.openRead(start, prefixEnd);
    }
    final tailStart = hasPrefix ? prefixEnd : start;
    if (tailStart > end) return;
    final canAppend =
        tailStart == cached &&
        !entry.writing &&
        !_appending.contains(entry.key) &&
        cached < entry.size;
    if (!canAppend) {
      yield* await _openUpstream(entry, tailStart, end);
      return;
    }
    entry.writing = true;
    _appending.add(entry.key);
    debugAppendStarts++;
    RandomAccessFile? raf;
    try {
      raf = await entry.dataFile.open(mode: FileMode.append);
      final upstream = await _openUpstream(entry, tailStart, end);
      await for (final chunk in upstream) {
        await raf.writeFrom(chunk);
        yield chunk;
      }
      await raf.flush();
    } finally {
      try {
        await raf?.close();
      } catch (_) {
        // ignore
      }
      entry.writing = false;
      _appending.remove(entry.key);
      unawaited(_evictIfNeeded(keepKey: entry.key));
    }
  }

  Future<Stream<List<int>>> _openUpstream(
    _Entry entry,
    int start,
    int end,
  ) async {
    final req = await _client
        .getUrl(entry.upstream)
        .timeout(const Duration(seconds: 30));
    entry.headers.forEach((k, v) => req.headers.set(k, v));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final resp = await req.close().timeout(const Duration(seconds: 30));
    final full = start == 0 && end == entry.size - 1;
    if (resp.statusCode != HttpStatus.partialContent &&
        !(resp.statusCode == HttpStatus.ok && full)) {
      await resp.drain<void>();
      throw HttpException('upstream HTTP ${resp.statusCode}');
    }
    return resp;
  }

  Future<void> _evictIfNeeded({required String keepKey}) async {
    final all = <({String key, File data, File meta, int size, DateTime at})>[];
    var total = 0;
    try {
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        final name = e.path.split(RegExp(r'[\\/]')).last;
        if (!name.endsWith('.data')) continue;
        final key = name.substring(0, name.length - 5);
        final size = await e.length();
        total += size;
        all.add((
          key: key,
          data: e,
          meta: File('${dir.path}/$key.meta'),
          size: size,
          at: await e.lastModified(),
        ));
      }
    } catch (_) {
      return;
    }
    if (total <= maxBytes) return;
    all.sort((a, b) => a.at.compareTo(b.at));
    for (final it in all) {
      if (total <= maxBytes) break;
      if (it.key == keepKey) continue;
      final writing = _entries.values.any(
        (e) => e.key == it.key && e.writing,
      );
      if (writing) continue;
      try {
        if (await it.data.exists()) await it.data.delete();
        await _deleteQuiet(it.meta);
        total -= it.size;
      } catch (_) {
        // 删不掉的留着下次。
      }
    }
  }

  static Future<int> _fileLength(File f) async {
    try {
      return await f.length();
    } catch (_) {
      return 0;
    }
  }

  static Future<bool> _metaMatches(
    File meta,
    String path,
    String etag,
    int size,
  ) async {
    try {
      if (!await meta.exists()) return false;
      final j = jsonDecode(await meta.readAsString());
      if (j is! Map) return false;
      return j['p'] == path && j['e'] == etag && j['s'] == size;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _writeMeta(
    File meta,
    String path,
    String etag,
    int size,
  ) async {
    final tmp = File('${meta.path}.tmp');
    final raf = await tmp.open(mode: FileMode.write);
    try {
      await raf.writeString(
        jsonEncode({'p': path, 'e': etag, 's': size}),
      );
    } finally {
      await raf.close();
    }
    await tmp.rename(meta.path);
  }

  static Future<void> _deleteQuiet(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {
      // ignore
    }
  }

  static ({int start, int end})? _parseRange(String raw, int size) {
    final v = raw.trim();
    if (!v.startsWith('bytes=')) return null;
    final spec = v.substring(6).split(',');
    if (spec.length != 1) return null;
    final parts = spec.first.trim().split('-');
    if (parts.length != 2) return null;
    final a = parts[0].trim();
    final b = parts[1].trim();
    int start;
    int end;
    if (a.isEmpty) {
      final suffix = int.tryParse(b);
      if (suffix == null || suffix <= 0) return null;
      start = size - suffix;
      if (start < 0) start = 0;
      end = size - 1;
    } else {
      final s = int.tryParse(a);
      if (s == null || s < 0) return null;
      start = s;
      if (b.isEmpty) {
        end = size - 1;
      } else {
        final e = int.tryParse(b);
        if (e == null || e < s) return null;
        end = e >= size ? size - 1 : e;
      }
    }
    if (start < 0 || start >= size || end < start) return null;
    return (start: start, end: end);
  }
}
