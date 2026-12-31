/// 应用内偏好（纯本地，宪法 §4/§8：与桥接凭据分库，读偏好失败不该让聊天页起不来）。
///
/// 对照 dsh-companion data/AppPreferences.kt：
/// - 枚举存 name 不存 ordinal（调整枚举顺序不会把老用户「深色」静默读成「浅色」）；
/// - 字号 normalizeFontScale 夹 0.8..1.5，NaN/Inf 回落 1.0（否则界面尺寸 NaN 白屏）；
/// - effectiveFontScale 与系统字号相乘而非覆盖（尊重无障碍设置，见 ui/theme/AppFontScale.kt）。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show TextScaler;
import 'package:shared_preferences/shared_preferences.dart';

enum AppThemeMode { system, light, dark }

/// 应用内字号缩放：把「系统无障碍字号」与「应用内缩放」相乘而非覆盖，
/// 对齐 dsh-companion ui/theme/AppFontScale.kt 的 ScaledDensity（base.fontScale * appScale）。
///
/// 不能简单用 `TextScaler.linear(appScale)`：那会丢掉用户在系统设置里调大的字号。
/// `textScaleFactor` 只是向后兼容的估计值，用 `scale(1.0)` 推导，避免触碰已废弃成员。
@immutable
class AppFontScaler implements TextScaler {
  const AppFontScaler(this.base, this.appScale);

  final TextScaler base;
  final double appScale;

  @override
  double scale(double fontSize) => base.scale(fontSize) * appScale;

  @override
  double get textScaleFactor => scale(1.0);

  @override
  TextScaler clamp({
    double minScaleFactor = 0,
    double maxScaleFactor = double.infinity,
  }) => AppFontScaler(
    base.clamp(minScaleFactor: minScaleFactor, maxScaleFactor: maxScaleFactor),
    appScale,
  );

  @override
  bool operator ==(Object other) =>
      other is AppFontScaler &&
      other.base == base &&
      other.appScale == appScale;

  @override
  int get hashCode => Object.hash(base, appScale);

  @override
  String toString() => '$base × ${appScale}x';
}

enum BusySendMode { queue, steer }

/// 「通用设置 · 工作步骤展示」：希望看到多少工具调用细节。
///
/// 持久化存官方 token 字符串（[jsonName]），不存 ordinal/name，
/// 与官方语义对齐（detailed 为默认）。
enum WorkStepsDetail {
  concise('concise'),
  standard('standard'),
  detailed('detailed'),
  verbose('verbose');

  const WorkStepsDetail(this.jsonName);

  /// 官方语义 token：verbose 完全展开、从不折叠。
  final String jsonName;

  static WorkStepsDetail fromJsonName(String? v) =>
      WorkStepsDetail.values.firstWhere(
        (e) => e.jsonName == v,
        orElse: () => WorkStepsDetail.detailed,
      );
}

/// 「通用设置 · 工作步骤收起时机」：何时自动收起工作步骤。
enum CollapseTiming {
  completion('completion'),
  nextInput('next-input');

  const CollapseTiming(this.jsonName);

  final String jsonName;

  static CollapseTiming fromJsonName(String? v) =>
      CollapseTiming.values.firstWhere(
        (e) => e.jsonName == v,
        orElse: () => CollapseTiming.completion,
      );
}

/// 「通用设置 · 收起后显示的回复」：工作步骤收起后保留哪些助手回复。
enum FoldedReplies {
  all('all'),
  finalOnly('final');

  const FoldedReplies(this.jsonName);

  final String jsonName;

  static FoldedReplies fromJsonName(String? v) => FoldedReplies.values
      .firstWhere((e) => e.jsonName == v, orElse: () => FoldedReplies.all);
}

/// 「工作步骤展示」四档的组聚合方式（官方 Web policy 逆向）：
/// collapsed=组折叠行+可展开列表（standard）；history=同 collapsed 且行带
/// 详情（detailed）；none=逐条平铺无组标题（verbose）。
enum WorkStepGrouping { collapsed, history, none }

/// 「工作步骤展示」四档在会话页的落地参数（官方 Web policy 逐档核对）。
/// 派生 getter，不持久化——持久化只存官方 token（jsonName）。
extension WorkStepsDetailPolicy on WorkStepsDetail {
  /// 组聚合方式（none 时会话页按平铺逐条工具行渲染）。
  WorkStepGrouping get stepGrouping => switch (this) {
    WorkStepsDetail.verbose => WorkStepGrouping.none,
    WorkStepsDetail.detailed => WorkStepGrouping.history,
    _ => WorkStepGrouping.collapsed,
  };

  /// 运行中过程组标题是否附加「 · 细节」（官方 concise/verbose 均 false）。
  bool get liveProcessDetail =>
      this == WorkStepsDetail.standard || this == WorkStepsDetail.detailed;

  /// 已完成轮的「深度思考」折叠行是否显示一行正文预览（concise 只留标题）。
  bool get settledReasoningPreview => this != WorkStepsDetail.concise;

  /// 已完成的轮是否折叠工作步骤（verbose 平铺，无组可折叠）。
  bool get foldCompletedTurns => this != WorkStepsDetail.verbose;
}

/// 顶层纯函数：NaN/Inf → 1.0，否则夹到 [0.8, 1.5]（对齐 AppPreferences.kt:213）。
double normalizeFontScale(double value) =>
    value.isFinite ? value.clamp(0.8, 1.5).toDouble() : 1.0;

class AppSettings extends ChangeNotifier {
  AppSettings();

  static const String _key = 'dsh.settings';

  AppThemeMode _themeMode = AppThemeMode.system;
  double _fontScale = 1.0;
  bool _fontFollowsSystem = false;
  BusySendMode _busySendMode = BusySendMode.queue;
  bool _diagLog = true;
  bool _autoFollow = true;
  WorkStepsDetail _workStepsDetail = WorkStepsDetail.detailed;
  CollapseTiming _collapseTiming = CollapseTiming.completion;
  FoldedReplies _foldedReplies = FoldedReplies.all;
  bool _codeWorkView = false;

  /// 「输入时自动滚到底部」：用户在输入框打字时，正文列表是否跟到底部。
  ///
  /// 用户 2026-12-05 要求：往上翻着历史打字，正文不该自己跳到最底部——
  /// 只有点发送才跳。这个开关默认打开（＝既有行为），关掉后「打字就跳」消失，
  /// 发送、模型回复这些仍然贴底。
  bool _inputJumpToBottom = true;

  /// 「缓存图片到本地」：正文里的工作区图片按 (路径, 弱 etag) 存到 app 私有目录，
  /// 第二次进屏不再联网（`bridge/asset_cache.dart`）。
  ///
  /// 用户 2026-12-08 拍板：缓存写手机本地盘、桥不动、这个开关**默认打开**。
  bool _assetDiskCache = true;

  /// 更新检查与 APK 下载的代理（`socks5://host:port` / `http://host:port`，
  /// 空串 = 直连）。dart:io 不读系统代理，必须 App 内自己给（2026-12-02）。
  String _updateProxy = '';

  /// 代理开关（2026-12-02 用户要求）：**填了地址不等于启用**。关着时检查
  /// 更新与下载一律直连，地址留着——下次打开开关就直接用，不用重填。
  bool _updateProxyEnabled = false;
  /// iroh 隧道开关（实验性第二通道，默认关；关了行为与以前逐字相同）。
  bool _irohEnabled = false;

  /// 向桥申报客户端环境（名称/平台/系统/屏幕/语言，默认开）。
  ///
  /// 桥可据此把一行 client-brief 注入模型上下文（窄屏适配、客户端语言）；
  /// 关掉后请求一个字节都不带，行为与未实现前一致。
  bool _clientBrief = true;

  /// iroh 中继模式：ap（公共）/ custom（自建，必填 https）/ off（不用中继）。
  String _irohRelayMode = 'ap';
  String _irohRelayUrl = '';

  /// 「大文件下载阈值」：大于它的文件走 HTTP Range 分块落盘 + 断点续传通道
  /// （`bridge/large_file_download.dart`），不再整份读进内存（2026-12-31）。
  int _largeFileThresholdMb = 50;

  AppThemeMode get themeMode => _themeMode;
  double get fontScale => _fontScale;
  bool get fontFollowsSystem => _fontFollowsSystem;
  BusySendMode get busySendMode => _busySendMode;
  bool get diagLog => _diagLog;

  /// 正文图片落盘缓存（10 分钟内重复看不再走桥）。

  /// 新回复到达时自动贴底。关掉后只有自己发消息才滚到底，
  /// 往上翻历史时不会被流式正文拽走。
  bool get autoFollow => _autoFollow;
  WorkStepsDetail get workStepsDetail => _workStepsDetail;
  CollapseTiming get collapseTiming => _collapseTiming;
  FoldedReplies get foldedReplies => _foldedReplies;
  bool get codeWorkView => _codeWorkView;
  bool get inputJumpToBottom => _inputJumpToBottom;
  bool get assetDiskCache => _assetDiskCache;
  String get updateProxy => _updateProxy;
  bool get updateProxyEnabled => _updateProxyEnabled;

  /// 真正要用的代理：开关没开就是空串（各调用点只认这一个）。
  String get updateProxyInUse => _updateProxyEnabled ? _updateProxy : '';
  bool get irohEnabled => _irohEnabled;

  bool get clientBrief => _clientBrief;
  String get irohRelayMode => _irohRelayMode;
  String get irohRelayUrl => _irohRelayUrl;

  /// 大文件下载阈值（MB，1..2048，默认 50）与换算后的字节数。
  int get largeFileThresholdMb => _largeFileThresholdMb;
  int get largeFileThresholdBytes => _largeFileThresholdMb * 1024 * 1024;

  /// 与系统字号相乘的系数：跟随系统时为 1.0（即只用系统无障碍字号），
  /// 否则为应用内设定的缩放（对齐 AppPreferences.effectiveFontScale()）。
  double get effectiveFontScale => _fontFollowsSystem ? 1.0 : _fontScale;

  Future<void> load() async {
    Map<String, dynamic>? j;
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw != null) {
        j = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      }
    } on FormatException {
      j = null; // 坏 JSON：保留默认
    } catch (_) {
      j = null; // 测试环境无插件 / 平台异常：保留默认，绝不让聊天页起不来
    }
    if (j != null) {
      // 按 name 读取，不依赖枚举顺序（对齐 AppPreferences.kt 存 name 不存 ordinal）。
      final tm = j['themeMode'];
      _themeMode = tm is String
          ? (AppThemeMode.values.asNameMap()[tm] ?? AppThemeMode.system)
          : AppThemeMode.system;
      final fs = j['fontScale'];
      _fontScale = fs is num ? normalizeFontScale(fs.toDouble()) : 1.0;
      _fontFollowsSystem = j['fontFollowsSystem'] == true;
      final bm = j['busySendMode'];
      _busySendMode = bm is String
          ? (BusySendMode.values.asNameMap()[bm] ?? BusySendMode.queue)
          : BusySendMode.queue;
      _diagLog = j['diagLog'] != false;
      _clientBrief = j['clientBrief'] != false;
      _autoFollow = j['autoFollow'] != false;
      final wsd = j['workStepsDetail'];
      _workStepsDetail = WorkStepsDetail.fromJsonName(
        wsd is String ? wsd : null,
      );
      final ct = j['collapseTiming'];
      _collapseTiming = CollapseTiming.fromJsonName(ct is String ? ct : null);
      final fr = j['foldedReplies'];
      _foldedReplies = FoldedReplies.fromJsonName(fr is String ? fr : null);
      _codeWorkView = j['codeWorkView'] == true;
      _inputJumpToBottom = j['inputJumpToBottom'] != false;
      _assetDiskCache = (j['assetDiskCache'] ?? j['imageCache']) != false;
      final up = j['updateProxy'];
      _updateProxy = up is String ? up.trim() : '';
      _updateProxyEnabled = j['updateProxyEnabled'] == true;
      _irohEnabled = j['irohEnabled'] == true;
      final rm = j['irohRelayMode'];
      _irohRelayMode =
          rm is String && (rm == 'ap' || rm == 'custom' || rm == 'off')
          ? rm
          : 'ap';
      final ru = j['irohRelayUrl'];
      _irohRelayUrl = ru is String ? ru : '';
      final lf = j['largeFileThresholdMb'];
      if (lf is num) _largeFileThresholdMb = clampLargeFileThresholdMb(lf.round());
    }
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(
        _key,
        jsonEncode({
          'themeMode': _themeMode.name,
          'fontScale': _fontScale,
          'fontFollowsSystem': _fontFollowsSystem,
          'busySendMode': _busySendMode.name,
          'diagLog': _diagLog,
          'clientBrief': _clientBrief,
          'autoFollow': _autoFollow,
          'workStepsDetail': _workStepsDetail.jsonName,
          'collapseTiming': _collapseTiming.jsonName,
          'foldedReplies': _foldedReplies.jsonName,
          'codeWorkView': _codeWorkView,
          'inputJumpToBottom': _inputJumpToBottom,
          'assetDiskCache': _assetDiskCache,
          'updateProxy': _updateProxy,
          'updateProxyEnabled': _updateProxyEnabled,
          'irohEnabled': _irohEnabled,
          'irohRelayMode': _irohRelayMode,
          'irohRelayUrl': _irohRelayUrl,
          'largeFileThresholdMb': _largeFileThresholdMb,
        }),
      );
    } catch (_) {
      // 持久化失败不影响本次会话内的偏好生效。
    }
  }

  void setThemeMode(AppThemeMode v) {
    if (_themeMode == v) return;
    _themeMode = v;
    notifyListeners();
    _save();
  }

  void setFontScale(double v) {
    final n = normalizeFontScale(v);
    if (_fontScale == n) return;
    _fontScale = n;
    notifyListeners();
    _save();
  }

  void setFontFollowsSystem(bool v) {
    if (_fontFollowsSystem == v) return;
    _fontFollowsSystem = v;
    notifyListeners();
    _save();
  }

  void setBusySendMode(BusySendMode v) {
    if (_busySendMode == v) return;
    _busySendMode = v;
    notifyListeners();
    _save();
  }

  void setDiagLog(bool v) {
    if (_diagLog == v) return;
    _diagLog = v;
    notifyListeners();
    _save();
  }

  void setClientBrief(bool v) {
    if (_clientBrief == v) return;
    _clientBrief = v;
    notifyListeners();
    _save();
  }

  void setAutoFollow(bool v) {
    if (_autoFollow == v) return;
    _autoFollow = v;
    notifyListeners();
    _save();
  }

  void setWorkStepsDetail(WorkStepsDetail v) {
    if (_workStepsDetail == v) return;
    _workStepsDetail = v;
    notifyListeners();
    _save();
  }

  void setCollapseTiming(CollapseTiming v) {
    if (_collapseTiming == v) return;
    _collapseTiming = v;
    notifyListeners();
    _save();
  }

  void setFoldedReplies(FoldedReplies v) {
    if (_foldedReplies == v) return;
    _foldedReplies = v;
    notifyListeners();
    _save();
  }

  void setIrohEnabled(bool v) {
    if (_irohEnabled == v) return;
    _irohEnabled = v;
    notifyListeners();
    _save();
  }

  /// 中继模式；`custom` 时地址必须能通过 [validIrohRelayUrl] 才生效（调用方先校验）。
  void setIrohRelay(String mode, String url) {
    if (_irohRelayMode == mode && _irohRelayUrl == url) return;
    _irohRelayMode = mode;
    _irohRelayUrl = url;
    notifyListeners();
    _save();
  }

  void setCodeWorkView(bool v) {
    if (_codeWorkView == v) return;
    _codeWorkView = v;
    notifyListeners();
    _save();
  }

  void setInputJumpToBottom(bool v) {
    if (_inputJumpToBottom == v) return;
    _inputJumpToBottom = v;
    notifyListeners();
    _save();
  }

  /// 图片磁盘缓存开闸/关闸；关掉后已缓存的字节仍留在盘上（设置页有「清理」）。
  void setAssetDiskCache(bool v) {
    if (_assetDiskCache == v) return;
    _assetDiskCache = v;
    notifyListeners();
    _save();
  }

  /// 存用户在设置里填的代理原文（带协议前缀）；传空串即清掉地址。
  ///
  /// 只改地址，不动开关：填了不启用就是备着，用户 2026-12-02 明确要求
  /// 「设置不等于启用」。
  void setUpdateProxy(String v) {
    final next = v.trim();
    if (_updateProxy == next) return;
    _updateProxy = next;
    notifyListeners();
    _save();
  }

  /// 开关代理。关掉后立刻恢复直连（地址保留）。
  void setUpdateProxyEnabled(bool v) {
    if (_updateProxyEnabled == v) return;
    _updateProxyEnabled = v;
    notifyListeners();
    _save();
  }

  /// 设大文件下载阈值（MB）；夹在 1..2048（0 会让所有文件都走大文件通道）。
  void setLargeFileThresholdMb(int v) {
    final n = clampLargeFileThresholdMb(v);
    if (_largeFileThresholdMb == n) return;
    _largeFileThresholdMb = n;
    notifyListeners();
    _save();
  }

  /// 恢复出厂偏好（清除本地数据时用）。
  ///
  /// [load] 在键缺失时只会保留当前内存值，所以「清数据」必须显式复位，
  /// 否则清完后主题/字号还停在旧值。
  Future<void> reset() async {
    _themeMode = AppThemeMode.system;
    _fontScale = 1.0;
    _fontFollowsSystem = false;
    _busySendMode = BusySendMode.queue;
    _diagLog = true;
    _clientBrief = true;
    _autoFollow = true;
    _workStepsDetail = WorkStepsDetail.detailed;
    _collapseTiming = CollapseTiming.completion;
    _foldedReplies = FoldedReplies.all;
    _codeWorkView = false;
    _inputJumpToBottom = true;
    _largeFileThresholdMb = 50;
    notifyListeners();
    await _save();
  }
}

/// 大文件下载阈值（MB）归一：越界夹到 1..2048。
int clampLargeFileThresholdMb(int v) => v < 1 ? 1 : (v > 2048 ? 2048 : v);

/// 全局单例（与 DshCredentials 的静态风格一致）：必须位于 MaterialApp 之上，
/// 因为主题三档与字号缩放要重建 MaterialApp / MediaQuery。
final AppSettings appSettings = AppSettings();
