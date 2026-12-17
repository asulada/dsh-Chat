/// 资源文件（正文里的工作区图片）磁盘缓存。
///
/// 口径来源（2026-12-08 用户拍板）：**缓存写手机本地盘、桥不动、设置里给开关默认打开**。
/// 目标是「二次滚动 0 请求 0 字节」：同一张图第二次进屏时连 `roots/resolve` 都不发，
/// 直接从私有目录读回字节；缓存过期后先花一次 `resolve`（几百字节）比对弱验证器，
/// 对得上就继续用本地字节，仍然不发 `content` 请求。
///
/// 为什么不用 sha256：桥的 `etagFromStat()`（`dsh-remote-bridge/src/host/file-service.ts:409`）
/// 已经把 `W/"<size base36>-<mtime base36>"` 写在 `/roots/{id}/content` 的 `ETag` 头上，
/// 客户端拿 `roots/resolve` 应答里的 `size` + `modifiedAt` 按**同一算法**自己就能算出来
/// （[weakEtagOf]）——于是桥侧一行不用改，也没有谁要算哈希。
///
/// 落盘格式（单文件，避免「字节 + 元信息」两个文件不同步）：
/// `<sha1(路径)>.bin` = 一行 JSON 头（`{"p":路径,"e":etag,"t":存入毫秒,"s":字节数}`）
/// + `\n` + 原始字节。写入先落 `.tmp` 再 rename，避免读到半个文件。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'gateway.dart';
import 'video_cache.dart';

/// 一条缓存记录的元信息（正文在头行之后）。
class AssetCacheEntry {
  const AssetCacheEntry({
    required this.path,
    required this.etag,
    required this.savedAt,
    required this.size,
  });

  /// 会话里的绝对路径（反斜杠已归一成 `/`，与取图链路同一口径）。
  final String path;

  /// 存入时的弱验证器；空串表示「算不出来」（缺 `size`/`modifiedAt`），只能靠时效。
  final String etag;

  final DateTime savedAt;

  /// 正文字节数。
  final int size;
}

/// 磁盘缓存本体。测试可直接 new 一个指向临时目录的实例（见 `test/asset_cache_test.dart`）。
class AssetCache {
  AssetCache({
    required this.dir,
    this.maxBytes = 128 << 20,
    this.maxEntryBytes = 32 << 20,
    this.freshFor = const Duration(minutes: 10),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  /// 目录（通常在 app 私有目录下的 `asset_cache/`）。
  final Directory dir;

  /// 总量上限：超了就按「最久没用」淘汰（文件 mtime 就是「上次用到」）。
  final int maxBytes;

  /// 单条上限：一张 30 MiB 的原图会把整个缓存挤空，宁可让它每次重取。
  final int maxEntryBytes;

  /// 新鲜窗口：窗口内**完全不问桥**。过了窗口才花一次 `resolve` 复验。
  ///
  /// 10 分钟的依据：真机上「往上翻看历史图片」都发生在一两分钟里；
  /// 窗口再长就会把「桥侧文件被改过」的发现时间拖得太久。
  final Duration freshFor;

  final DateTime Function() _now;

  /// 设置页开关（与 `DshLog.enabled` 同一套路：由 main 的监听同步过来）。
  static bool enabled = true;

  static AssetCache? _instance;

  /// 全局实例；`init()` 没跑或拿不到私有目录时为 null（＝不缓存）。
  static AssetCache? get instance => _instance;

  /// 目录解析：优先原生回传的私有目录，Android 退回固定路径，
  /// 其它平台（含测试/桌面）返回 null —— 不缓存，绝不影响取图。
  static Directory? resolveDir({String? filesDir}) {
    if (filesDir != null && filesDir.isNotEmpty) {
      return Directory('$filesDir/asset_cache');
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return Directory('/data/data/com.dsh.dshchat/files/asset_cache');
    }
    return null;
  }

  /// main() 里调用；拿不到目录就静默不缓存。
  static void init({String? filesDir}) {
    final d = resolveDir(filesDir: filesDir);
    _instance = d == null ? null : AssetCache(dir: d);
  }

  /// 测试用：清掉全局实例。
  @visibleForTesting
  static void debugReset() {
    _instance = null;
    enabled = true;
  }

  final Map<String, AssetCacheEntry> _index = {};
  int _totalBytes = 0;
  bool _scanned = false;

  /// 已用空间（含头行，按文件长度算）。
  int get totalBytes => _totalBytes;

  /// 读末尾的大小标签（设置页显示用）。
  static String formatBytes(int bytes) {
    if (bytes >= 1 << 20) {
      return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).round()} KB';
    return '$bytes B';
  }

  /// 当前占用（设置页直接 `await` 它，扫描只跑一次）。
  Future<String> usageLabel() async {
    await _ensureScanned();
    return formatBytes(_totalBytes + await videoCacheBytes(dir));
  }

  Future<AssetCacheEntry?> entry(String path) async {
    final idx = await _ensureScanned();
    return idx[_hashOf(path)];
  }

  bool isFresh(AssetCacheEntry e) => _now().difference(e.savedAt) < freshFor;

  /// 读回字节；文件不在/头坏了/读失败一律 null（调用方当作未命中）。
  Future<Uint8List?> bytes(String path) async {
    final f = File(_fileFor(_hashOf(path)));
    try {
      final all = await f.readAsBytes();
      final nl = all.indexOf(10);
      if (nl < 0 || nl + 1 >= all.length) return null;
      return Uint8List.sublistView(all, nl + 1);
    } catch (_) {
      return null;
    }
  }

  /// 「内容永不变」的资源（会话内已落定的正文图片/视频缩略图）走这里：
  /// 键由调用方自己拼（如 `chat:<cacheKey>`），不比对 etag，读得到就直接用。
  ///
  /// 桥的 openapi 没有「不可变资源」语义，这个入口只服务客户端自己的键；
  /// 命中/落盘都走 [_fileFor] 的同一套哈希文件名，`entry()` 里没有它的索引
  /// 也不会被误判成「过期要重取」（复验流程只认绝对路径键）。
  Future<Uint8List> loadImmutable(
    String key,
    Future<Uint8List> Function() fetch,
  ) async {
    final hit = await bytes(key);
    if (hit != null) return hit;
    final fresh = await fetch();
    await store(key, 'immutable', fresh);
    return fresh;
  }

  /// 复验通过后刷新「上次用到」（LRU 依据）+ 本进程内的新鲜度。
  Future<void> touch(String path) async {
    final hash = _hashOf(path);
    final e = _index[hash];
    if (e == null) return;
    _index[hash] = AssetCacheEntry(
      path: e.path,
      etag: e.etag,
      savedAt: _now(),
      size: e.size,
    );
    try {
      await File(_fileFor(hash)).setLastModified(_now());
    } catch (_) {
      // 时间戳刷新失败不影响正确性，只影响淘汰顺序。
    }
  }

  /// 落盘。任何异常都吞掉：缓存是纯优化，绝不能把取图搞挂。
  Future<void> store(String path, String etag, Uint8List bytes) async {
    if (!enabled) return;
    if (bytes.lengthInBytes > maxEntryBytes) return;
    final hash = _hashOf(path);
    try {
      await dir.create(recursive: true);
      final header = jsonEncode({
        'p': path,
        'e': etag,
        't': _now().millisecondsSinceEpoch,
        's': bytes.lengthInBytes,
      });
      final tmp = File('${dir.path}/$hash.tmp');
      final raf = await tmp.open(mode: FileMode.write);
      try {
        await raf.writeFrom(utf8.encode('$header\n'));
        await raf.writeFrom(bytes);
      } finally {
        await raf.close();
      }
      await tmp.rename(_fileFor(hash));
      final old = _index[hash];
      if (old != null) _totalBytes -= old.size;
      _index[hash] = AssetCacheEntry(
        path: path,
        etag: etag,
        savedAt: _now(),
        size: bytes.lengthInBytes,
      );
      _totalBytes += bytes.lengthInBytes;
    } catch (_) {
      return;
    }
    await _evictIfNeeded();
  }

  /// 清空（设置页「清理图片缓存」）。返回删掉的条数。
  Future<int> clear() async {
    var removed = 0;
    try {
      if (await dir.exists()) {
        await for (final e in dir.list(followLinks: false)) {
          if (e is! File) continue;
          try {
            await e.delete();
            removed++;
          } catch (_) {
            // 删不掉的留着，下轮淘汰还会遇到。
          }
        }
      }
    } catch (_) {
      // 目录都列不出来就当作无缓存。
    }
    try {
      removed += await clearVideoCache(dir);
    } catch (_) {
      // 视频目录清不掉不影响图片缓存。
    }
    _index.clear();
    _totalBytes = 0;
    _scanned = true;
    return removed;
  }

  String _fileFor(String hash) => '${dir.path}/$hash.bin';

  static String _hashOf(String path) =>
      sha1.convert(utf8.encode(path)).toString();

  /// 首次使用时扫一遍目录建索引（只跑一次；失败也不重试，缓存只是优化）。
  Future<Map<String, AssetCacheEntry>> _ensureScanned() async {
    if (_scanned) return _index;
    _scanned = true;
    try {
      // 扫描是**权威来源**：先把「扫描前那几次 store 记的账」清掉再求和，
      // 否则同一批字节会被记两遍，总量虚高、刚写的条目会被自己挤出去
      // （2026-12-08 单测「超总量按最久没用淘汰」抓到）。
      _index.clear();
      _totalBytes = 0;
      if (!await dir.exists()) return _index;
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        final name = e.path.split(RegExp(r'[\\/]')).last;
        if (!name.endsWith('.bin')) {
          // 上次写到一半的 `.tmp`：直接清掉。
          try {
            await e.delete();
          } catch (_) {
            // ignore
          }
          continue;
        }
        final hash = name.substring(0, name.length - 4);
        final head = await _readHeader(e);
        if (head == null) {
          // 头坏了/文件被截断：不认这条，顺手删掉免得一直占地方。
          try {
            await e.delete();
          } catch (_) {
            // ignore
          }
          continue;
        }
        _index[hash] = head;
        try {
          _totalBytes += await e.length();
        } catch (_) {
          _totalBytes += head.size;
        }
      }
      await _evictIfNeeded();
    } catch (_) {
      // 目录不可用：按空缓存继续。
    }
    return _index;
  }

  Future<AssetCacheEntry?> _readHeader(File f) async {
    RandomAccessFile? raf;
    try {
      raf = await f.open();
      final buf = await raf.read(1024);
      final nl = buf.indexOf(10);
      if (nl < 0) return null;
      final j = jsonDecode(utf8.decode(buf.sublist(0, nl)));
      if (j is! Map) return null;
      final p = j['p'];
      final t = j['t'];
      final s = j['s'];
      if (p is! String || t is! int || s is! int) return null;
      return AssetCacheEntry(
        path: p,
        etag: j['e'] is String ? j['e'] as String : '',
        savedAt: DateTime.fromMillisecondsSinceEpoch(t),
        size: s,
      );
    } catch (_) {
      return null;
    } finally {
      try {
        await raf?.close();
      } catch (_) {
        // ignore
      }
    }
  }

  /// 超上限就删「最久没用」的（mtime 最小）。
  Future<void> _evictIfNeeded() async {
    if (_totalBytes <= maxBytes) return;
    final files = <File, DateTime>{};
    try {
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        DateTime at;
        try {
          at = await e.lastModified();
        } catch (_) {
          at = DateTime.fromMillisecondsSinceEpoch(0);
        }
        final name = e.path.split(RegExp(r'[\\/]')).last;
        final known = name.endsWith('.bin')
            ? _index[name.substring(0, name.length - 4)]
            : null;
        // 内存里记的「上次用到」比盘上 mtime 更准（mtime 刷新失败时也不会退化成先进先出）。
        if (known != null && known.savedAt.isAfter(at)) at = known.savedAt;
        files[e] = at;
      }
    } catch (_) {
      return;
    }
    final ordered = files.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    for (final it in ordered) {
      if (_totalBytes <= maxBytes) break;
      final name = it.key.path.split(RegExp(r'[\\/]')).last;
      int size = 0;
      try {
        size = await it.key.length();
      } catch (_) {
        // ignore
      }
      try {
        await it.key.delete();
      } catch (_) {
        continue;
      }
      _totalBytes -= size;
      if (name.endsWith('.bin')) {
        _index.remove(name.substring(0, name.length - 4));
      }
    }
    if (_totalBytes < 0) _totalBytes = 0;
  }
}

/// 客户端自算的弱验证器：与桥 `etagFromStat()`
/// （`dsh-remote-bridge/src/host/file-service.ts:409`）**同一算法** ——
/// `W/"<size base36>-<mtime 毫秒 base36>"`，都取整、都 base36。
///
/// 拿不到 `size`/`modifiedAt`（应答缺字段）时返回 null：这时只能靠时长判断新旧。
String? weakEtagOf(ResolvedFile f) {
  final size = f.size;
  final mtime = f.modifiedAt;
  if (size == null || mtime == null) return null;
  final s = (size < 0 ? 0 : size).toRadixString(36);
  final m = (mtime < 0 ? 0 : mtime).toRadixString(36);
  return 'W/"$s-$m"';
}

/// 带磁盘缓存的取字节决策（网络部分由调用方注入，单测可直接喂假函数）。
///
/// [resolveEtag] 只在「本地有记录、但已过新鲜窗口」时才被调用：拿到当前的弱验证器
/// 与记录比对，一致就继续用本地字节（**不发内容请求**），不一致才 [fetch]。
Future<Uint8List> loadViaAssetCache({
  required String path,
  required AssetCache cache,
  required Future<String?> Function() resolveEtag,
  required Future<Uint8List> Function() fetch,
  bool alwaysResolve = false,
}) async {
  final entry = await cache.entry(path);
  if (!alwaysResolve && entry != null && cache.isFresh(entry)) {
    final hit = await cache.bytes(path);
    if (hit != null) {
      await cache.touch(path);
      return hit;
    }
  }
  final etag = await resolveEtag();
  if (entry != null && etag != null && etag == entry.etag) {
    final hit = await cache.bytes(path);
    if (hit != null) {
      await cache.touch(path);
      return hit;
    }
  }
  final bytes = await fetch();
  await cache.store(path, etag ?? '', bytes);
  return bytes;
}

/// 工作区图片取字节（正文 `DsMarkdownImage` 与图片查看器共用这条）。
///
/// 三步：磁盘缓存命中就返回 → 否则 `roots/resolve`（拿 rootId/WirePath/弱验证器）
/// → 复验通过就用本地字节，否则 `roots/{id}/content` 取字节并落盘。
Future<Uint8List> loadWorkspaceImageBytesCached(
  GatewayClient gateway,
  String absolutePath,
) {
  final cache = AssetCache.instance;
  if (!AssetCache.enabled || cache == null) {
    return _loadOverNetwork(gateway, absolutePath);
  }
  ResolvedFile? resolved;
  return loadViaAssetCache(
    path: absolutePath,
    cache: cache,
    resolveEtag: () async {
      resolved = await gatewayResolvePath(gateway, absolutePath);
      return weakEtagOf(resolved!);
    },
    fetch: () async {
      resolved ??= await gatewayResolvePath(gateway, absolutePath);
      final bytes = await gatewayReadFileBytes(
        gateway,
        resolved!.rootId,
        resolved!.path,
      );
      return Uint8List.fromList(bytes);
    },
  );
}

Future<Uint8List> _loadOverNetwork(
  GatewayClient gateway,
  String absolutePath,
) async {
  final resolved = await gatewayResolvePath(gateway, absolutePath);
  final bytes = await gatewayReadFileBytes(
    gateway,
    resolved.rootId,
    resolved.path,
  );
  return Uint8List.fromList(bytes);
}
