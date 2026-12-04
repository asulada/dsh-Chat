/// 插件管理桥接层（内核调用 `kernel-call-v1` 的三个插件端点）。
///
/// 端点白名单见 dsh-remote-bridge `src/host/bridge/kernel-allowlist.ts`：
/// `pluginManager/listBundles` / `readBundleDetail` / `setBundleEnabled`。
/// 内核端参数是严格的 wire key（不是 App 内的字段名）：
/// - `readBundleDetail`：`{name, language}`，两个都是必填；
/// - `setBundleEnabled`：`{name, enabled}`；
/// - `listBundles`：无参数。
///
/// 这里只做「调用 + 容错解析 + 中文错误」，不缓存、不持有 UI 状态；
/// 面板每次需要最新数据时重新拉取。
library;

import 'gateway.dart';
import 'plugin_frames.dart';
import 'plugin_models.dart' show ChangeResult, PluginApplication;

part 'plugin_bundle.dart';

/// 插件管理门面：能力探测 + 三个内核端点 + 中文错误。
class PluginCenter {
  PluginCenter(
    GatewayClient gateway, {
    PluginKernelCall? kernelCall,
    this.kernelAvailableOverride,
  }) : _gateway = gateway,
       _kernelCall =
           kernelCall ??
           ((String endpoint, Map<String, dynamic>? args) =>
               gateway.kernelCall(endpoint, args: args));

  static const listBundlesEndpoint = 'pluginManager/listBundles';
  static const readBundleDetailEndpoint = 'pluginManager/readBundleDetail';
  static const setBundleEnabledEndpoint = 'pluginManager/setBundleEnabled';

  final GatewayClient _gateway;
  final PluginKernelCall _kernelCall;

  /// 测试/上层强制指定能力状态；null 表示按连接能力位与端点目录实时判断。
  final bool? kernelAvailableOverride;

  /// 是否具备插件管理能力：`kernel-call-v1` 能力位 + 端点目录里有 listBundles。
  ///
  /// 面板先用它决定「加载」还是「当前连接不支持插件管理」占位；
  /// 端点目录在连接/重连后才会有值，所以这里每次实时读。
  bool get available {
    final forced = kernelAvailableOverride;
    if (forced != null) return forced;
    // 专用帧优先：`plugin-management-v1` 是桥为插件管理专设的能力位与帧族
    // （bridge `src/host/ws-plugin.ts`），比 `kernel-call-v1` + 端点目录更稳：
    // 端点目录要等连接/重连后才填充，冷启动第一屏常常还没有。
    if (_gateway.pluginManagementAvailable) return true;
    return _gateway.kernelCallsEnabled &&
        _gateway.kernelEndpoint(listBundlesEndpoint) != null;
  }

  /// 走专用帧（有 `plugin-management-v1`）；否则退回内核端点。
  bool get _viaFrames => _gateway.pluginManagementAvailable;

  Future<List<PluginBundle>> listPlugins() async {
    _ensureAvailable();
    if (_viaFrames) return _listPluginsViaFrames();
    final result = await _invoke(listBundlesEndpoint, null);
    if (!result.ok) throw _failure(result, '读取插件列表');
    final raw = _pluginArray(result.value);
    if (raw == null) {
      throw RequestException('BAD_REPLY', '插件列表应答格式不正确：缺少 bundles/items 数组');
    }
    final bundles = <PluginBundle>[];
    for (final item in raw) {
      final map = _mapValue(item);
      if (map == null) continue;
      final bundle = PluginBundle.fromJson(map);
      if (bundle.id.isNotEmpty) bundles.add(bundle);
    }
    if (raw.isNotEmpty && bundles.isEmpty) {
      throw RequestException('BAD_REPLY', '插件列表应答里没有可识别的插件');
    }
    return bundles;
  }

  /// 专用帧路径：`plugin-catalog` 的 bundles 就是内核 `BundleInfo[]` 原样透传
  /// （bridge `src/host/ws-plugin.ts`），所以直接喂给同一套 [PluginBundle.fromJson]，
  /// 不另造一份字段映射——两套解析器迟早对不齐。
  Future<List<PluginBundle>> _listPluginsViaFrames() async {
    final catalog = await _gateway.pluginCatalog();
    final bundles = <PluginBundle>[];
    for (final summary in catalog.bundles) {
      final bundle = PluginBundle.fromJson(summary.raw);
      if (bundle.id.isNotEmpty) bundles.add(bundle);
    }
    if (catalog.bundles.isNotEmpty && bundles.isEmpty) {
      throw RequestException('BAD_REPLY', '插件列表应答里没有可识别的插件');
    }
    return bundles;
  }

  /// 读取插件说明文档。`language` 是内核必填参数（BCP47），面板固定中文。
  Future<PluginDetail> pluginDetail(
    String id, {
    String language = 'zh-CN',
  }) async {
    _ensureAvailable();
    final name = id.trim();
    if (name.isEmpty) {
      throw RequestException('BAD_REQUEST', '插件标识为空，无法读取详情');
    }
    if (_viaFrames) {
      final detail = await _gateway.pluginDetail(name, language: language);
      return PluginDetail.fromJson(detail.raw);
    }
    final result = await _invoke(readBundleDetailEndpoint, <String, dynamic>{
      'name': name,
      'language': language,
    });
    if (!result.ok) throw _failure(result, '读取插件详情');
    if (result.value == null) {
      throw RequestException('BAD_REPLY', '插件详情应答为空');
    }
    return PluginDetail.fromJson(result.value);
  }

  /// 切换插件启用状态，返回操作后应展示的启用状态。
  ///
  /// 返回 `true` 表示插件现在处于启用（或已写入、重启后生效）状态。
  /// 主机明确拒绝、应用失败或取消时抛 [RequestException]（message 为中文）。
  Future<bool> setPluginEnabled(String id, bool enabled) async {
    _ensureAvailable();
    final name = id.trim();
    if (name.isEmpty) {
      throw RequestException('BAD_REQUEST', '插件标识为空，无法切换开关');
    }
    if (_viaFrames) {
      return _applyChange(
        name,
        enabled,
        await _gateway.pluginBundleSetEnabled(name, enabled),
      );
    }
    final result = await _invoke(setBundleEnabledEndpoint, <String, dynamic>{
      'name': name,
      'enabled': enabled,
    });
    if (!result.ok) throw _failure(result, enabled ? '启用插件' : '停用插件');

    if (result.value is bool) return result.value! as bool;
    final change = result.object;
    if (change == null) return enabled;

    final application = _stringValue(change['application']);
    final error = _mapValue(change['error']);
    if (application == 'failed' || error != null) {
      final detail = error == null
          ? ''
          : (_stringValue(error['diagnostic']).isNotEmpty
                ? _stringValue(error['diagnostic'])
                : _stringValue(error['code']));
      final reason = detail.isEmpty ? '' : '：$detail';
      throw RequestException('PLUGIN_APPLY_FAILED', '插件「$name」开关未生效$reason');
    }
    if (application == 'cancelled') {
      throw RequestException('PLUGIN_CANCELLED', '插件「$name」的开关操作被取消');
    }
    return _boolValue(change['enabled']) ?? enabled;
  }

  void _ensureAvailable() {
    if (!available) {
      throw RequestException('NOT_SUPPORTED', '当前连接不支持插件管理');
    }
  }

  /// 把帧应答的 [ChangeResult] 翻译成与内核端点路径一致的返回值 / 异常。
  ///
  /// 两条路必须给面板同样的语义：`restart-required` 算成功（真机实测：宿主
  /// 下次启动才换包，但开关状态已经写下去了），`failed` / `cancelled` 抛错。
  bool _applyChange(String name, bool enabled, ChangeResult change) {
    if (change.application == PluginApplication.failed ||
        change.error != null) {
      final detail = change.error?.displayText ?? '';
      final reason = detail.isEmpty ? '' : '：$detail';
      throw RequestException('PLUGIN_APPLY_FAILED', '插件「$name」开关未生效$reason');
    }
    if (change.application == PluginApplication.cancelled) {
      throw RequestException('PLUGIN_CANCELLED', '插件「$name」的开关操作被取消');
    }
    return change.enabled ?? enabled;
  }

  Future<KernelCallResult> _invoke(
    String endpoint,
    Map<String, dynamic>? args,
  ) async {
    try {
      return await _kernelCall(endpoint, args);
    } on RequestException {
      rethrow;
    } catch (_) {
      throw RequestException('PLUGIN_CALL_FAILED', '插件管理请求失败，请检查连接后重试');
    }
  }

  RequestException _failure(KernelCallResult result, String action) {
    final code = result.code ?? 'KERNEL_FAILED';
    final detail = result.message?.trim() ?? '';
    final reason = switch (code) {
      'gateway/endpoint-unknown' ||
      'kernel/endpoint-unknown' ||
      'ENDPOINT_NOT_FOUND' => '当前主机的内核没有提供「$action」能力',
      'gateway/capability-missing' ||
      'CAPABILITY_MISSING' => '当前连接没有内核调用能力，无法$action',
      'gateway/arguments-invalid' ||
      'ARGS_INVALID' => '插件管理参数与主机版本不匹配，无法$action',
      'gateway/access-denied' ||
      'gateway/scope-denied' ||
      'PERMISSION_DENIED' => '当前主机没有授权$action',
      'gateway/timeout' || 'kernel/timeout' || 'TIMEOUT' => '$action超时，请重试',
      'NOT_CONNECTED' || 'gateway/not-connected' => '连接已断开，无法$action',
      _ => '',
    };
    if (reason.isNotEmpty) {
      return RequestException(
        code,
        detail.isEmpty ? reason : '$reason（$detail）',
      );
    }
    if (detail.isNotEmpty) {
      return RequestException(code, '插件管理失败：$detail');
    }
    return RequestException(code, '插件管理失败（$code）');
  }

  /// 内核列表应答可以是裸数组，也可以是 `{bundles|items|plugins|data: [...]}`。
  List<Object?>? _pluginArray(Object? value, [int depth = 0]) {
    if (value is List) return value;
    if (value is Map && depth < 2) {
      for (final key in const <String>['bundles', 'items', 'plugins', 'data']) {
        final inner = value[key];
        if (inner is List) return inner;
        if (inner is Map) {
          final nested = _pluginArray(inner, depth + 1);
          if (nested != null) return nested;
        }
      }
    }
    return null;
  }
}
