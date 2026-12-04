/// 语音订阅与日程管理的 WS 帧客户端封装（纯协议层，不碰 UI）。
///
/// 帧族与事实来源：
/// - `speech-input-v1`：`speech-subscribe` / `speech-unsubscribe` /
///   `speech-configure` / `speech-cancel-preparation`
///   （bridge `src/host/ws-speech.ts:222-332`）；
/// - `chat-schedules-v1` / `schedule-management-v2`：`schedule-catalog` /
///   `schedule-list` / `schedule-update` / `schedule-delete-inactive`
///   （bridge `src/host/ws-schedule.ts:118-287`）。
///
/// 职责边界：`speech.dart` 的 `SpeechClient` 管语音目录/准备/转写，本文件只补
/// **订阅生命周期**与推送判别；`gateway_schedule.dart` 已有 list/view/create/
/// edit/run/delete/history，本文件只补 catalog、两种 list 口径、update 与
/// delete-inactive。方法名与两个既有文件都不重名，导入后不会歧义。
///
/// scope（`ws-schedule.ts:53-67`）：catalog/list/history/view 需 `chat.read`；
/// create/edit/update/delete/run/delete-inactive 需 `chat.write`；越权回
/// `FORBIDDEN_SCOPE`（statusCode 403）。
library;

import 'gateway.dart';
import 'gateway_schedule.dart';
import 'speech_types.dart';

String _str(Object? v) => v is String ? v : '';
String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _intOf(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
Map<String, dynamic>? _mapOf(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : null;
List<dynamic> _listOf(Object? v) => v is List ? v : const [];
Iterable<Map<String, dynamic>> _maps(Object? v) sync* {
  for (final entry in _listOf(v)) {
    final map = _mapOf(entry);
    if (map != null) yield map;
  }
}
List<ScheduleTask> _tasks(Object? v) =>
    <ScheduleTask>[for (final map in _maps(v)) ScheduleTask.fromJson(map)];

// ───────────────────────── 语音订阅 ─────────────────────────

/// `speech-subscribe` 应答（`ws-speech.ts:234-240`）。
class SpeechSubscribeReply {
  const SpeechSubscribeReply({required this.requestId});
  factory SpeechSubscribeReply.fromJson(Map<String, dynamic> json) =>
      SpeechSubscribeReply(requestId: _str(json['requestId']));
  final String requestId;
  Map<String, dynamic> toJson() => <String, dynamic>{'requestId': requestId};
}

/// `speech-unsubscribed` / `speech-configured` 共用的纯 id 应答
/// （`ws-speech.ts:222-225`、`:307-314`）。
class SpeechIdReply {
  const SpeechIdReply({required this.requestId});
  factory SpeechIdReply.fromJson(Map<String, dynamic> json) =>
      SpeechIdReply(requestId: _str(json['requestId']));
  final String requestId;
  Map<String, dynamic> toJson() => <String, dynamic>{'requestId': requestId};
}

/// `speech-preparation-cancelled` 应答（`ws-speech.ts:329-332`）。
class SpeechPreparationCancelled {
  const SpeechPreparationCancelled({required this.requestId,
      required this.providerId});
  factory SpeechPreparationCancelled.fromJson(Map<String, dynamic> json) =>
      SpeechPreparationCancelled(
        requestId: _str(json['requestId']),
        providerId: _str(json['providerId']),
      );
  final String requestId;
  final String providerId;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId, 'providerId': providerId,
  };
}

/// `speech-state.data.selection`（`ws-speech.ts:345-368`）。
class SpeechSelection {
  const SpeechSelection({this.providerId, this.language});
  factory SpeechSelection.fromJson(Map<String, dynamic> json) =>
      SpeechSelection(providerId: _strOrNull(json['providerId']),
          language: _strOrNull(json['language']));
  final String? providerId;
  final String? language;
  Map<String, dynamic> toJson() => <String, dynamic>{
    if (providerId != null) 'providerId': providerId,
    if (language != null) 'language': language,
  };
}

/// 语音推送基类。三类推送经 [parseSpeechPushEvent] 判别。
sealed class SpeechPushEvent {
  const SpeechPushEvent();
  String get kind;
}

/// `speech-state` 推送（`ws-speech.ts:345-368`）。
///
/// 该 kind 在 bridge 的 `REQUEST_ID_ECHO_EXCLUDED_KINDS` 里
/// （`ws-protocol.ts:1043-1065`）：处理器自己写 requestId，值等于**订阅请求**的
/// requestId（`follow.requestId`），不是这条推送的 id。
final class SpeechStateEvent extends SpeechPushEvent {
  const SpeechStateEvent({required this.requestId,
      this.providers = const <SpeechProvider>[],
      this.selection = const SpeechSelection(),
      this.maxAudioBytes = speechMaxAudioBytes,
      this.maxDurationSeconds = 120});
  factory SpeechStateEvent.fromJson(Map<String, dynamic> json) {
    final providers = <SpeechProvider>[];
    for (final map in _maps(json['providers'])) {
      final provider = SpeechProvider.fromJson(map);
      if (provider.id.isNotEmpty) providers.add(provider);
    }
    return SpeechStateEvent(
      requestId: _str(json['requestId']), providers: providers,
      selection: SpeechSelection.fromJson(
          _mapOf(json['selection']) ?? const <String, dynamic>{}),
      maxAudioBytes: _intOf(json['maxAudioBytes']) ?? speechMaxAudioBytes,
      maxDurationSeconds: _intOf(json['maxDurationSeconds']) ?? 120,
    );
  }
  final String requestId;
  final List<SpeechProvider> providers;
  final SpeechSelection selection;
  final int maxAudioBytes;
  final int maxDurationSeconds;
  @override
  String get kind => 'speech-state';
  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId,
    'providers': <Map<String, dynamic>>[for (final p in providers) p.toJson()],
    'selection': selection.toJson(), 'maxAudioBytes': maxAudioBytes,
    'maxDurationSeconds': maxDurationSeconds,
  };
}

/// `speech-preparing` 推送（`ws-speech.ts:321-326`）；不在订阅回显名单里，
/// requestId 由处理器自己生成。
final class SpeechPreparingEvent extends SpeechPushEvent {
  const SpeechPreparingEvent({required this.requestId, required this.providerId});
  factory SpeechPreparingEvent.fromJson(Map<String, dynamic> json) =>
      SpeechPreparingEvent(requestId: _str(json['requestId']),
          providerId: _str(json['providerId']));
  final String requestId;
  final String providerId;
  @override
  String get kind => 'speech-preparing';
  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId, 'providerId': providerId,
  };
}

/// `speech-transcript` 推送（`ws-speech.ts:286-303`）；同样不在回显名单里。
final class SpeechTranscriptEvent extends SpeechPushEvent {
  const SpeechTranscriptEvent({required this.requestId, required this.transcript});
  factory SpeechTranscriptEvent.fromJson(Map<String, dynamic> json) =>
      SpeechTranscriptEvent(
        requestId: _str(json['requestId']),
        transcript: SpeechTranscript.fromJson(json),
      );
  final String requestId;
  final SpeechTranscript transcript;
  @override
  String get kind => 'speech-transcript';
  Map<String, dynamic> toJson() => <String, dynamic>{
    'requestId': requestId, ...transcript.toJson(),
  };
}

/// 判别一条语音推送；[frame] 可以是整帧 `{kind,data}` 或裸 data。
/// 未知/非语音 kind 返回 null（调用方直接丢弃）。
SpeechPushEvent? parseSpeechPushEvent(Map<String, dynamic> frame) {
  final data = _mapOf(frame['data']) ?? frame;
  final kind = _strOrNull(frame['kind']) ?? _strOrNull(data['kind']);
  return switch (kind) {
    'speech-state' => SpeechStateEvent.fromJson(data),
    'speech-preparing' => SpeechPreparingEvent.fromJson(data),
    'speech-transcript' => SpeechTranscriptEvent.fromJson(data),
    _ => null,
  };
}

/// 推送入口回调。
typedef SpeechPushHandler = void Function(SpeechPushEvent event);

/// 一次性喂入点：识别就回调，识别不了静默丢弃。
void dispatchSpeechPush(Map<String, dynamic> data, SpeechPushHandler handler) {
  final event = parseSpeechPushEvent(data);
  if (event != null) handler(event);
}

/// 可复用的推送喂入口，暴露任务要求的 `void onSpeechPush(data)` 形状。
class SpeechPushFeed {
  SpeechPushFeed(this.handler);
  final SpeechPushHandler handler;
  void onSpeechPush(Map<String, dynamic> data) =>
      dispatchSpeechPush(data, handler);
}

// ───────────────────────── 日程（只补既有之外的帧） ─────────────────────────

/// `schedule-catalog` 应答：内核全量目录，不需要 sessionId
/// （`ws-schedule.ts:121-125`）。
class ScheduleCatalogReply {
  const ScheduleCatalogReply({required this.items, this.requestId});
  factory ScheduleCatalogReply.fromJson(Map<String, dynamic> json) =>
      ScheduleCatalogReply(items: _tasks(json['items']),
          requestId: _strOrNull(json['requestId']));
  final List<ScheduleTask> items;
  final String? requestId;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'items': <Map<String, dynamic>>[for (final t in items) t.toJson()],
    if (requestId != null) 'requestId': requestId,
  };
}

/// `schedule-list` 两种互斥口径的应答基类（`ws-schedule.ts:127-176`）。
sealed class ScheduleListReply {
  const ScheduleListReply();
  List<ScheduleTask> get items;
}

/// 宿主级分页：`{items,shown,total,limit,offset}`（`ws-schedule.ts:143-166`）。
final class SchedulePagedReply extends ScheduleListReply {
  const SchedulePagedReply({required this.items, required this.shown,
      required this.total, required this.limit, required this.offset});
  factory SchedulePagedReply.fromJson(Map<String, dynamic> json) {
    final items = _tasks(json['items']);
    return SchedulePagedReply(
      items: items, shown: _intOf(json['shown']) ?? items.length,
      total: _intOf(json['total']) ?? items.length,
      limit: _intOf(json['limit']) ?? 100, offset: _intOf(json['offset']) ?? 0,
    );
  }
  @override
  final List<ScheduleTask> items;
  final int shown;
  final int total;
  final int limit;
  final int offset;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'items': <Map<String, dynamic>>[for (final t in items) t.toJson()],
    'shown': shown, 'total': total, 'limit': limit, 'offset': offset,
  };
}

/// 会话口径：`{items,sessionId}`，只含该会话的 active 任务
/// （`ws-schedule.ts:168-172`）。
final class ScheduleSessionReply extends ScheduleListReply {
  const ScheduleSessionReply({required this.items, required this.sessionId});
  factory ScheduleSessionReply.fromJson(Map<String, dynamic> json) =>
      ScheduleSessionReply(items: _tasks(json['items']),
          sessionId: _str(json['sessionId']));
  @override
  final List<ScheduleTask> items;
  final String sessionId;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'items': <Map<String, dynamic>>[for (final t in items) t.toJson()],
    'sessionId': sessionId,
  };
}

/// `schedule-update` 应答基类（`ws-schedule.ts:260-287`）。
sealed class ScheduleUpdateReply {
  const ScheduleUpdateReply();
}

/// `{id,updated:true,record}`。
final class ScheduleUpdatedReply extends ScheduleUpdateReply {
  const ScheduleUpdatedReply({required this.id, required this.record});
  factory ScheduleUpdatedReply.fromJson(Map<String, dynamic> json) =>
      ScheduleUpdatedReply(
        id: _str(json['id']),
        record: ScheduleTask.fromJson(
            _mapOf(json['record']) ?? const <String, dynamic>{}),
      );
  final String id;
  final ScheduleTask record;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id, 'updated': true, 'record': record.toJson(),
  };
}

/// `{id,updated:false,code:'schedule_not_found'}`。
final class ScheduleNotFoundReply extends ScheduleUpdateReply {
  const ScheduleNotFoundReply({required this.id, required this.code});
  factory ScheduleNotFoundReply.fromJson(Map<String, dynamic> json) =>
      ScheduleNotFoundReply(id: _str(json['id']),
          code: _str(json['code']).isEmpty
              ? 'schedule_not_found' : _str(json['code']));
  final String id;
  final String code;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id, 'updated': false, 'code': code,
  };
}

/// schedule 管理系列的显式结果信封（`ws-schedule.ts:216-243`）：
/// `{ok:true,value}` 与 `{ok:false,error:{code,message}}` 不静默解包。
sealed class ScheduleEnvelope<T> {
  const ScheduleEnvelope();
}
final class ScheduleOk<T> extends ScheduleEnvelope<T> {
  const ScheduleOk(this.value);
  final T value;
}
final class ScheduleError<T> extends ScheduleEnvelope<T> {
  const ScheduleError({required this.code, required this.message});
  final String code;
  final String message;
}

/// 解析结果信封；[parseValue] 决定 `value` 的形状（delete-inactive 由内核定义）。
ScheduleEnvelope<T> parseScheduleEnvelope<T>(
    Map<String, dynamic> json, T Function(Object? value) parseValue) {
  if (json['ok'] == true) return ScheduleOk<T>(parseValue(json['value']));
  final error = _mapOf(json['error']) ?? const <String, dynamic>{};
  return ScheduleError<T>(code: _str(error['code']),
      message: _str(error['message']));
}

// ───────────────────────── GatewayClient 扩展 ─────────────────────────

/// 语音订阅与日程新增帧的类型化入口。
extension GatewaySpeechScheduleFrames on GatewayClient {
  /// 订阅语音输入（`speech-subscribe`，`ws-speech.ts:234-240`）。
  ///
  /// 应答后紧跟着一条 `speech-state` 推送；用 [speechPushEvents] 或
  /// [SpeechPushFeed] 接住。重复订阅会替换旧 follow，不是叠加。
  Future<SpeechSubscribeReply> subscribeSpeech() async =>
      SpeechSubscribeReply.fromJson(
          await request('speech-subscribe', const <String, dynamic>{}));

  /// 退订语音输入（`speech-unsubscribe`，`ws-speech.ts:222-225`）。
  Future<SpeechIdReply> unsubscribeSpeech() async =>
      SpeechIdReply.fromJson(
          await request('speech-unsubscribe', const <String, dynamic>{}));

  /// 修改语音 provider / 语言（`speech-configure`，`ws-speech.ts:307-314`）。
  ///
  /// 两者至少给一个，否则桥回 `bad-request`；本地先抛同样的
  /// `RequestException('BAD_REQUEST', 'Provide providerId or language')`。
  Future<SpeechIdReply> configureSpeech({String? providerId, String? language}) {
    final id = providerId?.trim() ?? '';
    final lang = language?.trim() ?? '';
    if (id.isEmpty && lang.isEmpty) {
      throw RequestException('BAD_REQUEST', 'Provide providerId or language');
    }
    return _configureSpeechRequest(id, lang);
  }

  Future<SpeechIdReply> _configureSpeechRequest(String providerId,
          String language) async =>
      SpeechIdReply.fromJson(await request('speech-configure',
          <String, dynamic>{
            if (providerId.isNotEmpty) 'providerId': providerId,
            if (language.isNotEmpty) 'language': language,
          }));

  /// 取消某 provider 的准备任务（`speech-cancel-preparation`，
  /// `ws-speech.ts:329-332`）。
  Future<SpeechPreparationCancelled> cancelSpeechPreparation(
          String providerId) async =>
      SpeechPreparationCancelled.fromJson(await request(
          'speech-cancel-preparation',
          <String, dynamic>{'providerId': providerId}));

  /// 把 gateway 的语音推送流映射成类型化事件，未知 kind 直接过滤。
  Stream<SpeechPushEvent> speechPushEvents() => speechPushes
      .map(parseSpeechPushEvent)
      .where((event) => event != null)
      .cast<SpeechPushEvent>();

  /// 日程目录（`schedule-catalog`，`ws-schedule.ts:121-125`）；需 `chat.read`。
  Future<ScheduleCatalogReply> scheduleCatalog() async =>
      ScheduleCatalogReply.fromJson(
          await request('schedule-catalog', const <String, dynamic>{}));

  /// `schedule-list` 两种互斥口径（`ws-schedule.ts:127-176`）。
  ///
  /// 传 [sessionId] 走会话口径；传 [active]/[limit]/[offset] 走宿主分页口径；
  /// 两者同时给或都不给，桥回 400 BAD_REQUEST，本地先抛同样的
  /// [RequestException]（limit 1..500、offset>=0 也本地校验）。
  Future<ScheduleListReply> scheduleListMode({String? sessionId, bool? active,
      int? limit, int? offset}) async {
    final sid = sessionId?.trim() ?? '';
    final hasPaging = active != null || limit != null || offset != null;
    if (hasPaging && sid.isNotEmpty) {
      throw RequestException('BAD_REQUEST',
          'schedule-list takes either sessionId or active/limit/offset, not both.');
    }
    if (!hasPaging && sid.isEmpty) {
      throw RequestException('BAD_REQUEST',
          'schedule-list needs sessionId or active/limit/offset.');
    }
    if (limit != null && (limit < 1 || limit > 500)) {
      throw RequestException('BAD_REQUEST',
          'schedule-list limit must be an integer 1..500.');
    }
    if (offset != null && offset < 0) {
      throw RequestException('BAD_REQUEST',
          'schedule-list offset must be an integer >= 0.');
    }
    final data = await request('schedule-list', <String, dynamic>{
      if (sid.isNotEmpty) 'sessionId': sid,
      'active': ?active, 'limit': ?limit, 'offset': ?offset,
    });
    return sid.isNotEmpty
        ? ScheduleSessionReply.fromJson(data)
        : SchedulePagedReply.fromJson(data);
  }

  /// 会话口径便捷入口，等价 `scheduleListMode(sessionId: ...)`。
  Future<ScheduleSessionReply> scheduleListForSession(String sessionId) async =>
      await scheduleListMode(sessionId: sessionId) as ScheduleSessionReply;

  /// 宿主分页便捷入口（默认 limit 100，由桥补默认值）。
  Future<SchedulePagedReply> scheduleListPaged(
          {bool? active, int? limit, int? offset}) async =>
      await scheduleListMode(active: active, limit: limit, offset: offset)
          as SchedulePagedReply;

  /// 更新日程（`schedule-update`，`ws-schedule.ts:260-287`）；需 `chat.write`。
  ///
  /// [expected] 必须是桥给出的映射记录回声且 `expected.id == id`，否则本地抛
  /// 桥同文案的 BAD_REQUEST。`change` 是 ScheduleTimingChange 原样透传
  /// （cron 变体 snake_case，`ws-schedule.ts:274-278`）。
  Future<ScheduleUpdateReply> scheduleUpdate({required String sessionId,
      required String id, required Map<String, dynamic> expected,
      String? title, String? prompt, Map<String, dynamic>? change}) async {
    if (expected['id'] != id) {
      throw RequestException('BAD_REQUEST',
          'schedule-update requires the complete expected record with a matching id.');
    }
    final data = await request('schedule-update', <String, dynamic>{
      'sessionId': sessionId, 'id': id, 'expected': expected,
      'title': ?title, 'prompt': ?prompt, 'change': ?change,
    });
    return data['updated'] == true
        ? ScheduleUpdatedReply.fromJson(data)
        : ScheduleNotFoundReply.fromJson(data);
  }

  /// 清理已结束任务（`schedule-delete-inactive`，`ws-schedule.ts:216-243`）。
  ///
  /// **破坏性**：必须显式 `confirm: true`，否则桥回 400，本方法先本地抛
  /// `RequestException('BAD_REQUEST', 'schedule-delete-inactive requires confirm: true.')`。
  /// 结果保留 `{ok:true,value}` / `{ok:false,error}` 信封，不静默解包。
  Future<ScheduleEnvelope<Object?>> scheduleDeleteInactive(
      {bool confirm = false}) async {
    if (!confirm) {
      throw RequestException('BAD_REQUEST',
          'schedule-delete-inactive requires confirm: true.');
    }
    final data = await request('schedule-delete-inactive',
        const <String, dynamic>{'confirm': true});
    return parseScheduleEnvelope<Object?>(data, (value) => value);
  }
}
