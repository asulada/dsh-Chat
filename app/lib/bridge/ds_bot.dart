/// DS Bot 协议模型与调用封装（桥能力位 `ds-bot-v1` / `ds-bot-write-v1`）。
///
/// 帧形状见 bridge `src/host/ws-ds-bot.ts` 与 `docs/project/API.md`：
/// - 读：`ds-bot-call {endpoint,payload}` → `ds-bot-result {ok,endpoint,value}`
/// - 写：`ds-bot-write {callId,endpoint,payload}` → `ds-bot-write-result`
/// - 推送：`ds-bot-feed {event,data}` / `ds-bot-feed-end`
library;

export 'ds_bot_feed.dart' show DsBotFeedFrame, DsBotFeedKind;
export 'ds_bot_work.dart'
    show DsBotWork, DsBotGoal, DsBotTodo, DsBotWorkSnapshot;

import 'gateway.dart';
import 'ds_bot_work.dart';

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

  /// 提问卡的选项（`options` 的字符串或 `{label,description}`）。
  List<Map<String, dynamic>> get options {
    final source = raw['options'];
    if (source is! List) return const <Map<String, dynamic>>[];
    return source.map((item) {
      if (item is String) {
        return <String, dynamic>{'label': item, 'description': ''};
      }
      if (item is Map) {
        final o = Map<String, dynamic>.from(item);
        final label = _str(o['label']).isNotEmpty
            ? _str(o['label'])
            : _str(o['text']).isNotEmpty
                ? _str(o['text'])
                : _str(o['value']);
        return <String, dynamic>{
          'label': label,
          'description': _str(o['description']),
        };
      }
      return <String, dynamic>{'label': '', 'description': ''};
    }).where((o) => (o['label'] as String).isNotEmpty).toList();
  }

  bool get multiSelect => raw['multiSelect'] == true;
  bool get allowCustom => raw['allowCustom'] == true || options.isEmpty;
  String get questionText => _str(raw['question']).isNotEmpty
      ? _str(raw['question'])
      : _str(raw['header']);
  String get detailText => _str(raw['detail']);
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

  /// 工作 / 目标 / 待办投影（A9/A10）：work.paused、room.goal、room.todos。
  DsBotWorkSnapshot get workSnapshot => DsBotWorkSnapshot.fromState(raw);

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

  /// `hello` 握手：`{revision,api,apiMin,...}`，用于诊断能力/协议版本。
  Future<Map<String, dynamic>> hello() => _call('hello');

  /// `notices`：`boot` / `since` 两种游标，用于待处理通知的增量拉取。
  Future<Map<String, dynamic>> notices({Object? boot, Object? since}) =>
      _call('notices', <String, dynamic>{
        'boot': ?boot,
        'since': ?since,
      });

  /// 头像字节/引用。桥在 state 里用 `avatars:'ref'` 注入引用，这里按需取单个。
  Future<Map<String, dynamic>> avatar({String? botId, String? roomId}) =>
      _call('avatar', <String, dynamic>{
        'botId': ?botId,
        'roomId': ?roomId,
      });

  /// 群聊进度 / 群聊行 / 群聊搜索 / 群聊旁聊回复 / 模型列表（桥只读白名单的其他端点）。
  Future<Map<String, dynamic>> roomProgress(String roomId) =>
      _call('room-progress', <String, dynamic>{'roomId': roomId});

  Future<Map<String, dynamic>> groupRows(
    String roomId, {
    Object? from,
    Object? to,
    Object? anchor,
  }) =>
      _call('group-rows', <String, dynamic>{
        'roomId': roomId,
        'from': ?from,
        'to': ?to,
        'anchor': ?anchor,
      });

  Future<Map<String, dynamic>> groupSearch(
    String roomId,
    String query, {
    Object? before,
    Object? offset,
  }) =>
      _call('group-search', <String, dynamic>{
        'roomId': roomId,
        'query': query,
        'before': ?before,
        'offset': ?offset,
      });

  Future<Map<String, dynamic>> groupRelayReplies(String sessionId, {bool preview = false}) =>
      _call('group-relay-replies', <String, dynamic>{
        'sessionId': sessionId,
        'preview': preview,
      });

  Future<Map<String, dynamic>> models() => _call('models');

  /// 提问卡作答：选中项与可选自定义文本。
  Future<void> answerQuestion(
    String sessionId,
    String questionId, {
    List<String> selected = const <String>[],
    String? custom,
  }) =>
      write('answer-question', <String, dynamic>{
        'sessionId': sessionId,
        'questionId': questionId,
        'answer': <String, dynamic>{
          'selected': selected,
          'custom': ?((custom != null && custom.isNotEmpty) ? custom : null),
        },
      });

  /// 视图卡回复：action + values。
  Future<void> viewReply(
    String sessionId,
    String viewId,
    String action, [
    Map<String, dynamic>? values,
  ]) =>
      write('view-reply', <String, dynamic>{
        'sessionId': sessionId,
        'viewId': viewId,
        'action': action,
        'values': ?values,
      });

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

  // ---- 团队协作写端点：按桥 src/host/ds-bot-write.ts 的字段白名单封装 ----

  /// 审批卡答复：`allow` / `reject`（桥拒绝 always）。
  Future<void> approvalAnswer(String id, String choice) =>
      write('approval-answer', <String, dynamic>{'id': id, 'choice': choice});

  Future<void> dismissQuestion(String sessionId) =>
      write('dismiss-question', <String, dynamic>{'sessionId': sessionId});

  Future<void> dismissView(String sessionId) =>
      write('dismiss-view', <String, dynamic>{'sessionId': sessionId});

  Future<void> stopRoomWork(String roomId) =>
      write('stop-room-work', <String, dynamic>{'roomId': roomId});

  Future<void> resumeRoomPause(String roomId) =>
      write('resume-room-pause', <String, dynamic>{'roomId': roomId});

  Future<void> stopMemberWork(String roomId, String botId) =>
      write('stop-member-work', <String, dynamic>{
        'roomId': roomId,
        'botId': botId,
      });

  Future<void> stopChat(String botId) =>
      write('stop-chat', <String, dynamic>{'botId': botId});

  Future<void> stopSubagent(String sessionId, {String? parentSessionId}) =>
      write('stop-subagent', <String, dynamic>{
        'sessionId': sessionId,
        'parentSessionId': ?parentSessionId,
      });

  Future<void> stopAgent(String agentId, {String? sessionId}) =>
      write('stop-agent', <String, dynamic>{
        'agentId': agentId,
        'sessionId': ?sessionId,
      });

  Future<void> resume(
    String botId, {
    String? sessionId,
    String? roomId,
  }) =>
      write('resume', <String, dynamic>{
        'botId': botId,
        'sessionId': ?sessionId,
        'roomId': ?roomId,
      });

  Future<void> resumeWork(String id) =>
      write('resume-work', <String, dynamic>{'id': id});

  Future<void> abandonWork(String id) =>
      write('abandon-work', <String, dynamic>{'id': id});

  Future<void> cancelWork(String id, {String? reason}) =>
      write('cancel-work', <String, dynamic>{
        'id': id,
        'reason': ?reason,
      });

  Future<void> groupNewPart(String roomId, {List<String>? botIds}) =>
      write('group-new-part', <String, dynamic>{
        'roomId': roomId,
        'botIds': ?botIds,
      });

  Future<void> goalDraft(String roomId, String text) =>
      write('goal-draft', <String, dynamic>{'roomId': roomId, 'text': text});

  /// `action`: pause / resume / stop / clear。
  Future<void> goalControl(
    String roomId,
    String goalId,
    String action, {
    bool? stopWork,
  }) =>
      write('goal-control', <String, dynamic>{
        'roomId': roomId,
        'goalId': goalId,
        'action': action,
        'stopWork': ?stopWork,
      });

  Future<void> taskNote(String roomId, String id, String text) =>
      write('task-note', <String, dynamic>{
        'roomId': roomId,
        'id': id,
        'text': text,
      });

  Future<void> taskCancel(String roomId, String id) =>
      write('task-cancel', <String, dynamic>{'roomId': roomId, 'id': id});

  /// `action`: clear / remove / done；remove/done 需 id。
  Future<void> roomTodo(
    String roomId, {
    String? action,
    String? id,
    bool? done,
  }) =>
      write('room-todo', <String, dynamic>{
        'roomId': roomId,
        'action': ?action,
        'id': ?id,
        'done': ?done,
      });

  Future<void> createRoom(
    List<String> members, {
    String? name,
    String? admin,
    bool? greet,
  }) =>
      write('create-room', <String, dynamic>{
        'members': members,
        'name': ?name,
        'admin': ?admin,
        'greet': ?greet,
      });

  Future<void> updateRoom(
    String id, {
    String? name,
    String? notice,
    String? mode,
    String? admin,
    List<String>? members,
    List<String>? add,
    List<String>? remove,
    String? section,
    Object? sectionId,
  }) =>
      write('update-room', <String, dynamic>{
        'id': id,
        'name': ?name,
        'notice': ?notice,
        'mode': ?mode,
        'admin': ?admin,
        'members': ?members,
        'add': ?add,
        'remove': ?remove,
        'section': ?section,
        'sectionId': ?sectionId,
      });

  Future<void> deleteRoom(String id) =>
      write('delete-room', <String, dynamic>{'id': id});

  Future<void> createBot(
    String name, {
    String? role,
    String? color,
    String? instructions,
    String? brief,
    String? model,
    String? effort,
    String? agentPreset,
    String? section,
    Object? sectionId,
  }) =>
      write('create-bot', <String, dynamic>{
        'name': name,
        'role': ?role,
        'color': ?color,
        'instructions': ?instructions,
        'brief': ?brief,
        'model': ?model,
        'effort': ?effort,
        'agentPreset': ?agentPreset,
        'section': ?section,
        'sectionId': ?sectionId,
      });

  Future<void> updateBot(
    String id, {
    String? name,
    String? role,
    String? color,
    String? instructions,
    String? brief,
    String? model,
    String? effort,
    String? agentPreset,
    String? section,
    Object? sectionId,
  }) =>
      write('update-bot', <String, dynamic>{
        'id': id,
        'name': ?name,
        'role': ?role,
        'color': ?color,
        'instructions': ?instructions,
        'brief': ?brief,
        'model': ?model,
        'effort': ?effort,
        'agentPreset': ?agentPreset,
        'section': ?section,
        'sectionId': ?sectionId,
      });

  Future<void> duplicateBot(String id) =>
      write('duplicate-bot', <String, dynamic>{'id': id});

  Future<void> deleteBot(String id) =>
      write('delete-bot', <String, dynamic>{'id': id});

  Future<void> setMain(
    String id, {
    bool? main,
    bool? primary,
    String? replace,
  }) =>
      write('set-main', <String, dynamic>{
        'id': id,
        'main': ?main,
        'primary': ?primary,
        'replace': ?replace,
      });

  Future<void> setFlags(
    String id, {
    bool? pinned,
    bool? hidden,
    Object? sectionId,
  }) =>
      write('set-flags', <String, dynamic>{
        'id': id,
        'pinned': ?pinned,
        'hidden': ?hidden,
        'sectionId': ?sectionId,
      });
}
