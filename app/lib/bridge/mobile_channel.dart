/// 移动网关的**分信道**语义（桥 `src/host/mobile-channel.ts` 的客户端侧镜像）。
///
/// 桥在 upgrade 请求头里读 `X-DSH-Channel`：
/// - 缺省或值不认识 → **legacy**（收全部帧，行为与引入分信道前一致）；
/// - `control` 收全局面（会话目录、审批/提问、模型与插件变更），**不发会话流**；
/// - `conversation` 只收发会话面（发消息、历史、订阅）。
///
/// 事实来源：dsh-remote-bridge `src/host/mobile-channel.ts`（2026-12-03）。
/// 值按**精确匹配**（`CONTROL` 这种写法退化成 legacy 而不是悄悄当成 control），
/// 与桥的 [parseMobileChannel] 同口径。
library;

/// 客户端声明的信道。
enum MobileChannel {
  /// 不声明该头（老客户端行为）：桥按 legacy 处理，收全部帧。
  legacy('legacy'),

  /// 控制面：会话目录、审批/提问、模型与插件变更等全局推送。
  control('control'),

  /// 会话面：消息流、历史、订阅。
  conversation('conversation');

  const MobileChannel(this.wire);

  /// 头里的取值。
  final String wire;

  /// 桥侧解析：头缺失/不认识 → legacy。
  static MobileChannel parse(String? raw) {
    final v = raw?.trim() ?? '';
    for (final c in MobileChannel.values) {
      if (c != MobileChannel.legacy && c.wire == v) return c;
    }
    return MobileChannel.legacy;
  }

  /// 是否要带这个头（legacy 不带，免得老桥看到陌生头报错）。
  bool get sendsHeader => this != MobileChannel.legacy;

  /// 请求头（legacy 时为空）。
  Map<String, String> get headers =>
      sendsHeader ? {'X-DSH-Channel': wire} : const <String, String>{};
}
