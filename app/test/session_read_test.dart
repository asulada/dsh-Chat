/// 会话已读/未读帧 `session-read-v1` 单测。
///
/// 事实来源：dsh-remote-bridge 能力位 `session-read-v1`（接内核 0.3.0
/// `sessionStatus`）。`SessionReadState` 由桥原样透传，字段名不可重命名；
/// 未读语义 `manualUnread || completedTurn > readTurn`。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/session_read.dart';
import 'package:flutter_test/flutter_test.dart';

SessionReadState _state({
  String sessionId = 's1',
  int completedTurn = 3,
  int readTurn = 1,
  bool manualUnread = false,
  bool failed = false,
}) => SessionReadState(
  sessionId: sessionId,
  completedTurn: completedTurn,
  readTurn: readTurn,
  manualUnread: manualUnread,
  failed: failed,
);

void main() {
  group('SessionReadState', () {
    test('JSON round-trip 字段不丢不变', () {
      final src = _state(failed: true, manualUnread: true);
      final back = SessionReadState.fromJson(src.toJson());
      expect(back, isNotNull);
      expect(back!.sessionId, src.sessionId);
      expect(back.completedTurn, src.completedTurn);
      expect(back.readTurn, src.readTurn);
      expect(back.manualUnread, isTrue);
      expect(back.failed, isTrue);
      expect(back.toJson(), src.toJson());
    });

    test('isUnread：manualUnread=true 即使已读完也算未读', () {
      expect(
        _state(completedTurn: 2, readTurn: 2, manualUnread: true).isUnread,
        isTrue,
      );
    });

    test('isUnread：completedTurn > readTurn 未读', () {
      expect(_state(completedTurn: 3, readTurn: 2).isUnread, isTrue);
    });

    test('isUnread：读完且未手动标记则已读', () {
      expect(_state(completedTurn: 2, readTurn: 2).isUnread, isFalse);
      expect(_state(completedTurn: 1, readTurn: 3).isUnread, isFalse);
    });

    test('字段缺省按「已读」兜底，不抛', () {
      final s = SessionReadState.fromJson({'sessionId': 'x'});
      expect(s, isNotNull);
      expect(s!.completedTurn, 0);
      expect(s.readTurn, 0);
      expect(s.failed, isFalse);
      expect(s.manualUnread, isFalse);
      expect(s.isUnread, isFalse);
    });

    test('sessionId 缺失/空串回 null', () {
      expect(SessionReadState.fromJson({'completedTurn': 1}), isNull);
      expect(SessionReadState.fromJson({'sessionId': ''}), isNull);
      expect(SessionReadState.fromJson({'sessionId': 7}), isNull);
    });
  });

  _dispatchTests();

  group('SessionReadFrame.fromData', () {
    test('baseline 解析为整体列表，坏条目跳过', () {
      final frame = SessionReadFrame.fromData({
        'type': 'baseline',
        'items': [
          _state(sessionId: 'a').toJson(),
          {'sessionId': ''}, // 坏条目
          {'noSession': true},
          _state(sessionId: 'b', completedTurn: 5, readTurn: 5).toJson(),
        ],
      });
      expect(frame, isA<SessionReadBaseline>());
      final items = (frame as SessionReadBaseline).items;
      expect(items.map((e) => e.sessionId), ['a', 'b']);
      expect(items.first.isUnread, isTrue);
      expect(items.last.isUnread, isFalse);
    });

    test('changed 解析为单条', () {
      final frame = SessionReadFrame.fromData({
        'type': 'changed',
        'state': _state(sessionId: 'c', readTurn: 3).toJson(),
      });
      expect(frame, isA<SessionReadChanged>());
      final state = (frame as SessionReadChanged).state;
      expect(state.sessionId, 'c');
      expect(state.isUnread, isFalse);
    });

    test('end（无 type、只带 reason）解析为流结束', () {
      final frame = SessionReadFrame.fromData({
        'reason': 'unavailable',
        'code': 'NO_SERVICE',
        'message': 'no sessionStatus',
      });
      expect(frame, isA<SessionReadEnded>());
      final end = frame as SessionReadEnded;
      expect(end.reason, 'unavailable');
      expect(end.code, 'NO_SERVICE');
      expect(end.message, 'no sessionStatus');
      expect(end.isUnavailable, isTrue);
      expect(end.isClosed, isFalse);
    });

    test('closed 可重订阅', () {
      final end = SessionReadFrame.fromData({'reason': 'closed'});
      expect(end, isA<SessionReadEnded>());
      expect((end as SessionReadEnded).isClosed, isTrue);
    });

    test('非法形状一律回 null，不抛', () {
      expect(SessionReadFrame.fromData({}), isNull);
      expect(SessionReadFrame.fromData({'type': 'baseline'}), isNull);
      expect(
        SessionReadFrame.fromData({'type': 'baseline', 'items': 'x'}),
        isNull,
      );
      expect(SessionReadFrame.fromData({'type': 'changed'}), isNull);
      expect(
        SessionReadFrame.fromData({'type': 'changed', 'state': []}),
        isNull,
      );
      expect(
        SessionReadFrame.fromData({
          'type': 'changed',
          'state': {'sessionId': ''},
        }),
        isNull,
      );
      expect(SessionReadFrame.fromData({'type': 'unknown'}), isNull);
      expect(SessionReadFrame.fromData({'reason': ''}), isNull);
      expect(SessionReadFrame.fromData({'reason': 1}), isNull);
    });
  });
}

/// 不连网的网关：只为验证 `_onFrame` 的分派与旁路流。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');
}

void _dispatchTests() {
  test('gateway：session-read baseline 进旁路流（不带 requestId 也不丢）', () async {
    final gw = _FakeGateway();
    final frames = <SessionReadFrame>[];
    final sub = gw.sessionReadFrames.listen(frames.add);
    gw.debugIngestFrame({
      'kind': 'session-read',
      'data': {
        'type': 'baseline',
        'items': [
          _state(sessionId: 'a').toJson(),
          _state(sessionId: 'b', completedTurn: 2, readTurn: 2).toJson(),
        ],
      },
    });
    await Future<void>.delayed(Duration.zero);
    expect(frames, hasLength(1));
    final baseline = frames.single as SessionReadBaseline;
    expect(baseline.items.map((e) => e.isUnread), [true, false]);
    await sub.cancel();
    gw.dispose();
  });

  test('gateway：changed 与 end 各自成帧', () async {
    final gw = _FakeGateway();
    final frames = <SessionReadFrame>[];
    final sub = gw.sessionReadFrames.listen(frames.add);
    gw.debugIngestFrame({
      'kind': 'session-read',
      'data': {'type': 'changed', 'state': _state(sessionId: 'c').toJson()},
    });
    gw.debugIngestFrame({
      'kind': 'session-read-end',
      'data': {'reason': 'closed'},
    });
    await Future<void>.delayed(Duration.zero);
    expect(frames, hasLength(2));
    expect(frames[0], isA<SessionReadChanged>());
    expect((frames[1] as SessionReadEnded).isClosed, isTrue);
    await sub.cancel();
    gw.dispose();
  });

  group('latestTurnOf（已读标记的轮次来源）', () {
    test('user/message 没有 turn，不能当成轮次来源', () {
      // 真机形状（2026-12-13，内核 0.3.0-rc.1）：user/message 的 data 里没有 turn。
      // 早先按这里取轮次的写法恒为 null，session-read-mark 一帧都没发出去。
      final events = <Map<String, dynamic>>[
        {
          'type': 'user/message',
          'seq': 8,
          'data': {
            'role': 'user',
            'id': 'vision-router-projection-stable-v2-x',
            'source': {'kind': 'plugin:dsh-vision-router'},
            'content': [
              {'type': 'text', 'text': '[DVR image-history format: stable-v2]'},
            ],
          },
        },
      ];
      expect(latestTurnOf(events), isNull);
    });

    test('取 turn/start 的 data.turn', () {
      final events = <Map<String, dynamic>>[
        {
          'type': 'turn/start',
          'seq': 4,
          'data': {'turn': 1},
        },
      ];
      expect(latestTurnOf(events), 1);
    });

    test('多轮取最后一个 turn/*', () {
      final events = <Map<String, dynamic>>[
        {
          'type': 'turn/start',
          'data': {'turn': 1},
        },
        {
          'type': 'turn/end',
          'data': {'turn': 1},
        },
        {
          'type': 'turn/start',
          'data': {'turn': 2},
        },
      ];
      expect(latestTurnOf(events), 2);
    });

    test('data 不是 Map 时跳过，不抛异常', () {
      final events = <Map<String, dynamic>>[
        {'type': 'weird', 'data': 'oops'},
        {
          'type': 'turn/end',
          'data': {'turn': 3},
        },
      ];
      expect(latestTurnOf(events), 3);
    });

    test('空列表返回 null', () {
      expect(latestTurnOf(const []), isNull);
    });
  });
}
