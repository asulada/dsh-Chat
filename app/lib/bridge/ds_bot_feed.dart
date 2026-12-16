/// DS Bot `ds-bot-feed` 推送帧的纯解析与分派判据（能力位 `ds-bot-v1`）。
///
/// 事实来源：dsh-remote-bridge `src/host/ds-bot-filter.ts` 的
/// `filterDsBotFeedEvent`（8 类事件）与 `API.md` 的帧契约。桥只下发通过
/// 可见性过滤的事件；客户端按事件类型分级处理，避免每条消息都全量重拉 state。
library;

/// 桥下发的 8 类 feed 事件（与 filterDsBotFeedEvent 一一对应）。
abstract final class DsBotFeedKind {
  static const String hello = 'hello';
  static const String revision = 'revision';
  static const String live = 'live';
  static const String message = 'message';
  static const String stream = 'stream';
  static const String sendConfirmed = 'send-confirmed';
  static const String notice = 'notice';
  static const String room = 'room';

  /// 团队页需要重拉 state 的事件（bots/rooms/pending 变化）。
  static const Set<String> teamRefresh = <String>{
    hello, revision, live, notice,
  };

  /// 聊天页需要重拉消息的事件。
  static const Set<String> chatRefresh = <String>{
    message, stream, sendConfirmed, room, live, revision,
  };

  static const Set<String> all = <String>{
    hello, revision, live, message, stream, sendConfirmed, notice, room,
  };
}

/// 一帧 `ds-bot-feed`（或 `ds-bot-feed-end`）的宽容投影。
class DsBotFeedFrame {
  const DsBotFeedFrame({
    required this.event,
    required this.data,
    required this.ended,
  });

  final String event;
  final Map<String, dynamic> data;
  final bool ended;

  /// 帧里携带的会话 id（message/stream/send-confirmed/notice 会有），无则空串。
  String get sessionId => _str(data['sessionId']);

  /// 帧里携带的房间 id（room 事件），无则空串。
  String get roomId => _str(data['roomId']);

  bool get isKnown => DsBotFeedKind.all.contains(event);

  /// 团队页是否应因此重拉 state。
  ///
  /// 结束帧永远不触发；明确的聊天级事件（message/stream/send-confirmed/room）
  /// 不影响团队列表；未知事件保守走全量刷新，兼容老桥未带 event 的情况。
  bool shouldRefreshTeam() {
    if (ended) return false;
    if (event.isEmpty || !isKnown) return true;
    return DsBotFeedKind.teamRefresh.contains(event);
  }

  /// 当前聊天页（会话 [sessionId]、房间 [roomId]，房间可空）是否应因此重拉消息。
  ///
  /// 带会话 id 的事件只在会话匹配时重拉；带房间 id 的事件只在房间匹配时重拉；
  /// 两者都不带（如 hello/revision/live）则保守重拉。避免一条别的房间的消息
  /// 把当前聊天页也拖去全量刷新。
  bool shouldRefreshChat({
    required String sessionId,
    String? roomId,
  }) {
    if (ended) return false;
    if (event.isEmpty || !isKnown) return true;
    if (!DsBotFeedKind.chatRefresh.contains(event)) return false;
    final frameSession = this.sessionId;
    if (frameSession.isNotEmpty && frameSession != sessionId) return false;
    final frameRoom = this.roomId;
    if (frameRoom.isNotEmpty && frameRoom != roomId) return false;
    return true;
  }

  static DsBotFeedFrame fromData(Map<String, dynamic> frame) {
    final rawData = frame['data'];
    return DsBotFeedFrame(
      event: _str(frame['event']),
      data: rawData is Map
          ? Map<String, dynamic>.from(rawData)
          : <String, dynamic>{},
      ended: frame['ended'] == true,
    );
  }

  static String _str(Object? value) => value is String ? value : '';
}
