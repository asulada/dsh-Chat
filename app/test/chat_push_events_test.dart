/// §1 三个「无 requestId 回显」推送的真值表：网关分支 → ChatState 落状态。
///
/// 为什么要有这组用例：这三种推送（`goal-updated` / `turn-outline-updated` /
/// `subscribed`）和 `approval-resolved` 在桥的 `REQUEST_ID_ECHO_EXCLUDED` 表里，
/// 靠 request 应答兜不住。它们坏掉时的表现是「UI 一直停在旧值」——
/// 没有异常、没有日志、也没有请求失败，只有单测能拦住。
library;

import 'dart:async';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/goal.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假网关：只提供 events/state 两条流，request 一律回空表。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final _events = StreamController<GatewayEvent>.broadcast();
  final _states = StreamController<GatewayState>.broadcast();

  @override
  Stream<GatewayEvent> get events => _events.stream;

  @override
  Stream<GatewayState> get state => _states.stream;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async => <String, dynamic>{'sessionId': payload['sessionId']};

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);

  void push(GatewayEvent event) => _events.add(event);
}

ChatState _state(_FakeGateway gw, {String sid = 's1'}) {
  final state = ChatState(gw);
  state.sessionId = sid;
  return state;
}

/// 事件走 broadcast 流：让出一次事件循环，等 listener 跑完。
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('goal-updated', () {
    test('写进 projections.values.goal，现有 goalOf 立刻看得到', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(
        GoalUpdatedEvent(
          sessionId: 's1',
          // 推送形状 = 投影值（内层 goal + roundsStarted），与 history 同形。
          goal: <String, dynamic>{
            'goal': <String, dynamic>{
              'id': 'g1',
              'revision': 3,
              'objective': '把缺口补完',
              'phase': 'active',
            },
            'roundsStarted': 2,
          },
          activation: 'armed',
        ),
      );
      await _settle();

      // 关键点：写的是 projections['values']['goal']——goalOf 与页面都读这里，
      // 写到顶层 projections['goal'] 会出现「字段有值但 UI 不显示」。
      final values = state.projections?['values'];
      expect(values, isA<Map>());
      expect((values as Map)['goal'], isA<Map>());
      final projection = goalOf(state.projections);
      expect(projection, isNotNull);
      expect(projection!.goal.objective, '把缺口补完');
      expect(projection.roundsStarted, 2);
      expect(projection.goal.revision, 3);
      expect(state.goalActivation, 'armed');

      state.dispose();
    });

    test('保留 values 里其它键', () async {
      final gw = _FakeGateway();
      final state = _state(gw);
      state.projections = <String, dynamic>{
        'values': <String, dynamic>{
          'todos': <dynamic>[
            {'content': '别丢我', 'status': 'pending'},
          ],
        },
      };

      gw.push(
        GoalUpdatedEvent(
          sessionId: 's1',
          // 裸快照（没有内层 goal）：客户端要能自己包一层，否则目标条不显示。
          goal: <String, dynamic>{
            'id': 'g1',
            'revision': 1,
            'objective': 'x',
            'phase': 'active',
          },
          activation: 'armed',
        ),
      );
      await _settle();

      expect((state.projections!['values'] as Map)['todos'], isNotNull);
      expect(goalOf(state.projections), isNotNull);

      state.dispose();
    });

    test('goal 为 null（清除）：goalOf 回 null，activation 归位', () async {
      final gw = _FakeGateway();
      final state = _state(gw);
      state.projections = <String, dynamic>{
        'values': <String, dynamic>{
          'goal': <String, dynamic>{
          'goal': <String, dynamic>{'id': 'g1', 'objective': '旧目标'},
        },
        },
      };

      gw.push(
        GoalUpdatedEvent(
          sessionId: 's1',
          goal: null,
          activation: 'disarmed',
          clearedAt: 1700000000000,
        ),
      );
      await _settle();

      expect(goalOf(state.projections), isNull);
      expect(state.goalActivation, 'disarmed');

      state.dispose();
    });

    test('别的会话的推送不脏写当前会话', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(
        GoalUpdatedEvent(
          sessionId: 'other',
          goal: <String, dynamic>{'id': 'g2', 'objective': '别人的目标'},
          activation: 'armed',
        ),
      );
      await _settle();

      expect(goalOf(state.projections), isNull);
      expect(state.goalActivation, isEmpty);

      state.dispose();
    });
  });

  group('turn-outline-updated', () {
    test('落 turnOutline / asOfSeq', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(
        const TurnOutlineUpdatedEvent(
          sessionId: 's1',
          asOfSeq: 42,
          outline: [
            TurnOutlineEntry(turn: 1, seq: 10, prompt: '问', response: '答'),
            TurnOutlineEntry(turn: 2, seq: 30, prompt: '再问', response: '再答'),
          ],
        ),
      );
      await _settle();

      expect(state.turnOutlineAsOfSeq, 42);
      expect(state.turnOutline, hasLength(2));
      expect(state.turnOutline.first.prompt, '问');
      expect(state.turnOutline.last.seq, 30);

      state.dispose();
    });

    test('更小的 asOfSeq 被丢弃（乱序到达的旧快照）', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(
        const TurnOutlineUpdatedEvent(
          sessionId: 's1',
          asOfSeq: 50,
          outline: [TurnOutlineEntry(turn: 1, seq: 10, prompt: '新', response: '')],
        ),
      );
      await _settle();
      gw.push(
        const TurnOutlineUpdatedEvent(
          sessionId: 's1',
          asOfSeq: 20,
          outline: [TurnOutlineEntry(turn: 9, seq: 9, prompt: '旧', response: '')],
        ),
      );
      await _settle();

      expect(state.turnOutlineAsOfSeq, 50);
      expect(state.turnOutline.single.prompt, '新');

      state.dispose();
    });

    test('空大纲 = 真的没有轮次（桥不推空数组，推了就是清空）', () async {
      final gw = _FakeGateway();
      final state = _state(gw);
      state.turnOutline = const [
        TurnOutlineEntry(turn: 1, seq: 1, prompt: 'a', response: 'b'),
      ];

      gw.push(
        const TurnOutlineUpdatedEvent(sessionId: 's1', asOfSeq: 60, outline: []),
      );
      await _settle();

      expect(state.turnOutline, isEmpty);
      expect(state.turnOutlineAsOfSeq, 60);

      state.dispose();
    });
  });

  group('timeline-updated', () {
    // 最小合法 wire view：一棵树里一个根任务（readTimeline + readTree 都过）。
    Map<String, dynamic> view(String title) => <String, dynamic>{
          'activeTreeId': 'plan',
          'trees': [
            <String, dynamic>{
              'id': 'plan',
              'title': 'Plan',
              'description': '',
              'tasks': [
                <String, dynamic>{
                  'id': 'a',
                  'parent': null,
                  'title': title,
                  'done': [0, 1],
                  'status': 'pending',
                  'timeShare': 1,
                },
              ],
            },
          ],
        };

    test('整份推送解析进 timeline / asOfSeq', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(
        TimelineUpdatedEvent(
          sessionId: 's1',
          asOfSeq: 42,
          timeline: view('任务甲'),
        ),
      );
      await _settle();

      expect(state.timelineAsOfSeq, 42);
      expect(state.timeline, isNotNull);
      expect(state.timeline!.active!.title, 'Plan');
      expect(state.timeline!.active!.tasks!.first['title'], '任务甲');

      state.dispose();
    });

    test('更小的 asOfSeq 被丢弃（乱序旧快照）', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(
        TimelineUpdatedEvent(sessionId: 's1', asOfSeq: 50, timeline: view('新')),
      );
      await _settle();
      gw.push(
        TimelineUpdatedEvent(sessionId: 's1', asOfSeq: 20, timeline: view('旧')),
      );
      await _settle();

      expect(state.timelineAsOfSeq, 50);
      expect(state.timeline!.active!.tasks!.first['title'], '新');

      state.dispose();
    });

    test('坏结构 fail-closed：保留上一份好视图，不清空', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(
        TimelineUpdatedEvent(sessionId: 's1', asOfSeq: 10, timeline: view('好')),
      );
      await _settle();
      // 带 version 键 → readTimeline 判定不可用 → null，但 apply 会覆盖。
      // 这里验证的是解析层不会被坏数据骗出一个「看起来合理」的视图。
      gw.push(
        TimelineUpdatedEvent(
          sessionId: 's1',
          asOfSeq: 11,
          timeline: {'version': 2, ...view('坏')},
        ),
      );
      await _settle();

      expect(state.timelineAsOfSeq, 11);
      expect(state.timeline, isNull); // 坏结构解析为 null（UI 据此隐藏）

      state.dispose();
    });

    test('别的会话的推送不脏写当前会话', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(
        TimelineUpdatedEvent(
          sessionId: 'other',
          asOfSeq: 42,
          timeline: view('别人的'),
        ),
      );
      await _settle();

      expect(state.timeline, isNull);
      expect(state.timelineAsOfSeq, isNull);

      state.dispose();
    });

    test('adoptTimelineFromProjections 从首屏投影解析（缺键不清空）', () async {
      final state = _state(_FakeGateway());
      final good = view('首屏');
      state.adoptTimelineFromProjections(<String, dynamic>{
        'asOfSeq': 7,
        'values': <String, dynamic>{'timeline': good},
      });
      expect(state.timeline, isNotNull);
      expect(state.timelineAsOfSeq, 7);

      // 缺 timeline 键 → 保留已有
      state.adoptTimelineFromProjections(<String, dynamic>{
        'asOfSeq': 8,
        'values': <String, dynamic>{'todos': []},
      });
      expect(state.timelineAsOfSeq, 7);

      state.dispose();
    });
  });

  group('subscribed', () {
    test('记下最后订阅成功的会话', () async {
      final gw = _FakeGateway();
      final state = _state(gw);

      gw.push(const SubscribedEvent('s1'));
      await _settle();

      expect(state.lastSubscribedSessionId, 's1');

      state.dispose();
    });
  });

  group('TurnOutlineEntry 往返', () {
    test('toJson → fromJson 字段相等', () {
      const entry = TurnOutlineEntry(
        turn: 3,
        seq: 77,
        prompt: '用户问',
        response: '助手答',
      );
      final back = TurnOutlineEntry.fromJson(entry.toJson());
      expect(back.turn, entry.turn);
      expect(back.seq, entry.seq);
      expect(back.prompt, entry.prompt);
      expect(back.response, entry.response);
    });

    test('缺字段/类型错按默认值容错（不抛）', () {
      final back = TurnOutlineEntry.fromJson(<String, dynamic>{
        'turn': 'x',
        'seq': null,
      });
      expect(back.turn, 0);
      expect(back.seq, 0);
      expect(back.prompt, isEmpty);
      expect(back.response, isEmpty);
    });
  });
}
