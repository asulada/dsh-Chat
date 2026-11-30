/// 本地数据清除与撤回同意（隐私政策「六、数据删除」承诺的实现）。
///
/// 鸿蒙 50104 §7.5 / §12.17 要求：用户撤回同意后必须能停止收集、清掉
/// 已收集的本地数据，并给出可到达的入口。应用不运营服务器，本地只有
/// shared_preferences 里的少量键 + 诊断日志文件，这里一次性清干净。
///
/// 清理范围（与 docs/design-tokens 无关、与 legal_docs.dart 的表述一一对应）：
/// - `dsh.credentials`：服务端地址与配对令牌；
/// - `dsh.hosts`：历史主机记录；
/// - `dsh.settings`：主题、字号、通知开关等本地偏好；
/// - `notify_*`：通知偏好；
/// - `update.skippedVersion`：更新提示的跳过记录；
/// - `legal_consent_version`：同意标记（撤回即删除）。
///
/// 诊断日志文件（`dsh.log`）由 DshLog 管理，删除时一并清掉。
library;

import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../bridge/credentials.dart';
import '../bridge/dlog.dart';
import '../bridge/device.dart';
import '../bridge/hosts.dart';
import '../design/app_settings.dart';
import 'legal_docs.dart';
import 'notify_prefs.dart';

/// 本地数据的清理口径（单条一条，供隐私政策与设置页共用）。
class LocalDataWipe {
  const LocalDataWipe._();

  /// 需要清掉的 shared_preferences 键。
  static const List<String> preferenceKeys = <String>[
    'dsh.credentials',
    'dsh.hosts',
    'dsh.settings',
    'notify_enabled',
    'notify_done',
    'notify_failed',
    'notify_approval',
    'notify_question',
    'update.skippedVersion',
    kConsentPrefKey,
  ];

  /// 清除全部本地数据（含撤回同意标记）。
  ///
  /// 返回是否成功：偏好键与日志文件任一失败都算失败（宁可让用户重试，
  /// 也不要谎称已经删干净）。
  static Future<bool> wipeAll() async {
    var ok = true;
    try {
      final sp = await SharedPreferences.getInstance();
      for (final key in preferenceKeys) {
        await sp.remove(key);
      }
    } catch (_) {
      ok = false;
    }
    // 内存里的缓存也得同步清掉，否则重连后旧凭证还在内存里。
    await DshCredentials.clear();
    await DshHosts.clear();
    // 偏好单例复位（主题/字号/通知开关回到默认）。
    try {
      await appSettings.reset();
    } catch (_) {
      ok = false;
    }
    try {
      await NotifyPrefs.instance.load();
    } catch (_) {
      ok = false;
    }
    if (!await wipeLogFile()) ok = false;
    return ok;
  }

  /// 只撤回同意（保留其它本地数据）。
  ///
  /// 撤回后需要重启应用（或重新挂载同意页）才会再次弹出同意页。
  static Future<bool> revokeConsent() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(kConsentPrefKey);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 删掉本地诊断日志文件（若已启用）。
  static Future<bool> wipeLogFile() async {
    try {
      final path = DshLog.resolvePath(filesDir: DshDevice.filesDir);
      final f = File(path);
      if (await f.exists()) await f.delete();
      return true;
    } catch (_) {
      return false;
    }
  }
}
