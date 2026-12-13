// 会话已读/未读帧 `session-read-v1`。
//
// 协议由 dsh-remote-bridge 定义（能力位 `session-read-v1`，接内核 0.3.0
// `sessionStatus` 服务）。本文件只做帧的形状与解析，不负责发送/订阅。
//
// 推送帧（服务端主动发，不带 requestId）：
//   {'kind':'session-read','data':{'type':'baseline','items':[...]}}
//   {'kind':'session-read','data':{'type':'changed','state':{...}}}
//   {'kind':'session-read-marked','data':{'sessionId':...,'mark':{...}}}
//   {'kind':'session-read-end','data':{'reason':..., 'code'?, 'message'?}}
//
// `SessionReadState` 由桥原样透传内核，字段名不要重命名。
// 未读语义：`manualUnread == true` 或 `completedTurn > readTurn`。

/// 单条会话阅读记录（内核 `SessionReadState` 原样透传）。
class SessionReadState {
  const SessionReadState({
    required this.sessionId,
    this.completedTurn = 0,
    this.failed = false,
    this.readTurn = 0,
    this.manualUnread = false,
  });

  final String sessionId;

  /// 宿主判定已完成的轮次（最大轮次号）。
  final int completedTurn;

  /// 宿主判定最后一轮失败（暂未消费，留给后续「失败提醒」）。
  final bool failed;

  /// 已读到的轮次；`completedTurn > readTurn` 即未读。
  final int readTurn;

  /// 用户手动标记未读。
  final bool manualUnread;

  bool get isUnread => manualUnread || completedTurn > readTurn;

  static SessionReadState? fromJson(Map<String, dynamic> json) {
    final sessionId = json['sessionId'];
    if (sessionId is! String || sessionId.isEmpty) return null;
    return SessionReadState(
      sessionId: sessionId,
      completedTurn: _intOf(json['completedTurn']),
      failed: json['failed'] == true,
      readTurn: _intOf(json['readTurn']),
      manualUnread: json['manualUnread'] == true,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId,
    'completedTurn': completedTurn,
    'failed': failed,
    'readTurn': readTurn,
    'manualUnread': manualUnread,
  };

  SessionReadState copyWith({int? readTurn, bool? manualUnread}) =>
      SessionReadState(
        sessionId: sessionId,
        completedTurn: completedTurn,
        failed: failed,
        readTurn: readTurn ?? this.readTurn,
        manualUnread: manualUnread ?? this.manualUnread,
      );

  @override
  String toString() =>
      'SessionReadState($sessionId, completed:$completedTurn, '
      'read:$readTurn, failed:$failed, manualUnread:$manualUnread)';
}

/// `session-read` / `session-read-end` / `session-read-marked` 解析后的帧。
sealed class SessionReadFrame {
  const SessionReadFrame();

  /// 订阅后的首帧：整体替换本地状态。
  static SessionReadFrame? fromData(Map<String, dynamic> data) {
    final type = data['type'];
    if (type == 'baseline') {
      final raw = data['items'];
      if (raw is! List) return null;
      final items = <SessionReadState>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final state = SessionReadState.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (state != null) items.add(state);
      }
      return SessionReadBaseline(items);
    }
    if (type == 'changed') {
      final raw = data['state'];
      if (raw is! Map) return null;
      final state = SessionReadState.fromJson(Map<String, dynamic>.from(raw));
      if (state == null) return null;
      return SessionReadChanged(state);
    }
    // `session-read-end` 的 data 没有 `type`，只带 `reason`。
    if (type == null && data['reason'] is String) {
      return endFromData(data);
    }
    return null;
  }

  /// `session-read-end` 的 data。
  static SessionReadEnded? endFromData(Map<String, dynamic> data) {
    final reason = data['reason'];
    if (reason is! String || reason.isEmpty) return null;
    final code = data['code'];
    final message = data['message'];
    return SessionReadEnded(
      reason,
      code: code is String ? code : (code is int ? '$code' : null),
      message: message is String && message.isNotEmpty ? message : null,
    );
  }
}

class SessionReadBaseline extends SessionReadFrame {
  const SessionReadBaseline(this.items);
  final List<SessionReadState> items;
}

class SessionReadChanged extends SessionReadFrame {
  const SessionReadChanged(this.state);
  final SessionReadState state;
}

class SessionReadEnded extends SessionReadFrame {
  const SessionReadEnded(this.reason, {this.code, this.message});
  final String reason;
  final String? code;
  final String? message;

  /// 上游关流（可重订阅）。
  bool get isClosed => reason == 'closed';

  /// 这台内核没有该服务。
  bool get isUnavailable => reason == 'unavailable';
}

int _intOf(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return 0;
}

/// 事件流里最新的轮次号（`turn/start` / `turn/end` 的 `data.turn`）。
///
/// 为什么不在 `user/message` 上找：真机实测（2026-12-13，客户端 1.0.64 +
/// 内核 0.3.0-rc.1）`user/message` 的 `data` 是 `{role, id, source, content}`，
/// **没有 `turn`**；带轮次的是 `turn/start` 与 `turn/end`。早先按
/// `user/message` 取轮次的写法恒为 null，导致 `session-read-mark` 一帧都没发过
/// ——宿主侧一直记着未读，表现是「点开能清、重启 App 又全变未读」。
///
/// 从尾部往前找：历史页是追加式的，最后出现的 `turn/*` 就是最新一轮。
///
/// 回归用例在 `app/test/session_read_test.dart`（issue IL2FHP 的后续修复）。
int? latestTurnOf(List<Map<String, dynamic>> events) {
  for (var i = events.length - 1; i >= 0; i--) {
    final data = events[i]['data'];
    if (data is! Map) continue;
    final turn = data['turn'];
    if (turn is int) return turn;
    if (turn is num) return turn.toInt();
  }
  return null;
}
