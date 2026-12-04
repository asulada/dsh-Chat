/// 语音订阅 / 日程管理帧（`speech_subscribe.dart`）的 JSON 往返与解析容错单测。
///
/// 覆盖：
/// - 三种 `SpeechPushEvent` 的分类与未知 kind 丢弃；
/// - `ScheduleListReply` 分页 / 单会话两态、`ScheduleUpdateReply` 两态；
/// - `ScheduleEnvelope` 的 ok/error 不许静默解包；
/// - 本地参数校验文案与源码逐字一致（桥 400 同文案）。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/speech_subscribe.dart';
import 'package:dshchat/bridge/speech_types.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假网关：只记录请求帧、按预设回放应答，不建连。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<({String type, Map<String, dynamic> payload})> requests = [];
  Map<String, dynamic> reply = const <String, dynamic>{};

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type: type, payload: Map<String, dynamic>.from(payload)));
    return reply;
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);
}

/// 桥 `schedule-*` 返回的一条任务（app 记录：带 sessionId / status）。
Map<String, dynamic> _taskJson({String id = 't1'}) => <String, dynamic>{
  'id': id,
  'sessionId': 's1',
  'title': '每日摘要',
  'prompt': '汇总今天的消息',
  'kind': 'daily',
  'time': '09:00',
  'timeZone': 'Asia/Shanghai',
  'status': 'active',
  'scheduledAt': 1767225600000,
};

/// 把本地校验的 RequestException 取出来，顺便断言它没发请求。
Future<RequestException> _badRequest(
  _FakeGateway gw,
  Future<Object?> Function() run,
) async {
  try {
    await run();
  } on RequestException catch (error) {
    expect(gw.requests, isEmpty, reason: '本地校验应在发帧前拦下');
    return error;
  }
  fail('应当抛 RequestException');
}

void main() {
  group('SpeechPushEvent 判别', () {
    test('speech-state：整帧 {kind,data}，畸形成员跳过', () {
      final event = parseSpeechPushEvent(<String, dynamic>{
        'kind': 'speech-state',
        'data': <String, dynamic>{
          'requestId': 'r1',
          'providers': <dynamic>[
            <String, dynamic>{
              'id': 'p1',
              'name': 'Provider 1',
              'languages': <dynamic>['zh', 'en'],
              'location': 'https://example.com/p1',
            },
            <String, dynamic>{'id': '', 'name': '没有 id'},
            'garbage',
          ],
          'selection': <String, dynamic>{'providerId': 'p1', 'language': 'zh'},
          'maxAudioBytes': 64000,
          'maxDurationSeconds': 60,
        },
      });
      expect(event, isA<SpeechStateEvent>());
      final state = event! as SpeechStateEvent;
      expect(state.kind, 'speech-state');
      expect(state.requestId, 'r1');
      expect(state.providers, hasLength(1));
      expect(state.providers.single.id, 'p1');
      expect(state.providers.single.languages, <String>['zh', 'en']);
      expect(state.selection.providerId, 'p1');
      expect(state.selection.language, 'zh');
      expect(state.maxAudioBytes, 64000);
      expect(state.maxDurationSeconds, 60);
    });

    test('speech-state：缺省上限回桥默认（4 MiB / 120s）', () {
      final state = SpeechStateEvent.fromJson(const <String, dynamic>{});
      expect(state.providers, isEmpty);
      expect(state.selection.providerId, isNull);
      expect(state.maxAudioBytes, speechMaxAudioBytes);
      expect(state.maxDurationSeconds, 120);
    });

    test('speech-preparing：裸 data（kind 在 data 里）', () {
      final event = parseSpeechPushEvent(<String, dynamic>{
        'data': <String, dynamic>{
          'kind': 'speech-preparing',
          'requestId': 'r2',
          'providerId': 'p1',
        },
      });
      expect(event, isA<SpeechPreparingEvent>());
      final preparing = event! as SpeechPreparingEvent;
      expect(preparing.kind, 'speech-preparing');
      expect(preparing.requestId, 'r2');
      expect(preparing.providerId, 'p1');
    });

    test('speech-transcript：整帧 {kind,data}，小数秒保留', () {
      final event = parseSpeechPushEvent(<String, dynamic>{
        'kind': 'speech-transcript',
        'data': <String, dynamic>{
          'requestId': 'r3',
          'text': '你好世界',
          'audioSeconds': 1.5,
          'inferenceSeconds': 0.25,
        },
      });
      expect(event, isA<SpeechTranscriptEvent>());
      final transcript = event! as SpeechTranscriptEvent;
      expect(transcript.kind, 'speech-transcript');
      expect(transcript.requestId, 'r3');
      expect(transcript.transcript.text, '你好世界');
      expect(transcript.transcript.audioSeconds, 1.5);
      expect(transcript.transcript.inferenceSeconds, 0.25);
    });

    test('未知 / 非语音 kind 回 null', () {
      expect(parseSpeechPushEvent(<String, dynamic>{}), isNull);
      expect(
        parseSpeechPushEvent(<String, dynamic>{'kind': 'speech-catalog'}),
        isNull,
      );
      expect(
        parseSpeechPushEvent(<String, dynamic>{
          'kind': 'chat.message.delta',
          'data': <String, dynamic>{'text': 'x'},
        }),
        isNull,
      );
    });

    test('dispatchSpeechPush / SpeechPushFeed 只回调可识别事件', () {
      final kinds = <String>[];
      void handler(SpeechPushEvent event) => kinds.add(event.kind);
      dispatchSpeechPush(<String, dynamic>{
        'kind': 'speech-preparing',
        'requestId': 'r1',
        'providerId': 'p1',
      }, handler);
      dispatchSpeechPush(<String, dynamic>{'kind': 'unknown'}, handler);
      final feed = SpeechPushFeed(handler);
      feed.onSpeechPush(<String, dynamic>{
        'kind': 'speech-transcript',
        'data': <String, dynamic>{'requestId': 'r2', 'text': 'ok'},
      });
      expect(kinds, <String>['speech-preparing', 'speech-transcript']);
    });
  });

  group('语音应答往返', () {
    test('SpeechSubscribeReply', () {
      const reply = SpeechSubscribeReply(requestId: 'r1');
      expect(reply.toJson(), <String, dynamic>{'requestId': 'r1'});
      expect(SpeechSubscribeReply.fromJson(reply.toJson()).requestId, 'r1');
    });

    test('SpeechIdReply', () {
      const reply = SpeechIdReply(requestId: 'r2');
      expect(SpeechIdReply.fromJson(reply.toJson()).requestId, 'r2');
      expect(SpeechIdReply.fromJson(const <String, dynamic>{}).requestId, '');
    });

    test('SpeechPreparationCancelled', () {
      const reply = SpeechPreparationCancelled(
        requestId: 'r3',
        providerId: 'p1',
      );
      final back = SpeechPreparationCancelled.fromJson(reply.toJson());
      expect(back.requestId, 'r3');
      expect(back.providerId, 'p1');
    });

    test('SpeechSelection（可空字段缺席不写回）', () {
      const selection = SpeechSelection(providerId: 'p1', language: 'zh');
      expect(
        SpeechSelection.fromJson(selection.toJson()).toJson(),
        selection.toJson(),
      );
      expect(const SpeechSelection().toJson(), const <String, dynamic>{});
    });

    test('SpeechStateEvent 往返', () {
      final event = SpeechStateEvent(
        requestId: 'r1',
        providers: const <SpeechProvider>[
          SpeechProvider(
            id: 'p1',
            name: 'Provider 1',
            languages: <String>['zh'],
            location: 'https://example.com/p1',
          ),
        ],
        selection: const SpeechSelection(providerId: 'p1', language: 'zh'),
        maxAudioBytes: 64000,
        maxDurationSeconds: 60,
      );
      final back = SpeechStateEvent.fromJson(event.toJson());
      expect(back.kind, 'speech-state');
      expect(back.requestId, 'r1');
      expect(back.providers.single.name, 'Provider 1');
      expect(back.providers.single.languages, <String>['zh']);
      expect(back.selection.providerId, 'p1');
      expect(back.maxAudioBytes, 64000);
      expect(back.maxDurationSeconds, 60);
      expect(back.toJson(), event.toJson());
    });

    test('SpeechPreparingEvent 往返', () {
      const event = SpeechPreparingEvent(requestId: 'r2', providerId: 'p1');
      final back = SpeechPreparingEvent.fromJson(event.toJson());
      expect(back.requestId, 'r2');
      expect(back.providerId, 'p1');
      expect(back.kind, 'speech-preparing');
    });

    test('SpeechTranscriptEvent 往返（transcript 字段平铺进 data）', () {
      final event = SpeechTranscriptEvent(
        requestId: 'r3',
        transcript: const SpeechTranscript(
          text: '你好',
          audioSeconds: 1.5,
          inferenceSeconds: 0.25,
        ),
      );
      expect(event.toJson(), <String, dynamic>{
        'requestId': 'r3',
        'text': '你好',
        'audioSeconds': 1.5,
        'inferenceSeconds': 0.25,
      });
      final back = SpeechTranscriptEvent.fromJson(event.toJson());
      expect(back.requestId, 'r3');
      expect(back.transcript.text, '你好');
      expect(back.transcript.audioSeconds, 1.5);
      expect(back.transcript.inferenceSeconds, 0.25);
      expect(back.kind, 'speech-transcript');
    });
  });

  group('schedule 应答两态', () {
    test('ScheduleCatalogReply 往返；缺 requestId 不写回', () {
      final reply = ScheduleCatalogReply.fromJson(<String, dynamic>{
        'items': <dynamic>[_taskJson(), 'garbage'],
        'requestId': 'r1',
      });
      expect(reply.items, hasLength(1));
      expect(reply.items.single.id, 't1');
      expect(reply.requestId, 'r1');
      final back = ScheduleCatalogReply.fromJson(reply.toJson());
      expect(back.toJson(), reply.toJson());
      expect(back.items.single.title, '每日摘要');

      final bare = ScheduleCatalogReply.fromJson(<String, dynamic>{
        'items': <dynamic>[],
      });
      expect(bare.items, isEmpty);
      expect(bare.requestId, isNull);
      expect(bare.toJson().containsKey('requestId'), isFalse);
    });

    test('SchedulePagedReply（宿主分页）往返', () {
      final reply = SchedulePagedReply.fromJson(<String, dynamic>{
        'items': <dynamic>[_taskJson()],
        'shown': 1,
        'total': 3,
        'limit': 100,
        'offset': 0,
      });
      expect(reply.items, hasLength(1));
      expect(reply.shown, 1);
      expect(reply.total, 3);
      expect(reply.limit, 100);
      expect(reply.offset, 0);
      final back = SchedulePagedReply.fromJson(reply.toJson());
      expect(back.toJson(), reply.toJson());
      expect(SchedulePagedReply.fromJson(const <String, dynamic>{}).limit, 100);
    });

    test('ScheduleSessionReply（单会话）往返', () {
      final reply = ScheduleSessionReply.fromJson(<String, dynamic>{
        'items': <dynamic>[_taskJson()],
        'sessionId': 's1',
      });
      expect(reply.items, hasLength(1));
      expect(reply.sessionId, 's1');
      final back = ScheduleSessionReply.fromJson(reply.toJson());
      expect(back.toJson(), reply.toJson());
    });

    test('ScheduleUpdatedReply（updated:true 带 record）往返', () {
      final reply = ScheduleUpdatedReply.fromJson(<String, dynamic>{
        'id': 't1',
        'updated': true,
        'record': _taskJson(),
      });
      expect(reply.id, 't1');
      expect(reply.record.id, 't1');
      expect(reply.record.ruleLabel, '每天 09:00 (Asia/Shanghai)');
      expect(reply.toJson(), <String, dynamic>{
        'id': 't1',
        'updated': true,
        'record': _taskJson(),
      });
      final back = ScheduleUpdatedReply.fromJson(reply.toJson());
      expect(back.id, 't1');
      expect(back.record.toJson(), reply.record.toJson());
    });

    test('ScheduleNotFoundReply（updated:false + code）往返', () {
      final reply = ScheduleNotFoundReply.fromJson(<String, dynamic>{
        'id': 't1',
        'updated': false,
        'code': 'schedule_not_found',
      });
      expect(reply.id, 't1');
      expect(reply.code, 'schedule_not_found');
      expect(reply.toJson(), <String, dynamic>{
        'id': 't1',
        'updated': false,
        'code': 'schedule_not_found',
      });
      // 桥没给 code 时按契约补默认码，而不是空串。
      final defaulted = ScheduleNotFoundReply.fromJson(<String, dynamic>{
        'id': 't1',
        'updated': false,
      });
      expect(defaulted.code, 'schedule_not_found');
    });
  });

  group('schedule-list 两种口径（GatewayClient 扩展）', () {
    test('sessionId → ScheduleSessionReply，帧里不带分页参数', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'items': <dynamic>[_taskJson()],
          'sessionId': 's1',
        };
      final reply = await gw.scheduleListMode(sessionId: 's1');
      expect(reply, isA<ScheduleSessionReply>());
      expect((reply as ScheduleSessionReply).sessionId, 's1');
      expect(gw.requests.single.type, 'schedule-list');
      expect(gw.requests.single.payload, <String, dynamic>{'sessionId': 's1'});
    });

    test('active/limit/offset → SchedulePagedReply，帧里不带 sessionId', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'items': <dynamic>[_taskJson()],
          'shown': 1,
          'total': 1,
          'limit': 10,
          'offset': 20,
        };
      final reply = await gw.scheduleListMode(
        active: true,
        limit: 10,
        offset: 20,
      );
      expect(reply, isA<SchedulePagedReply>());
      final paged = reply as SchedulePagedReply;
      expect(paged.limit, 10);
      expect(paged.offset, 20);
      expect(gw.requests.single.payload, <String, dynamic>{
        'active': true,
        'limit': 10,
        'offset': 20,
      });
      expect(gw.requests.single.payload.containsKey('sessionId'), isFalse);
    });

    test('两种口径同给：本地抛逐字文案', () async {
      final gw = _FakeGateway();
      final error = await _badRequest(
        gw,
        () => gw.scheduleListMode(sessionId: 's1', active: true),
      );
      expect(error.code, 'BAD_REQUEST');
      expect(
        error.message,
        'schedule-list takes either sessionId or active/limit/offset, not both.',
      );
    });

    test('两种口径都不给：本地抛逐字文案', () async {
      final gw = _FakeGateway();
      final error = await _badRequest(gw, () => gw.scheduleListMode());
      expect(error.code, 'BAD_REQUEST');
      expect(
        error.message,
        'schedule-list needs sessionId or active/limit/offset.',
      );
    });

    test('limit / offset 越界：本地抛逐字文案', () async {
      final gw = _FakeGateway();
      final low = await _badRequest(gw, () => gw.scheduleListMode(limit: 0));
      expect(low.message, 'schedule-list limit must be an integer 1..500.');
      final high = await _badRequest(gw, () => gw.scheduleListMode(limit: 501));
      expect(high.message, 'schedule-list limit must be an integer 1..500.');
      final negative = await _badRequest(
        gw,
        () => gw.scheduleListMode(offset: -1),
      );
      expect(negative.message, 'schedule-list offset must be an integer >= 0.');
    });
  });

  group('schedule-update', () {
    test('expected.id 与 id 不符：本地抛逐字文案，不发帧', () async {
      final gw = _FakeGateway();
      final error = await _badRequest(
        gw,
        () => gw.scheduleUpdate(
          sessionId: 's1',
          id: 't1',
          expected: <String, dynamic>{'id': 't2'},
        ),
      );
      expect(error.code, 'BAD_REQUEST');
      expect(
        error.message,
        'schedule-update requires the complete expected record with a matching id.',
      );
    });

    test('updated:true → ScheduleUpdatedReply，帧字段完整透传', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'id': 't1',
          'updated': true,
          'record': _taskJson(),
        };
      final reply = await gw.scheduleUpdate(
        sessionId: 's1',
        id: 't1',
        expected: <String, dynamic>{'id': 't1', 'title': '旧标题'},
        title: '新标题',
        change: <String, dynamic>{'kind': 'daily', 'time': '10:00'},
      );
      expect(reply, isA<ScheduleUpdatedReply>());
      expect((reply as ScheduleUpdatedReply).record.id, 't1');
      expect(gw.requests.single.payload, <String, dynamic>{
        'sessionId': 's1',
        'id': 't1',
        'expected': <String, dynamic>{'id': 't1', 'title': '旧标题'},
        'title': '新标题',
        'change': <String, dynamic>{'kind': 'daily', 'time': '10:00'},
      });
      // prompt 没给就不该出现在帧里。
      expect(gw.requests.single.payload.containsKey('prompt'), isFalse);
    });

    test('updated:false → ScheduleNotFoundReply（code 原样带回）', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'id': 't1',
          'updated': false,
          'code': 'schedule_not_found',
        };
      final reply = await gw.scheduleUpdate(
        sessionId: 's1',
        id: 't1',
        expected: <String, dynamic>{'id': 't1'},
      );
      expect(reply, isA<ScheduleNotFoundReply>());
      expect((reply as ScheduleNotFoundReply).code, 'schedule_not_found');
    });
  });

  group('ScheduleEnvelope 不静默解包', () {
    test('ok:true 保留 value 原样', () {
      final envelope = parseScheduleEnvelope<Object?>(<String, dynamic>{
        'ok': true,
        'value': <String, dynamic>{'deleted': 2},
      }, (value) => value);
      expect(envelope, isA<ScheduleOk<Object?>>());
      expect((envelope as ScheduleOk<Object?>).value, <String, dynamic>{
        'deleted': 2,
      });
    });

    test('ok:false 能拿到 code / message', () {
      final envelope = parseScheduleEnvelope<Object?>(<String, dynamic>{
        'ok': false,
        'error': <String, dynamic>{
          'code': 'schedule_not_found',
          'message': '任务不存在或已被删除',
        },
      }, (value) => value);
      expect(envelope, isA<ScheduleError<Object?>>());
      final error = envelope as ScheduleError<Object?>;
      expect(error.code, 'schedule_not_found');
      expect(error.message, '任务不存在或已被删除');
    });

    test('parseValue 决定 value 形状（泛型不丢）', () {
      final envelope = parseScheduleEnvelope<int>(<String, dynamic>{
        'ok': true,
        'value': 3,
      }, (value) => value! as int);
      expect((envelope as ScheduleOk<int>).value, 3);
    });

    test('schedule-delete-inactive：confirm 缺省本地抛逐字文案', () async {
      final gw = _FakeGateway();
      final error = await _badRequest(gw, () => gw.scheduleDeleteInactive());
      expect(error.code, 'BAD_REQUEST');
      // 注意：源码 `speech_subscribe.dart:453` 的文案是 `requires confirm`，
      // 任务书写的是 `requires: confirm`（多一个冒号）；按「以源码为准」钉这版。
      expect(error.message, 'schedule-delete-inactive requires confirm: true.');
    });

    test('schedule-delete-inactive：confirm:true 透传并发帧', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{'deleted': 2},
        };
      final envelope = await gw.scheduleDeleteInactive(confirm: true);
      expect(envelope, isA<ScheduleOk<Object?>>());
      expect((envelope as ScheduleOk<Object?>).value, <String, dynamic>{
        'deleted': 2,
      });
      expect(gw.requests.single.type, 'schedule-delete-inactive');
      expect(gw.requests.single.payload, <String, dynamic>{'confirm': true});
    });

    test('schedule-delete-inactive：error 信封原样交给调用方', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'ok': false,
          'error': <String, dynamic>{
            'code': 'schedule/invalid',
            'message': 'confirm 参数不合法',
          },
        };
      final envelope = await gw.scheduleDeleteInactive(confirm: true);
      expect(envelope, isA<ScheduleError<Object?>>());
      final error = envelope as ScheduleError<Object?>;
      expect(error.code, 'schedule/invalid');
      expect(error.message, 'confirm 参数不合法');
    });
  });
}
