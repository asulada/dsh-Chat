// 「committed 后正文被收回」的回归单测（真机 2026-12-01 反馈）。
//
// 症状：一轮里内核提交多条 assistant 消息，中途那条也可能带正文；客户端
// 收到 committed 当帧就 clearStreamText()，而接替它的 reloadHistory 还要
// 一次网络往返——正文先上屏、随即消失，等历史回来才重新出现。
// 新增语义：committed 只「攥住」已落库的前缀，历史到屏（且真含该正文）后
// 才摘掉前缀；重拉失败或历史里没有它时保留，宁可重复也不凭空消失。
import 'dart:async';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final _events = StreamController<GatewayEvent>.broadcast();
  final _states = StreamController<GatewayState>.broadcast();

  /// 下一次 history 请求的回执；测试里按需替换（模拟晚到 / 缺正文）。
  Map<String, dynamic> historyReply = {'events': <dynamic>[], 'hasMore': false};
  bool historyFails = false;

  @override
  Stream<GatewayEvent> get events => _events.stream;

  @override
  Stream<GatewayState> get state => _states.stream;

  @override
  bool sendRawFrame(Map<String, dynamic> frame) => true;

  // history 走 requestWithTimeout（隧道放宽到 90s），覆写这个才有用。
  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) async {
    if (type != 'history') return <String, dynamic>{};
    if (historyFails) {
      throw RequestException(
        'SESSION_NOT_FOUND',
        'The session is not visible to this device.',
        statusCode: 404,
      );
    }
    return historyReply;
  }

  void push(GatewayEvent e) => _events.add(e);
}

/// 构造一条 assistant/message 历史事件（history 页的原始形状）。
Map<String, dynamic> _assistantEvent(int seq, String text) => {
  'type': 'assistant/message',
  'seq': seq,
  'time': 1796054111116 + seq,
  'data': {
    'turn': 1,
    'step': seq,
    'message': {
      'role': 'assistant',
      'content': [
        {'type': 'text', 'text': text},
      ],
    },
  },
};

Map<String, dynamic> _userEvent(int seq, String text) => {
  'type': 'user/message',
  'seq': seq,
  'time': 1796054111116 + seq,
  'data': {
    'turn': 1,
    'step': 0,
    'message': {
      'role': 'user',
      'content': [
        {'type': 'text', 'text': text},
      ],
      'source': {'kind': 'user'},
    },
  },
};

void main() {
  test('中途 committed 不清正文：历史没到之前流式正文仍在屏上', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '脚本 top_words.py 已经在工作区里，我先核对代码';

    // 内核中途提交（带正文），历史这次还没回来（空页 = 往返未到）。
    gw.push(
      CommittedEvent(
        const MessageCommitted(
          sessionId: 's1',
          role: 'assistant',
          seq: 33,
          turn: 1,
          step: 3,
          hasReplyContent: true,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    // 旧行为会在这里变成空串 → 正文「被收回」。
    expect(state.streamText, contains('我先核对代码'));

    state.dispose();
    gw.dispose();
  });

  test('历史到屏且含该正文后，流式前缀被摘掉（不重复显示）', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '前半段正文';

    gw.historyReply = {
      'events': [_userEvent(10, '问题'), _assistantEvent(33, '前半段正文')],
      'hasMore': false,
    };
    gw.push(
      CommittedEvent(
        const MessageCommitted(
          sessionId: 's1',
          role: 'assistant',
          seq: 33,
          turn: 1,
          step: 3,
          hasReplyContent: true,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(state.streamText, isEmpty, reason: '历史已接住，前缀不该再重复渲染');

    state.dispose();
    gw.dispose();
  });

  test('committed 后又来新 delta：前缀摘掉、后续正文留下', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '前半段';

    state.holdStreamText(33);
    // 内核续写的下一段正文。
    gw.push(
      DeltaEvent(
        const MessageDelta(
          sessionId: 's1',
          turn: 1,
          step: 4,
          index: 0,
          kind: 'text',
          text: '后半段',
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(state.streamText, '前半段后半段');

    gw.historyReply = {
      'events': [_userEvent(10, '问题'), _assistantEvent(33, '前半段')],
      'hasMore': false,
    };
    await state.reloadHistory();
    await Future<void>.delayed(Duration.zero);

    expect(state.streamText, '后半段', reason: '已落库的前缀摘掉，续写的正文保留');

    state.dispose();
    gw.dispose();
  });

  test('重拉失败（会话不可见 404）时正文保留，不被清空', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '脚本可以正常运行，结果也已经出来了。';

    gw.historyFails = true;
    gw.push(
      CommittedEvent(
        const MessageCommitted(
          sessionId: 's1',
          role: 'assistant',
          seq: 40,
          turn: 1,
          step: 4,
          hasReplyContent: true,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(state.streamText, isNotEmpty, reason: '拉不到历史就更不能把正文弄丢');
    expect(state.lastError, contains('加载历史失败'));

    state.dispose();
    gw.dispose();
  });

  test('轮结束且历史没接住时，正文固化成消息而不是消失', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '脚本可以正常运行，结果也已经出来了。';

    // committed 到达（历史这次拿不到），随后 turn/end 收尾。
    gw.push(
      CommittedEvent(
        const MessageCommitted(
          sessionId: 's1',
          role: 'assistant',
          seq: 40,
          turn: 1,
          step: 4,
          hasReplyContent: true,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    gw.push(TurnEndedEvent('s1', 'completed'));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(state.streaming, isFalse);
    expect(state.streamText, isEmpty, reason: '流式缓冲已清，正文转成消息');
    final reply = state.messages.where(
      (m) => m.role == 'assistant' && m.text.contains('结果也已经出来了'),
    );
    expect(reply, hasLength(1), reason: '正文不能因为收尾而消失');
    expect(reply.first.seq, 40, reason: '沿用已 committed 的 seq，历史回来时按 seq 替换');

    state.dispose();
    gw.dispose();
  });

  test('历史里只有更晚的正文（本条被裁掉）时，攥着的正文不摘', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '中途那条正文';

    // 这次重拉回来的是同一轮里**更晚**的一条（seq 40），seq 33 被裁剪掉了。
    gw.historyReply = {
      'events': [_userEvent(10, '问题'), _assistantEvent(40, '最终回答')],
      'hasMore': false,
    };
    gw.push(
      CommittedEvent(
        const MessageCommitted(
          sessionId: 's1',
          role: 'assistant',
          seq: 33,
          turn: 1,
          step: 3,
          hasReplyContent: true,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(
      state.streamText,
      contains('中途那条正文'),
      reason: '历史里没有 seq 33 这条，摘掉就丢内容',
    );

    state.dispose();
    gw.dispose();
  });

  test('一轮里两次带正文的 committed：历史只回后一条时前一段不被摘掉', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;

    // 第一段（seq33）：committed 时正文已到「我先核对代码」。
    state.streamText = '我先核对代码';
    state.holdStreamText(33);
    // 工具跑完，内核提交最终回答（seq40）：又一个 hold。
    state.streamText = '我先核对代码结果如下';
    state.holdStreamText(40);

    // 这次重拉只回了 seq40（seq33 被裁剪 / 只拿到最后一页）。
    gw.historyReply = {
      'events': [_userEvent(10, '问题'), _assistantEvent(40, '结果如下')],
      'hasMore': false,
    };
    await state.reloadHistory();
    await Future<void>.delayed(Duration.zero);

    expect(
      state.streamText,
      contains('我先核对代码'),
      reason: 'seq33 没被历史接住，它在屏上的正文不能跟着 seq40 一起摘掉',
    );

    state.dispose();
    gw.dispose();
  });

  test('一轮里两次带正文、历史都接住：两段前缀都摘掉，只留续写的尾巴', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '第一段';
    state.holdStreamText(33);
    state.streamText = '第一段第二段';
    state.holdStreamText(40);
    state.streamText = '第一段第二段尾巴';

    gw.historyReply = {
      'events': [
        _userEvent(10, '问题'),
        _assistantEvent(33, '第一段'),
        _assistantEvent(40, '第二段'),
      ],
      'hasMore': false,
    };
    await state.reloadHistory();
    await Future<void>.delayed(Duration.zero);

    expect(state.streamText, '尾巴', reason: '两段都落库了，只留下续写部分');

    state.dispose();
    gw.dispose();
  });

  test('轮结束时两段都没被接住：按段各固化一条，不粘成一段也不丢', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '第一段正文';
    state.holdStreamText(33);
    state.streamText = '第一段正文第二段正文';
    state.holdStreamText(40);

    gw.push(TurnEndedEvent('s1', 'completed'));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final replies = state.messages
        .where((m) => m.role == 'assistant' && m.localEcho)
        .toList();
    expect(replies, hasLength(2), reason: '两段是两个 seq，各存一条');
    expect(replies[0].seq, 33);
    expect(replies[0].text, '第一段正文');
    expect(replies[1].seq, 40);
    expect(replies[1].text, '第二段正文');
    expect(state.streamText, isEmpty);

    state.dispose();
    gw.dispose();
  });

  test('历史已经接住这条正文时，收尾不产生重复消息', () async {
    final gw = _FakeGateway();
    final state = ChatState(gw);
    state.sessionId = 's1';
    state.streaming = true;
    state.streamText = '前半段正文';

    gw.historyReply = {
      'events': [_userEvent(10, '问题'), _assistantEvent(33, '前半段正文')],
      'hasMore': false,
    };
    gw.push(
      CommittedEvent(
        const MessageCommitted(
          sessionId: 's1',
          role: 'assistant',
          seq: 33,
          turn: 1,
          step: 3,
          hasReplyContent: true,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    gw.push(TurnEndedEvent('s1', 'completed'));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final replies = state.messages.where(
      (m) => m.role == 'assistant' && m.text.trim().isNotEmpty,
    );
    expect(replies, hasLength(1), reason: '历史已接住就不该再固化一份');

    state.dispose();
    gw.dispose();
  });
}
