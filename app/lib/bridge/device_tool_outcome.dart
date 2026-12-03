/// 设备工具执行的**结果与重试策略**层。
///
/// 协议事实来源：bridge `src/host/device-tools.ts`（`device-tool-result` 帧体、
/// `outcome_unknown` 降级语义）、`src/host/device-tool-validation.ts`（写入类工具表）。
///
/// 模型（帧族其余部分）在 `device_tools.dart`，控制器在
/// `device_tools_controller.dart`。
library;

/// 设备侧的错误（`error.code` 须匹配 `^[a-z_]{1,64}$`，device-tools.ts:31）。
class DeviceToolError {
  const DeviceToolError({required this.code, required this.message});

  factory DeviceToolError.fromJson(Map<String, dynamic> json) =>
      DeviceToolError(
        code: json['code'] is String ? json['code'] as String : 'device_error',
        message: json['message'] is String ? json['message'] as String : '',
      );

  /// 错误码（如 `cancelled` / `permission_denied`）。
  final String code;

  /// 人话说明（可空字符串）。
  final String message;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'code': code,
    'message': message,
  };
}

/// 一次设备工具执行的结果（回 `device-tool-result` 帧用）。
///
/// 成功时给 [result]（**必须**过服务端 `validateResult` 的键集/值域白名单，
/// device-tool-validation.ts:219-292），失败时给 [error]。
class DeviceToolOutcome {
  const DeviceToolOutcome.success(this.result, {this.tool})
    : status = 'success',
      error = null;

  const DeviceToolOutcome.failure(this.error, {this.tool})
    : status = 'error',
      result = null;

  /// 从线上载荷反解（宽容：缺 `status` 当失败）。
  factory DeviceToolOutcome.fromJson(Map<String, dynamic> json) {
    if (json['status'] == 'success') {
      return DeviceToolOutcome.success(_mapOf(json['result']));
    }
    final err = _mapOfOrNull(json['error']);
    return DeviceToolOutcome.failure(
      err == null
          ? const DeviceToolError(code: 'device_error', message: '')
          : DeviceToolError.fromJson(err),
    );
  }

  /// `success` / `error`。
  final String status;

  /// 成功结果体；失败为 null。
  final Map<String, dynamic>? result;

  /// 失败原因；成功为 null。
  final DeviceToolError? error;

  /// 本次结果对应的工具名（**协议外**字段：只用于本地重试策略，
  /// 不进 [toJson]，避免污染线上帧的键集——服务端按键集白名单验收）。
  final String? tool;

  /// 错误码（成功时为 null）。
  String? get errorCode => error?.code;

  /// 是否是「已派发但确认不了」的降级态。
  ///
  /// 写入类工具在手机于结果回来前断开时，服务端把错误降级成 `outcome_unknown`
  /// （device-tools.ts:157-160）：**可能已经写入**，绝不能盲目重试。
  bool get isOutcomeUnknown => errorCode == 'outcome_unknown';

  /// 是否成功。
  bool get isSuccess => status == 'success';

  /// 显式序列化（`device-tool-result` 帧体）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'status': status,
    if (result != null) 'result': result,
    if (error != null) 'error': error!.toJson(),
  };
}

/// 写入类工具清单（**唯一**权威来源：bridge
/// `src/host/device-tool-validation.ts:39-44` 的 `WRITES`，共 13 个）。
///
/// 为什么要客户端也有一份：断线降级语义决定「能不能重试」。
/// 写入类工具一旦报 `outcome_unknown`，重试可能造成重复写入；
/// 只读工具则可以安全重试。
const Set<String> kDeviceToolWriteTools = <String>{
  'alarms.open-create',
  'alarms.create',
  'alarms.cancel',
  'calendar.create',
  'reminders.create',
  'music.play',
  'music.pause',
  'music.seek',
  'music.play-library',
  'maps.open',
  'maps.markers.create',
  'maps.markers.update',
  'maps.markers.delete',
};

/// 设备工具结果的**重试策略**。
///
/// 口径与 bridge 一致：写入类工具 + `outcome_unknown` 一律不自动重试
/// （device-tools.ts:157-160 的降级理由：调用已派发、无法确认落库）。
class DeviceToolOutcomePolicy {
  const DeviceToolOutcomePolicy._();

  /// 这个工具是不是写入类（会改变手机侧状态）。
  static bool isWriteTool(String tool) => kDeviceToolWriteTools.contains(tool);

  /// 这个结果能不能自动重试。
  ///
  /// - `outcome_unknown` → **不能**（可能已写入，重试会重复）；
  /// - 写入类工具的任何失败 → **不能**（同样的重复写风险）；
  /// - 其余失败 → 可以（只读工具，重试无副作用）。
  ///
  /// [DeviceToolOutcome.tool] 缺省时按「不知道是哪种工具」处理：宁可保守不重试。
  static bool shouldAutoRetry(DeviceToolOutcome outcome) {
    if (outcome.isOutcomeUnknown) return false;
    if (outcome.isSuccess) return false;
    final tool = outcome.tool;
    if (tool == null) return false;
    return !isWriteTool(tool);
  }
}

Map<String, dynamic> _mapOf(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};

/// 可空版（区分「缺字段」与「空对象」）。
Map<String, dynamic>? _mapOfOrNull(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : null;
