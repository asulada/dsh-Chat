/// 「选历史会话发一条，抽屉里的顺序」回归用例（2026-12-07 真机）。
///
/// 病根不在排序，在**时间戳从哪来**：抽屉只认 `DshSession.updatedAt`
/// （`ui/session_groups.dart` 的 `_compareRows`），而桥的会话清单是 3 秒缓存、
/// 发消息不触发失效（bridge `src/host/chat/session-cache.ts:34`），
/// 客户端原先又只在「打开抽屉 / 建会话 / 重连」时重拉，于是发完消息这一行要等
/// 一会儿才挪到最上面。口径：发出即本地顶到 now，过了缓存窗口再对齐真值。
library;

import 'dart:async';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/session_groups.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final _events = StreamController<GatewayEvent>.broadcast();
  final _states = StreamController<GatewayState>.broadcast();
  final List<String> requests = [];

  /// 服务端视角：`b` 是一条久未更新的历史会话，`a` 是最新的。
  List<Map<String, dynamic>> sessionsReply = [
    {'id': 'a', 'rootId': 'r1', 'updatedAt': 2000, 'running': false, 'blank': false},
    {'id': 'b', 'rootId': 'r1', 'updatedAt': 1000, 'running': false, 'blank': false},
  ];

  @override
  Stream<GatewayEvent> get events => _events.stream;

  @override
  Stream<GatewayState> get state => _states.stream;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add(type);
    switch (type) {
      case 'sessions':
        return <String, dynamic>{'sessions': sessionsReply};
      case 'message':
        return <String, dynamic>{'sessionId': payload['sessionId']};
      default:
        return <String, dynamic>{};
    }
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);
}

void main() {
  test('历史会话发一条消息：立刻挪到列表最上面（不等服务端清单）', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    await state.loadSessions();
    expect(state.sessions.map((s) => s.id).toList(), ['a', 'b']);
    expect(groupSessionsByRoot(state.sessions).first.rows.first.session.id, 'a');

    state.sessionId = 'b';
    await state.send('再问一句');

    // 本机这份清单已经变了：b 的时间戳是「现在」而不是服务端的 1000。
    // 清单本身保持服务端给的顺序（原始帧照抄），排序在抽屉那一层做。
    final touched = state.sessions.firstWhere((s) => s.id == 'b');
    expect(
      touched.updatedAt,
      greaterThan(DateTime.now().millisecondsSinceEpoch - 60000),
    );
    // 抽屉的分组入口看到的也是新的顺序（排序逻辑没被绕过）。
    expect(groupSessionsByRoot(state.sessions).first.rows.first.session.id, 'b');

    // 发送当下**不**重拉清单：桥那份还是缓存里的旧快照，拉了反而把行挪回去。
    expect(gw.requests.where((t) => t == 'sessions').length, 1);

    state.dispose();
    gw.dispose();
  });

  test('服务端真值回来以后，本地时间戳换成服务端认的那个', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    await state.loadSessions();
    state.sessionId = 'b';
    await state.send('再问一句');

    // 模拟缓存窗口过去后服务端也认了这条会话（内核把 updatedAt 顶到 9000）。
    gw.sessionsReply = [
      {'id': 'b', 'rootId': 'r1', 'updatedAt': 9000, 'running': false, 'blank': false},
      {'id': 'a', 'rootId': 'r1', 'updatedAt': 2000, 'running': false, 'blank': false},
    ];
    await state.loadSessions();
    expect(state.sessions.first.id, 'b');
    expect(state.sessions.first.updatedAt, 9000);

    state.dispose();
    gw.dispose();
  });
}
