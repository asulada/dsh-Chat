/// 生成期间的临时保活（Android 前台服务 / 鸿蒙长时任务）。
///
/// 为什么要有它：手机切后台后系统会冻结进程、掐掉 socket，而一轮生成往往
/// 要跑几分钟——被掐断的只是「实时进度流」，任务还在桥上跑，回来 resync
/// 能补齐内容，但「结束提醒」和「边跑边看」都没了。所以只在**生成期间**
/// 挂一个前台服务/长时任务，生成结束立刻撤（不是常驻后台连接：
/// iOS 退后台约 30 秒进程挂起，socket 必死，只能走 APNs，桥目前没有推送通道）。
///
/// 原生侧通道名 `dsh/keepalive`：
/// - Android `android/app/src/main/kotlin/com/dsh/dshchat/KeepAlive.kt`
///   （`KeepAliveService` 是 `dataSync` 类型的前台服务，常驻通知「正在生成回答」）；
/// - 鸿蒙 `app/ohos/entry/src/main/ets/plugins/DshKeepAlivePlugin.ets`
///   （`backgroundTaskManager.startBackgroundRunning(DATA_TRANSFER)` +
///   权限 `ohos.permission.KEEP_BACKGROUND_RUNNING` + module.json5 `backgroundModes`）；
/// - iOS / 桌面没有实现：调用静默跳过（[supported] 为 false）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 生成期间的保活开关。幂等：同一目标状态不重复打通道。
class DshKeepAlive {
  DshKeepAlive._();

  static const MethodChannel _channel = MethodChannel('dsh/keepalive');

  /// 当前平台有没有原生实现（iOS / 桌面没有）。
  static bool get supported {
    if (kIsWeb) return false;
    final p = defaultTargetPlatform;
    // `TargetPlatform.ohos` 只在 Flutter-OH SDK 里（本仓三端统一用它）。
    return p == TargetPlatform.android || p == TargetPlatform.ohos;
  }

  static bool _active = false;

  /// 原生是否已按我们的要求挂上（同一目标状态的去重依据）。
  static bool get active => _active;

  /// 开/关保活。[title] 只用于通知文案（「正在生成回答」）。
  ///
  /// 失败不抛：保活是锦上添花，挂不上也不该拖垮发送流程。
  /// `on Object` 而不是 `on PlatformException`：纯 `test()` 里没有初始化
  /// binding 时，`_channel.invokeMethod` 会在 `_findBinaryMessenger` 里抛
  /// `BindingBase.checkInstance` 的 FlutterError（不是 PlatformException），
  /// 而 `ChatState.send` 会一路走到这里。
  static Future<bool> setActive(bool active, {String? title}) async {
    if (!supported || active == _active) return _active;
    try {
      final ok = await _channel.invokeMethod<bool>('setActive', <String, Object?>{
        'active': active,
        'title': ?title,
      });
      _active = ok ?? active;
    } on PlatformException catch (e) {
      _active = false;
      debugPrint('keepalive setActive($active) failed: ${e.code} ${e.message}');
    } on MissingPluginException {
      // iOS / 测试环境无实现：当作不支持，别再打通道。
      _active = false;
    } on Object catch (e) {
      // 没有 binding 的纯单测（BindingBase.checkInstance）等：静默跳过。
      _active = false;
      debugPrint('keepalive setActive($active) unavailable: $e');
    }
    return _active;
  }

  /// 测试收尾：把去重状态清空（防止用例间互相影响）。
  @visibleForTesting
  static void resetForTest() {
    _active = false;
  }
}
