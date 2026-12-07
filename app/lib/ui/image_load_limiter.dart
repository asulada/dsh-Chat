/// 正文图片取字节的三个护栏（2026-12-07 真机「路径解析失败（HTTP 429）」）。
///
/// 一次进屏几十张图、每张两次 REST 请求，桥的每对端 120 次/分钟配额一撞就是 429
/// （归因见 `bridge/gateway_retry.dart` 头注释）。所以：
/// 1. [ImageLoadLimiter] —— 同一时刻最多 N 张在取，其余排队（先进先出 = 靠上的先出图）；
/// 2. [FailureCooldown] —— 刚被限流的路径 10 秒内不再打桥，划走再划回来不会自己续上 429；
/// 3. [LruByteCache] —— 字节缓存带上限，长会话几十张原图不至于把内存吃满。
///
/// 三个都是纯 Dart、无 Flutter 依赖，单测 `test/image_load_limiter_test.dart` 直接调。
library;

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

/// 并发闸：FIFO 排队，同时最多 [maxConcurrent] 个任务在跑。
class ImageLoadLimiter {
  ImageLoadLimiter({this.maxConcurrent = 4});

  final int maxConcurrent;

  int _active = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  /// 正在跑的任务数（测试断言用）。
  int get active => _active;

  /// 在排队的任务数（测试断言用）。
  int get waiting => _waiters.length;

  /// 排队取一个名额 → 跑 [task] → 无论成功失败都还名额。
  Future<T> run<T>(Future<T> Function() task) async {
    await _acquire();
    try {
      return await task();
    } finally {
      _release();
    }
  }

  Future<void> _acquire() {
    if (_active < maxConcurrent) {
      _active++;
      return Future<void>.value();
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    return waiter.future;
  }

  void _release() {
    if (_waiters.isEmpty) {
      _active--;
      return;
    }
    // 名额直接转手给队首，_active 保持不变。
    _waiters.removeFirst().complete();
  }
}

/// 失败冷却：记下「刚失败过的 key」，窗口内 [blocked] 为真。
///
/// 只由调用方在**值得等一下**的错误上 record（桥限流 429）；路径错、404 这类
/// 记了也没意义，反而会把用户修好文件后的重试挡住。
class FailureCooldown {
  FailureCooldown({
    this.window = const Duration(seconds: 10),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final Duration window;
  final DateTime Function() _now;
  final Map<String, DateTime> _until = {};

  bool blocked(String key) {
    final until = _until[key];
    if (until == null) return false;
    if (_now().isBefore(until)) return true;
    _until.remove(key); // 过期即清，免得这张表只增不减。
    return false;
  }

  void record(String key) => _until[key] = _now().add(window);

  void clear(String key) => _until.remove(key);

  void clearAll() => _until.clear();

  /// 冷却中的条目数（测试断言用）。
  int get length => _until.length;
}

/// 按字节数淘汰的 LRU 字节缓存（key 一般是绝对路径）。
class LruByteCache {
  LruByteCache({this.maxBytes = 48 << 20});

  /// 上限（默认 48 MiB）。单张就超上限时它自己也会被挤掉 —— 宁可重下，不炸内存。
  final int maxBytes;

  final LinkedHashMap<String, Uint8List> _items = LinkedHashMap<String, Uint8List>();
  int _bytes = 0;

  int get length => _items.length;

  /// 当前占用字节数（测试断言用）。
  int get totalBytes => _bytes;

  /// 取命中即刷新「最近用过」（LRU 的 touch）。
  Uint8List? get(String key) {
    final hit = _items.remove(key);
    if (hit == null) return null;
    _items[key] = hit;
    return hit;
  }

  void put(String key, Uint8List bytes) {
    final old = _items.remove(key);
    if (old != null) _bytes -= old.length;
    _items[key] = bytes;
    _bytes += bytes.length;
    while (_bytes > maxBytes && _items.isNotEmpty) {
      final oldest = _items.keys.first;
      final dropped = _items.remove(oldest);
      if (dropped != null) _bytes -= dropped.length;
    }
  }

  Uint8List? remove(String key) {
    final old = _items.remove(key);
    if (old == null) return null;
    _bytes -= old.length;
    return old;
  }

  void clear() {
    _items.clear();
    _bytes = 0;
  }
}
