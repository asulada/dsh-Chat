/// DS Bot 协议模型与调用封装（桥能力位 `ds-bot-v1` / `ds-bot-write-v1`）。
///
/// 帧形状见 bridge `src/host/ws-ds-bot.ts` 与 `docs/project/API.md`：
/// - 读：`ds-bot-call {endpoint,payload}` → `ds-bot-result {ok,endpoint,value}`
/// - 写：`ds-bot-write {callId,endpoint,payload}` → `ds-bot-write-result`
/// - 推送：`ds-bot-feed {event,data}` / `ds-bot-feed-end`
library;

import 'gateway.dart';

String _str(Object? v) => v is String ? v : '';

Map<String, dynamic> _map(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<Map<String, dynamic>> _maps(Object? v) => v is List
    ? <Map<String, dynamic>>[
        for (final item in v)
          if (item is Map) Map<String, dynamic>.from(item),
      ]
    : const <Map<String, dynamic>>[];

List<String> _strings(Object? v) => v is List
    ? <String>[
        for (final item in v)
          if (item is String && item.isNotEmpty) item,
      ]
    : const <String>[];

/// 一个 Bot（团队里的智能体）。
class DsBotInfo {
  const DsBotInfo({
    required this.id,
    required this.name,
    required this.role,
    required this.color,
    required this.sessionId,
    required this.model,
    required this.instructions,
    required this.brief,
    required this.waiting,
    required this.raw,
  });

  final String id;
  final String name;
  final String role;
  final String color;
  final String? sessionId;
  final String model;
  final String instructions;
  final String brief;
  final String waiting;
  final Map<String, dynamic> raw;

  bool get hasSession => sessionId != null && sessionId!.isNotEmpty;

  factory DsBotInfo.fromJson(Map<String, dynamic> json) {
    final sid = _str(json['sessionId']);
    final botId = _str(json['id']);
    return DsBotInfo(
      id: botId,
      name: _str(json['name']).isEmpty ? botId : _str(json['name']),
      role: _str(json['role']),
      color: _str(json['color']),
      sessionId: sid.isEmpty ? null : sid,
      model: _str(json['appliedModel']).isEmpty
          ? _str(json['model'])
          : _str(json['appliedModel']),
      instructions: _str(json['instructions']),
      brief: _str(json['brief']),
      waiting: _str(json['waiting']),
      raw: json,
    );
  }
}

/// 群聊（多个 Bot 的房间）。
class DsBotRoomInfo {
  const DsBotRoomInfo({
    required this.id,
    required this.name,
    required this.sessionId,
    required this.members,
    required this.mode,
    required this.paused,
    required this.admin,
    required this.notice,
    required this.raw,
  });

  final String id;
  final String name;
  final String? sessionId;
  final List<String> members;
  final String mode;
  final bool paused;
  final String admin;
  final String notice;
  final Map<String, dynamic> raw;

  bool get hasSession => sessionId != null && sessionId!.isNotEmpty;

  factory DsBotRoomInfo.fromJson(Map<String, dynamic> json) {
    final sid = _str(json['sessionId']);
    final roomId = _str(json['id']);
    final mode = _str(json['mode']);
    return DsBotRoomInfo(
      id: roomId,
      name: _str(json['name']).isEmpty ? roomId : _str(json['name']),
      sessionId: sid.isEmpty ? null : sid,
      members: _strings(json['members']),
      mode: mode,
      paused: json['paused'] == true,
      admin: _str(json['admin']),
      notice: _str(json['notice']),
      raw: json,
    );
  }
}

/// 待处理卡片（审批 / 提问 / 视图）。
class DsBotPendingCard {
  const DsBotPendingCard({
    required this.id,
    required this.sessionId,
    required this.kind,
    required this.title,
    required this.detail,
    required this.raw,
  });

  final String id;
  final String sessionId;
  final String kind;
  final String title;
  final String detail;
  final Map<String, dynamic> raw;
}

/// DS Bot 顶层状态（已由桥按设备授权过滤）。
class DsBotState {
  const DsBotState({
    required this.revision,
    required this.mainBotId,
    required this.readOnly,
    required this.bots,
    required this.rooms,
    required this.approvals,
    required this.questions,
    required this.views,
    required this.raw,
  });

  final int revision;
  final String mainBotId;
  final bool readOnly;
  final List<DsBotInfo> bots;
  final List<DsBotRoomInfo> rooms;
  final List<DsBotPendingCard> approvals;
  final List<DsBotPendingCard> questions;
  final List<DsBotPendingCard> views;
  final Map<String, dynamic> raw;

  List<DsBotPendingCard> get pending =>
      <DsBotPendingCard>[...approvals, ...questions, ...views];

  DsBotInfo? botById(String id) {
    for (final bot in bots) {
      if (bot.id == id) return bot;
    }
    return null;
  }

  DsBotRoomInfo? roomById(String id) {
    for (final room in rooms) {
      if (room.id == id) return room;
    }
    return null;
  }

  static List<DsBotPendingCard> _pending(Map<String, dynamic> raw, String kind) {
    final out = <DsBotPendingCard>[];
    final entries = raw.entries.toList();
    for (final entry in entries) {
      final sessionId = entry.key;
      final value = entry.value;
      final list = value is List
          ? value
          : (value is Map ? <dynamic>[value] : const <dynamic>[]);
      for (final rawItem in list) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        final id = _str(item['id']);
        final title = _str(item['title']).isNotEmpty
            ? _str(item['title'])
            : _str(item['tool']).isNotEmpty
                ? _str(item['tool'])
                : _str(item['kind']).isNotEmpty
                    ? _str(item['kind'])
                    : kind;
        final detail = _str(item['text']).isNotEmpty
            ? _str(item['text'])
            : _str(item['prompt']).isNotEmpty
                ? _str(item['prompt'])
                : _str(item['summary']);
        out.add(DsBotPendingCard(
          id: id.isEmpty ? '${kind}_${out.length}' : id,
          sessionId: sessionId,
          kind: kind,
          title: title,
          detail: detail,
          raw: item,
        ));
      }
    }
    return out;
  }

  factory DsBotState.fromJson(Map<String, dynamic> json) {
    final work = _map(json['work']);
    final approvals = <DsBotPendingCard>[];
    final rawApprovals = work['approvals'];
    if (rawApprovals is List) {
      for (final rawItem in rawApprovals) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        final id = _str(item['id']);
        final title = _str(item['tool']).isNotEmpty
            ? _str(item['tool'])
            : (_str(item['kind']).isNotEmpty ? _str(item['kind']) : 'approval');
        final detail = _str(item['text']).isNotEmpty
            ? _str(item['text'])
            : _str(item['message']);
        approvals.add(DsBotPendingCard(
          id: id.isEmpty ? 'approval_${approvals.length}' : id,
          sessionId: _str(item['sessionId']),
          kind: 'approval',
          title: title,
          detail: detail,
          raw: item,
        ));
      }
    }
    return DsBotState(
      revision: json['revision'] is num ? (json['revision'] as num).toInt() : 0,
      mainBotId: _str(json['mainBotId']),
      readOnly: json['readOnly'] == true,
      bots: <DsBotInfo>[
        for (final item in _maps(json['bots'])) DsBotInfo.fromJson(item),
      ],
      rooms: <DsBotRoomInfo>[
        for (final item in _maps(json['rooms'])) DsBotRoomInfo.fromJson(item),
      ],
      approvals: approvals,
      questions: _pending(_map(json['questions']), 'question'),
      views: _pending(_map(json['views']), 'view'),
      raw: json,
    );
  }
}

/// 聊天页的一条消息。
class DsBotChatItem {
  const DsBotChatItem({
    required this.kind,
    required this.text,
    required this.time,
    required this.botId,
    required this.name,
    required this.color,
    required this.event,
  });

  final String kind;
  final String text;
  final int? time;
  final String botId;
  final String name;
  final String color;
  final String event;

  bool get isUser => kind == 'user';
  bool get isBot => kind == 'bot' || kind == 'post';
  bool get isEvent => kind == 'event' || kind == 'divider';

  factory DsBotChatItem.fromJson(Map<String, dynamic> json) {
    final rawTime = json['time'];
    return DsBotChatItem(
      kind: _str(json['kind']).isEmpty ? 'bot' : _str(json['kind']),
      text: _str(json['text']),
      time: rawTime is num ? rawTime.toInt() : null,
      botId: _str(json['botId']),
      name: _str(json['name']),
      color: _str(json['color']),
      event: _str(json['event']),
    );
  }
}

/// `chat` / `room-chat` 的一页。
class DsBotChatSlice {
  const DsBotChatSlice({
    required this.sessionId,
    required this.items,
    required this.cursor,
    required this.raw,
  });

  final String sessionId;
  final List<DsBotChatItem> items;
  final Map<String, dynamic>? cursor;
  final Map<String, dynamic> raw;

  factory DsBotChatSlice.fromJson(Map<String, dynamic> json) {
    final rawCursor = json['cursor'];
    return DsBotChatSlice(
      sessionId: _str(json['sessionId']),
      items: <DsBotChatItem>[
        for (final item in _maps(json['items'])) DsBotChatItem.fromJson(item),
      ],
      cursor: rawCursor is Map && rawCursor.isNotEmpty
          ? Map<String, dynamic>.from(rawCursor)
          : null,
      raw: json,
    );
  }
}

/// DS Bot 调用客户端：薄封装桥的 `ds-bot-call` / `ds-bot-write` 帧。
class DsBotClient {
  DsBotClient(this.gateway);

  final GatewayClient gateway;
  static int _seq = 0;

  String _callId() {
    _seq += 1;
    return 'dsb-${DateTime.now().microsecondsSinceEpoch}-$_seq';
  }

  Never _fail(Map<String, dynamic> data) {
    final code = _str(data['code']).isEmpty
        ? (_str(data['error']).isEmpty ? 'DS_BOT_FAILED' : _str(data['error']))
        : _str(data['code']);
    final message = _str(data['error']).isNotEmpty
        ? _str(data['error'])
        : _str(data['message']);
    throw RequestException(code, message.isEmpty ? code : message);
  }

  Future<Map<String, dynamic>> _call(
    String endpoint, [
    Map<String, dynamic>? payload,
  ]) async {
    final data = await gateway.request('ds-bot-call', <String, dynamic>{
      'endpoint': endpoint,
      if (payload != null && payload.isNotEmpty) 'payload': payload,
    });
    if (data['ok'] != true) _fail(data);
    final value = data['value'];
    return value is Map
        ? Map<String, dynamic>.from(value)
        : <String, dynamic>{'value': value};
  }

  /// 写端点（幂等：同一 callId 重试不会重复执行）。
  Future<Map<String, dynamic>> write(
    String endpoint,
    Map<String, dynamic> payload, {
    String? callId,
  }) async {
    final data = await gateway.request('ds-bot-write', <String, dynamic>{
      'callId': callId ?? _callId(),
      'endpoint': endpoint,
      'payload': payload,
    });
    if (data['ok'] != true) _fail(data);
    final value = data['value'];
    return value is Map
        ? Map<String, dynamic>.from(value)
        : <String, dynamic>{'value': value};
  }

  Future<DsBotState> state() async =>
      DsBotState.fromJson(await _call('state'));

  Future<DsBotChatSlice> chat(
    String botId, {
    Map<String, dynamic>? cursor,
  }) async {
    final value = await _call('chat', <String, dynamic>{
      'botId': botId,
      'cursor': ?cursor,
    });
    return DsBotChatSlice.fromJson(value);
  }

  Future<DsBotChatSlice> roomChat(
    String roomId, {
    Map<String, dynamic>? cursor,
  }) async {
    final value = await _call('room-chat', <String, dynamic>{
      'roomId': roomId,
      'cursor': ?cursor,
    });
    return DsBotChatSlice.fromJson(value);
  }

  Future<void> send(
    String sessionId,
    String text, {
    String mode = 'queue',
  }) =>
      write('send', <String, dynamic>{
        'sessionId': sessionId,
        'text': text,
        'mode': mode,
      });
}
