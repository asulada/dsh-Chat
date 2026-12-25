// 每轮正文底部 token 用量脚注：口径解析、历史装配、行派生与渲染。
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_rows.dart';
import 'package:dshchat/ui/token_usage_footer.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:material_ui/material_ui.dart';

Map<String, dynamic> _ev(
  String type,
  int seq,
  int time,
  Map<String, dynamic> data,
) => {
  'event': {'type': type, 'seq': seq, 'time': time, 'data': data},
};

ChatRowsInput _input(List<ChatMessage> messages, {bool streaming = false}) =>
    ChatRowsInput(
      messages: messages,
      folded: FoldedReplies.all,
      streaming: streaming,
      hasMoreHistory: false,
      historyTruncated: false,
      streamingProcess: null,
      streamReasoning: '',
      maxTokensNotice: false,
      linkError: null,
    );

void main() {
  test('tokenUsageTotalOf：投影扁平/包 totals/旧 assistant usage/全 0', () {
    expect(
      tokenUsageTotalOf({
        'uncachedInputTokens': 100,
        'outputTokens': 20,
        'cacheReadTokens': 300,
        'cacheWriteTokens': 5,
      }),
      425,
    );
    expect(
      tokenUsageTotalOf({
        'totals': {'inputTokens': 10, 'outputTokens': 5},
      }),
      15,
    );
    expect(tokenUsageTotalOf({'inputTokens': 656, 'outputTokens': 58}), 714);
    expect(
      tokenUsageTotalOf({
        'totalTokens': 5000,
        'inputTokens': 656,
        'outputTokens': 58,
      }),
      5000,
    );
    expect(
      tokenUsageTotalOf({'uncachedInputTokens': 0, 'outputTokens': 0}),
      isNull,
    );
    expect(tokenUsageTotalOf(null), isNull);
  });

  test('fromEvents 把每轮所有 assistant usage 合计挂到该轮尾消息', () {
    final page = HistoryPage.fromEvents([
      _ev('user/message', 1, 1000, {'content': '问一'}),
      _ev('assistant/message', 2, 1100, {
        'content': [
          {
            'type': 'tool-call',
            'callId': 'c1',
            'name': 'bash',
            'arguments': '{}',
          },
        ],
        'usage': {
          'inputTokens': 100,
          'cacheReadTokens': 800,
          'outputTokens': 20,
        },
      }),
      _ev('tool/result', 3, 1200, {
        'message': {
          'toolCallId': 'c1',
          'content': [
            {'type': 'text', 'text': 'ok'},
          ],
        },
      }),
      _ev('assistant/message', 4, 1300, {
        'content': [
          {'type': 'text', 'text': '答一'},
        ],
        'usage': {
          'uncachedInputTokens': 200,
          'cacheWriteTokens': 5,
          'outputTokens': 30,
        },
      }),
      _ev('turn/end', 5, 2000, {
        'reason': {'kind': 'completed'},
      }),
      _ev('user/message', 6, 3000, {'content': '问二'}),
      _ev('assistant/message', 7, 3100, {
        'content': [
          {'type': 'text', 'text': '答二'},
        ],
        'usage': {'inputTokens': 4, 'outputTokens': 3},
      }),
      _ev('turn/end', 8, 4000, {
        'reason': {'kind': 'completed'},
      }),
    ]);
    final first = page.items.firstWhere((m) => m.text == '答一');
    final second = page.items.firstWhere((m) => m.text == '答二');
    expect(first.turnTokens, 1155);
    expect(second.turnTokens, 7);
  });

  test('deriveRows：每个完成的轮各自在轮尾出一条脚注', () {
    final u1 = ChatMessage(role: 'user', text: '问一', seq: 1);
    final a1 = ChatMessage(role: 'assistant', text: '答一', seq: 2)
      ..turnFinishedAt = 2000
      ..turnTokens = 1155;
    final u2 = ChatMessage(role: 'user', text: '问二', seq: 5);
    final a2 = ChatMessage(role: 'assistant', text: '答二', seq: 6)
      ..turnFinishedAt = 4000
      ..turnTokens = 7;

    final rows = deriveRows(_input([u1, a1, u2, a2]));
    final footers = rows.whereType<TurnTokenFooterRow>().toList();
    expect(footers.map((f) => f.tokens), [1155, 7]);
    expect(footers.map((f) => f.anchorSeq), [1, 5]);
    final firstAssistantAt = rows.indexWhere(
      (r) => r is AssistantRow && r.message == a1,
    );
    expect(rows[firstAssistantAt + 1], isA<TurnTokenFooterRow>());
    final secondAssistantAt = rows.indexWhere(
      (r) => r is AssistantRow && r.message == a2,
    );
    expect(rows[secondAssistantAt + 1], isA<TurnTokenFooterRow>());
    expect(rows.last, isA<TurnTokenFooterRow>());
  });

  test('deriveRows：流式中的末轮不出脚注，已完成的前几轮照常出', () {
    final u1 = ChatMessage(role: 'user', text: '问一', seq: 1);
    final a1 = ChatMessage(role: 'assistant', text: '答一', seq: 2)
      ..turnFinishedAt = 2000
      ..turnTokens = 1155;
    final u2 = ChatMessage(role: 'user', text: '问二', seq: 5);
    final a2 = ChatMessage(role: 'assistant', text: '答二', seq: 6)
      ..turnTokens = 7;

    final streaming = deriveRows(_input([u1, a1, u2, a2], streaming: true))
        .whereType<TurnTokenFooterRow>()
        .toList();
    expect(streaming.map((f) => f.tokens), [1155]);

    final pending = ChatMessage(role: 'process', text: '', seq: -1);
    final withPending = deriveRows(_input([u1, a1, u2, a2, pending]))
        .whereType<TurnTokenFooterRow>()
        .toList();
    expect(withPending.map((f) => f.tokens), [1155]);
  });

  test('deriveRows：无用量不出脚注', () {
    final user = ChatMessage(role: 'user', text: '问', seq: 1);
    final answer = ChatMessage(role: 'assistant', text: '答', seq: 2)
      ..turnFinishedAt = 2000;
    expect(
      deriveRows(_input([user, answer])).whereType<TurnTokenFooterRow>(),
      isEmpty,
    );
  });

  testWidgets('TokenUsageFooter 只显示本轮用量并可点击', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TokenUsageFooter(
            turnTokens: 1155,
            colors: const DsColors(false),
            onTap: () => taps++,
          ),
        ),
      ),
    );
    expect(find.textContaining('本轮 1.16k tokens'), findsOneWidget);
    expect(find.textContaining('本次对话'), findsNothing);
    await tester.tap(find.textContaining('本轮 1.16k tokens'));
    expect(taps, 1);
  });
}
