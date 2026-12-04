/// 设备工具（device-tools）帧族的**客户端控制器**。
///
/// 协议事实来源：bridge `src/host/device-tools.ts`、`docs/project/API.md`
/// 1176-1179 行（请求侧）与 1293-1297 行（应答侧）；模型在
/// `device_tools.dart`。
///
/// 职责边界（纯协议层，无 UI）：
/// - [DeviceToolsController.register]：发 `device-tools-register` 帧登记 7 个模块，
///   回执 `device-tools-registered` 带 `connectionLeaseId`；
/// - [DeviceToolsController.status]：发 `device-tools-status` 问本连接是否已登记；
/// - [DeviceToolsController.sendResult] / [sendCancelled]：回结果帧；
/// - [DeviceToolsController.invocations] / [cancels]：把服务端推来的
///   `device-tool-invoke` / `device-tool-cancel` 暴露成流给上层执行器。
///
/// **requestId 由 [GatewayClient.request] 注入**（gateway.dart:991-997），
/// 本文件自己**不写** requestId —— 服务端 device-tools.ts:238 强制要求
/// `msg.requestId` 是非空字符串且 ≤128 字符，重复注入会覆盖成第二个值。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'capabilities.dart';
import 'device_tools.dart';
import 'gateway.dart';

/// 设备工具控制器。
///
/// 生命周期：一个连接一个实例。重连后要**重新登记**（服务端按连接记 owner，
/// 旧连接的租约对新连接无效，见 device-tools.ts:237、253）。
class DeviceToolsController extends ChangeNotifier {
  DeviceToolsController({required this.gateway});

  final GatewayClient gateway;

  final StreamController<DeviceToolInvocation> _invocationCtrl =
      StreamController<DeviceToolInvocation>.broadcast();
  final StreamController<DeviceToolCancel> _cancelCtrl =
      StreamController<DeviceToolCancel>.broadcast();

  /// 待执行的调用（服务端 `device-tool-invoke` 推送）。
  Stream<DeviceToolInvocation> get invocations => _invocationCtrl.stream;

  /// 被中止的调用（服务端 `device-tool-cancel` 推送）。
  Stream<DeviceToolCancel> get cancels => _cancelCtrl.stream;

  /// 最近一次登记/查询得到的租约 id；回结果帧必须带它。
  String? _connectionLeaseId;

  /// 当前租约 id（未登记时为 null）。
  String? get connectionLeaseId => _connectionLeaseId;

  /// 最近一次状态（登记回执或查询应答）。
  DeviceToolStatus? _status;

  /// 最近一次状态；未登记/未查询时为 null。
  DeviceToolStatus? get status => _status;

  /// 模块授权映射（最近一次状态里的 `permissions`）。
  Map<String, bool> get permissions =>
      _status?.permissions ?? const <String, bool>{};

  /// 模块清单（最近一次状态里的 `modules`）。
  List<DeviceToolModuleState> get modules =>
      _status?.modules ?? const <DeviceToolModuleState>[];

  /// 是否已登记（服务端认定这条连接是 owner）。
  bool get isRegistered => _status?.isRegistered ?? false;

  /// 能力位 `device-tools-v1` 在不在？不在就别登记（老桥会直接拒帧）。
  bool get isSupported => gateway.hasCapability(DsCapabilities.deviceTools);

  /// 登记本机的模块清单。
  ///
  /// 帧体是**平铺**的（服务端读 `msg.capabilityRevision` / `msg.modules`，
  /// 不读嵌套层，见 device-tools.ts:214-218）。
  ///
  /// [capabilityRevision] 必须单调递增：同一条连接重复登记时，服务端按
  /// `revision <= old.revision` 判 `stale_revision`（device-tools.ts:239）。
  /// [permissionChanges] 是**补丁**（模块 id → 布尔）；只有手机端用户明确
  /// 改了开关才带，普通登记不推导授权（device-tools.ts:240-252）。
  Future<DeviceToolStatus> register({
    required int capabilityRevision,
    required List<DeviceToolModuleState> modules,
    String? platform,
    Map<String, bool>? permissionChanges,
  }) async {
    final payload = <String, dynamic>{
      'version': 1,
      'capabilityRevision': capabilityRevision,
      'platform': ?platform,
      'modules': [for (final m in modules) m.toJson()],
      'permissionChanges': ?permissionChanges,
    };
    final data = await gateway.request('device-tools-register', payload);
    return _applyStatus(data);
  }

  /// 问服务端「本连接是否已登记」。
  ///
  /// 只有**登记 owner 连接**才看得到模块与权限（device-tools.ts:199-210）。
  Future<DeviceToolStatus> refreshStatus() async {
    final data = await gateway.request('device-tools-status', {'version': 1});
    return _applyStatus(data);
  }

  /// 回一次调用的结果（`device-tool-result` 帧）。
  ///
  /// [result] 必须过服务端 `validateResult()` 的键集/值域白名单
  /// （device-tool-validation.ts:219-292），否则整帧被判 `invalid_result`。
  /// 失败时给 [error]，其 `code` 须匹配 `^[a-z_]{1,64}$`（device-tools.ts:31）。
  ///
  /// 帧**不带 requestId**（这是一次性回执，不是请求应答），所以走
  /// [GatewayClient.sendRawFrame]。
  Future<bool> sendResult({
    required String invocationId,
    required DeviceToolOutcome outcome,
  }) async {
    final lease = _connectionLeaseId;
    if (lease == null || lease.isEmpty) return false;
    final frame = <String, dynamic>{
      'type': 'device-tool-result',
      'version': 1,
      'invocationId': invocationId,
      'connectionLeaseId': lease,
      ...outcome.toJson(),
    };
    return gateway.sendRawFrame(frame);
  }

  /// 回「本次调用已被手机取消」（`device-tool-cancelled` 帧）。
  ///
  /// 服务端把它结算成 `cancelled`（device-tools.ts:287-289）。
  Future<bool> sendCancelled({
    required String invocationId,
    String? connectionLeaseId,
  }) async {
    final lease = connectionLeaseId ?? _connectionLeaseId;
    if (lease == null || lease.isEmpty) return false;
    return gateway.sendRawFrame(<String, dynamic>{
      'type': 'device-tool-cancelled',
      'version': 1,
      'invocationId': invocationId,
      'connectionLeaseId': lease,
    });
  }

  /// 喂一条 `device-tool-invoke` 推送帧（由网关帧分发调用）。
  ///
  /// [data] 是帧的 `data` 部分（含 invocationId / tool / arguments 等）。
  void ingestInvoke(Map<String, dynamic> data) {
    if (_invocationCtrl.isClosed) return;
    _invocationCtrl.add(DeviceToolInvocation.fromJson(data));
  }

  /// 喂一条 `device-tool-cancel` 推送帧（由网关帧分发调用）。
  void ingestCancel(Map<String, dynamic> data) {
    if (_cancelCtrl.isClosed) return;
    _cancelCtrl.add(DeviceToolCancel.fromJson(data));
  }

  /// 喂一条 `device-tools-permissions` 推送帧（权限变更同步）。
  ///
  /// 服务端在模块授权变化时下发（device-tools.ts:305）：撤销模块时**先**取消
  /// 该模块在飞调用，再推权限。所以这里只更新状态，不动调用流。
  void ingestPermissions(Map<String, dynamic> data) {
    final permissions = _boolMapOf(data['permissions']);
    if (permissions == null) return;
    final lease = data['connectionLeaseId'] is String
        ? data['connectionLeaseId'] as String
        : _connectionLeaseId;
    _status = DeviceToolStatus(
      status: 'registered',
      connectionLeaseId: lease,
      capabilityRevision: _status?.capabilityRevision,
      permissions: permissions,
      modules: _status?.modules ?? const <DeviceToolModuleState>[],
    );
    notifyListeners();
  }

  /// 应用一次状态应答（登记回执 / 查询应答同形）。
  DeviceToolStatus _applyStatus(Map<String, dynamic> data) {
    final parsed = DeviceToolStatus.fromJson(data);
    _status = parsed;
    final lease = parsed.connectionLeaseId;
    if (lease != null && lease.isNotEmpty) _connectionLeaseId = lease;
    notifyListeners();
    return parsed;
  }

  @override
  void dispose() {
    unawaited(_invocationCtrl.close());
    unawaited(_cancelCtrl.close());
    super.dispose();
  }
}

Map<String, bool>? _boolMapOf(Object? raw) {
  if (raw is! Map) return null;
  final out = <String, bool>{};
  for (final entry in raw.entries) {
    if (entry.value is bool) out[entry.key.toString()] = entry.value as bool;
  }
  return out;
}
