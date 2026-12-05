/// 设备工具（device-tools）帧族的**协议模型层**。
///
/// 协议事实来源（bridge 仓，2026-12-03）：
/// - `src/host/device-tools.ts` —— 服务端 broker：帧形状、租约、降级语义；
/// - `src/host/device-tool-validation.ts` —— 模块清单、工具名白名单、写入类工具表；
/// - `docs/project/API.md` 1176-1179 行（请求侧）与 1293-1297 行（应答侧）。
///
/// 能力位：`device-tools-v1`（见 `capabilities.dart` 的 [DsCapabilities.deviceTools]）。
///
/// 本文件**零 UI、零 Flutter 依赖**（纯 Dart），只做「线上字节 ↔ Dart 对象」的
/// 双向映射；控制器在 `device_tools_controller.dart`。
///
/// 几个跨端契约，别在客户端改：
/// - `device-tool-result` 的 `result` 必须过服务端 `validateResult()`（键集+值域
///   白名单），客户端**不要**私自加字段，否则整帧被判 `invalid_result`；
/// - 写入类工具在「已派发但结果没回来」时降级为 `outcome_unknown`
///   （device-tools.ts:157-160），此时**不得**自动重试（可能已写入）。
library;

export 'device_tool_outcome.dart';

/// 设备工具的 7 个模块 id。
///
/// 权威来源：bridge `src/host/device-tool-validation.ts:17` 的 `MODULES`。
/// 顺序即服务端枚举顺序（`describe()` 按 Map 迭代顺序回模块表）。
enum DeviceToolModule {
  calendar('calendar'),
  reminders('reminders'),
  location('location'),
  photos('photos'),
  music('music'),
  health('health'),
  alarms('alarms');

  const DeviceToolModule(this.wire);

  /// 协议线值（模块 id）。
  final String wire;

  /// 线值 → 枚举；不认识回 null（宽容解析，别把新模块判成致命错误）。
  static DeviceToolModule? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final m in DeviceToolModule.values) {
      if (m.wire == raw) return m;
    }
    return null;
  }

  /// 全部模块 id（注册时按序填 `modules[]`）。
  static List<String> get ids =>
      [for (final m in DeviceToolModule.values) m.wire];
}

/// 一个模块的登记行：`{id, enabled, available, tools?}`。
///
/// 服务端语义（device-tools.ts:219-235）：
/// - `tools` **不写** = 该模块用旧版工具集（`LEGACY_TOOLS`）；
/// - `tools` 写了 = 与服务端工具目录取交集，手机不能自造能力。
class DeviceToolModuleState {
  const DeviceToolModuleState({
    required this.id,
    required this.enabled,
    required this.available,
    this.tools,
  });

  factory DeviceToolModuleState.fromJson(Map<String, dynamic> json) =>
      DeviceToolModuleState(
        id: json['id'] is String ? json['id'] as String : '',
        enabled: json['enabled'] == true,
        available: json['available'] == true,
        tools: _stringListOf(json['tools']),
      );

  /// 模块 id（7 个之一）。
  final String id;

  /// 用户是否开启了本模块。
  final bool enabled;

  /// 本机是否具备本模块能力（iOS 无某能力时为 false）。
  final bool available;

  /// 本模块暴露的工具名；null = 不声明（用旧版工具集）。
  final List<String>? tools;

  /// 显式序列化：`tools` 为 null 时**省略该键**（而不是写 null）——
  /// 服务端判 `entry.tools !== undefined`，写 null 会被当非法输入。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'enabled': enabled,
    'available': available,
    if (tools != null) 'tools': tools,
  };
}

/// 手机端的登记请求体（`device-tools-register` 帧）。
///
/// 帧形状见 API.md 1176 行；服务端校验：
/// - `capabilityRevision` ≥ 1 且**单调递增**（同连接重复登记会被判 `stale_revision`）；
/// - `modules[]` ≤ 7 项、id 不得重复、id 必须是 7 模块之一；
/// - `permissionChanges` 只同步**本次明确携带**的补丁（普通登记不从 enabled 推导授权）。
class DeviceToolRegistration {
  const DeviceToolRegistration({
    required this.capabilityRevision,
    this.platform,
    required this.modules,
    this.permissionChanges,
  });

  factory DeviceToolRegistration.fromJson(Map<String, dynamic> json) =>
      DeviceToolRegistration(
        capabilityRevision: _intOf(json['capabilityRevision']) ?? 1,
        platform: _platformOf(json['platform']),
        modules: _moduleListOf(json['modules']),
        permissionChanges: _boolMapOf(json['permissionChanges']),
      );

  /// 能力版本号（单调递增；服务端用它判 `stale_revision`）。
  final int capabilityRevision;

  /// 手机平台；null = 不声明（服务端会自己按渠道认）。
  final String? platform;

  /// 7 个模块的登记行。
  final List<DeviceToolModuleState> modules;

  /// 权限补丁（模块 id → 布尔）；null = 本次不带补丁。
  final Map<String, bool>? permissionChanges;

  /// 平台取值白名单（服务端只认这两个，device-tools.ts:218）。
  static String? _platformOf(Object? raw) {
    if (raw == 'android' || raw == 'ios') return raw as String;
    return null;
  }

  /// 显式序列化。`version` 是帧级字段（服务端 `msg.version !== 1` 直接拒），
  /// 与 [DeviceToolStatus] 等模型一样带在 toJson 里，方便整体 round-trip。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': 1,
    'capabilityRevision': capabilityRevision,
    if (platform != null) 'platform': platform,
    'modules': [for (final m in modules) m.toJson()],
    if (permissionChanges != null) 'permissionChanges': permissionChanges,
  };
}

/// 登记/查询状态应答（`device-tools-registered` 与 `device-tools-status` 同形）。
///
/// 服务端语义（device-tools.ts:201-210、260-268）：
/// - `status` = `registered` | `not-registered`；
/// - 只有**登记 owner 连接**才看得到 `connectionLeaseId` / `capabilityRevision` / `modules`；
/// - `permissions` 是「模块 id → 布尔」的完整映射（可能为 undefined）。
class DeviceToolStatus {
  const DeviceToolStatus({
    required this.status,
    this.connectionLeaseId,
    this.capabilityRevision,
    this.permissions = const <String, bool>{},
    this.modules = const <DeviceToolModuleState>[],
  });

  /// 宽容解析：坏帧不抛异常，缺字段回「未登记」。
  factory DeviceToolStatus.fromJson(Map<String, dynamic> json) =>
      DeviceToolStatus(
        // 桥的 `device-tools-registered` 应答**不带** `status` 字段
        // （src/host/device-tools.ts:259-267 只给 connectionLeaseId /
        // permissionSync / permissions / statusQuery / modules）。
        // 2026-12-03 真机：只认 `status=='registered'` 会把整条连接判成未登记，
        // `_onInvocation` 直接 return，每次工具调用都静默拖到桥超时。
        // 正确信号是「拿到了非空租约」。
        status: json['status'] is String
            ? (json['status'] == 'registered' ? 'registered' : 'not-registered')
            : (json['connectionLeaseId'] is String &&
                      (json['connectionLeaseId'] as String).isNotEmpty
                  ? 'registered'
                  : 'not-registered'),
        connectionLeaseId: json['connectionLeaseId'] is String
            ? json['connectionLeaseId'] as String
            : null,
        capabilityRevision: _intOf(json['capabilityRevision']),
        permissions: _boolMapOf(json['permissions']) ?? const <String, bool>{},
        modules: _moduleListOf(json['modules']),
      );

  /// `registered` / `not-registered`。
  final String status;

  /// 当前连接的租约 id（回结果帧必须带；否则服务端判 `stale_lease` 丢弃）。
  final String? connectionLeaseId;

  /// 服务端认定的能力版本号。
  final int? capabilityRevision;

  /// 模块授权映射（模块 id → 是否已授权）。
  final Map<String, bool> permissions;

  /// 模块清单（未登记时为空）。
  final List<DeviceToolModuleState> modules;

  /// 是否已登记成功。
  bool get isRegistered => status == 'registered';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': 1,
    'status': status,
    if (connectionLeaseId != null) 'connectionLeaseId': connectionLeaseId,
    if (capabilityRevision != null) 'capabilityRevision': capabilityRevision,
    'permissions': permissions,
    'modules': [for (final m in modules) m.toJson()],
  };
}

/// 调用上下文（谁、哪个模型发起这次调用）。
///
/// 服务端在 `device-tool-invoke` 帧里原样下发（device-tools.ts:375），
/// 缺省是 `{providerId:null, modelId:null, sessionPersistence:true}`。
class DeviceToolConsentContext {
  const DeviceToolConsentContext({
    this.providerId,
    this.modelId,
    this.sessionPersistence = true,
  });

  factory DeviceToolConsentContext.fromJson(Map<String, dynamic> json) =>
      DeviceToolConsentContext(
        providerId: json['providerId'] is String
            ? json['providerId'] as String
            : null,
        modelId: json['modelId'] is String ? json['modelId'] as String : null,
        sessionPersistence: json['sessionPersistence'] != false,
      );

  final String? providerId;
  final String? modelId;

  /// 本次调用是否允许跨会话持久化（缺省 true）。
  final bool sessionPersistence;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'providerId': providerId,
    'modelId': modelId,
    'sessionPersistence': sessionPersistence,
  };
}

/// 一次待执行的设备工具调用（`device-tool-invoke` 推送帧）。
///
/// 帧形状见 API.md 1295 行；服务端在派发时已校验工具名与入参，
/// 客户端只需按 `tool` 分发并回结果。
class DeviceToolInvocation {
  const DeviceToolInvocation({
    required this.invocationId,
    required this.connectionLeaseId,
    required this.sessionId,
    required this.toolCallId,
    required this.capabilityRevision,
    required this.tool,
    required this.arguments,
    required this.timeoutMs,
    required this.consentContext,
  });

  factory DeviceToolInvocation.fromJson(Map<String, dynamic> json) =>
      DeviceToolInvocation(
        invocationId: json['invocationId'] is String
            ? json['invocationId'] as String
            : '',
        connectionLeaseId: json['connectionLeaseId'] is String
            ? json['connectionLeaseId'] as String
            : '',
        sessionId: json['sessionId'] is String ? json['sessionId'] as String : '',
        toolCallId: json['toolCallId'] is String
            ? json['toolCallId'] as String
            : '',
        capabilityRevision: _intOf(json['capabilityRevision']) ?? 0,
        tool: json['tool'] is String ? json['tool'] as String : '',
        arguments: _mapOf(json['arguments']),
        timeoutMs: _intOf(json['timeoutMs']) ?? 0,
        consentContext: DeviceToolConsentContext.fromJson(
          _mapOf(json['consentContext']),
        ),
      );

  /// 本次调用的唯一 id（回执必须原样带回）。
  final String invocationId;

  /// 租约 id（回执必须原样带回，否则服务端判 `stale_lease`）。
  final String connectionLeaseId;

  /// 发起调用的会话 id。
  final String sessionId;

  /// 宿主侧的工具调用 id（回执由它关联到会话轮）。
  final String toolCallId;

  /// 服务端派发时认定的能力版本。
  final int capabilityRevision;

  /// 工具名（如 `calendar.create`）。
  final String tool;

  /// 工具入参（已过服务端 `validateArguments`）。
  final Map<String, dynamic> arguments;

  /// 超时毫秒（服务端默认 120000）。
  final int timeoutMs;

  /// 调用上下文。
  final DeviceToolConsentContext consentContext;

  /// 工具所属模块（`maps.*` 归 location，device-tools.ts:36-38）。
  String get module {
    if (tool.startsWith('maps.')) return 'location';
    final dot = tool.indexOf('.');
    return dot <= 0 ? tool : tool.substring(0, dot);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': 1,
    'invocationId': invocationId,
    'connectionLeaseId': connectionLeaseId,
    'sessionId': sessionId,
    'toolCallId': toolCallId,
    'capabilityRevision': capabilityRevision,
    'tool': tool,
    'arguments': arguments,
    'timeoutMs': timeoutMs,
    'consentContext': consentContext.toJson(),
  };
}

/// 一次调用被中止（`device-tool-cancel` 推送帧）。
///
/// 服务端在超时、abort、模块被禁用、连接被顶替时发（device-tools.ts:168、359、363）。
class DeviceToolCancel {
  const DeviceToolCancel({
    required this.invocationId,
    required this.connectionLeaseId,
  });

  factory DeviceToolCancel.fromJson(Map<String, dynamic> json) =>
      DeviceToolCancel(
        invocationId: json['invocationId'] is String
            ? json['invocationId'] as String
            : '',
        connectionLeaseId: json['connectionLeaseId'] is String
            ? json['connectionLeaseId'] as String
            : '',
      );

  final String invocationId;
  final String connectionLeaseId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': 1,
    'invocationId': invocationId,
    'connectionLeaseId': connectionLeaseId,
  };
}

int? _intOf(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw);
  return null;
}

Map<String, dynamic> _mapOf(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

List<String>? _stringListOf(Object? raw) {
  if (raw is! List) return null;
  return <String>[
    for (final e in raw)
      if (e is String) e else e.toString(),
  ];
}

List<DeviceToolModuleState> _moduleListOf(Object? raw) {
  if (raw is! List) return const <DeviceToolModuleState>[];
  return <DeviceToolModuleState>[
    for (final e in raw)
      if (e is Map)
        DeviceToolModuleState.fromJson(Map<String, dynamic>.from(e)),
  ];
}

Map<String, bool>? _boolMapOf(Object? raw) {
  if (raw is! Map) return null;
  final out = <String, bool>{};
  for (final entry in raw.entries) {
    if (entry.value is bool) out[entry.key.toString()] = entry.value as bool;
  }
  return out;
}
