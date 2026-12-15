/// 帧耗时探针（2026-12-13 用户反馈「有工具执行过程时滑动卡顿」）。
///
/// 不引入 DevTools：`SchedulerBinding.addTimingsCallback` 在引擎侧已经算好每帧的
/// build / raster 耗时，这里聚合成窗口摘要写进 `dsh.log`，真机复现完直接读日志。
/// **只在一个窗口里出现慢帧时才落盘**（idle 不写），并用 `DshLog` 的 2s 去重兜底。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../bridge/dlog.dart';

class DsPerfProbe {
  DsPerfProbe._();

  /// 慢帧阈值：60Hz 一帧 16.7ms；超过它就算掉帧。
  static const int slowMs = 17;

  /// 明显卡顿：超过 2 帧预算，用户能感觉出来。
  static const int jankMs = 34;

  static bool _started = false;
  static final List<int> _build = <int>[];
  static final List<int> _raster = <int>[];
  static DateTime _windowStart = DateTime.now();
  static int _frames = 0;
  static int _slow = 0;
  static int _jank = 0;

  /// 在 `main()` 里 runApp 之后调；重复调用无副作用。
  static void start() {
    if (_started) return;
    _started = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static int _ms(Duration d) => d.inMicroseconds ~/ 1000;

  static void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      final b = _ms(t.buildDuration);
      final r = _ms(t.rasterDuration);
      _frames += 1;
      if (b >= slowMs || r >= slowMs) _slow += 1;
      if (b >= jankMs || r >= jankMs) _jank += 1;
      _build.add(b);
      _raster.add(r);
    }
    final now = DateTime.now();
    if (now.difference(_windowStart) < const Duration(seconds: 3)) return;
    _flush(now);
  }

  static void _flush(DateTime now) {
    final frames = _frames;
    final slow = _slow;
    final jank = _jank;
    _frames = 0;
    _slow = 0;
    _jank = 0;
    _windowStart = now;
    if (frames == 0 || slow == 0) {
      _build.clear();
      _raster.clear();
      return;
    }
    final b = List<int>.from(_build)..sort();
    final r = List<int>.from(_raster)..sort();
    _build.clear();
    _raster.clear();
    int pct(List<int> v, int p) => v.isEmpty
        ? 0
        : v[((v.length - 1) * p / 100).round()];
    final line =
        '[perf] frames=$frames slow(>=$slowMs)=$slow jank(>=$jankMs)=$jank '
        'build p50=${pct(b, 50)} p95=${pct(b, 95)} max=${b.isEmpty ? 0 : b.last} '
        'raster p50=${pct(r, 50)} p95=${pct(r, 95)} max=${r.isEmpty ? 0 : r.last}';
    // 诊断日志开关可能被关掉；hilog 侧照打一份（hdc shell hilog | grep perf）。
    debugPrint(line);
    DshLog.w(line);
  }
}
