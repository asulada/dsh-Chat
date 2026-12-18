// 会话末尾 token 用量脚注：口径解析、历史装配、行派生与渲染。
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_rows.dart';
import 'package:dshchat/ui/token_usage_footer.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:material_ui/material_ui.dart';

Map<String, dynamic> _ev(String type, int seq, int time, Map<String, dynamic> data) => {
  'event': {'type': type, 'seq': seq, 'time': time, 'data': data},
};

ChatRowsInput _input(
  List<ChatMessage> messages, {
  bool streaming = false,
  int? lastTurnTokens,
  int? sessionTokens,
}) => ChatRowsInput(
  messages: messages,
  folded: FoldedReplies.all,
  streaming: streaming,
  hasMoreHistory: false,
  historyTruncated: false,
  streamingProcess: null,
  streamReasoning: '',
  maxTokensNotice: false,
  linkError: null,
  lastTurnTokens: lastTurnTokens,
  sessionTokens: sessionTokens,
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

  test('fromEvents 把本轮所有 assistant usage 合计挂到轮尾消息', () {
    final page = HistoryPage.fromEvents([
      _ev('user/message', 1, 1000, {'content': '问一'}),
      _ev('assistant/message', 2, 1100, {
        'content': [
          {'type': 'tool-call', 'callId': 'c1', 'name': 'bash', 'arguments': '{}'},
        ],
        'usage': {'inputTokens': 100, 'cacheReadTokens': 800, 'outputTokens': 20},
      }),
      _ev('tool/result', 3, 1200, {
        'message': {
          'toolCallId': 'c1',
          'content': [{'type': 'text', 'text': 'ok'}],
        },
      }),
      _ev('assistant/message', 4, 1300, {
        'content': [{'type': 'text', 'text': '答一'}],
        'usage': {'uncachedInputTokens': 200, 'cacheWriteTokens': 5, 'outputTokens': 30},
      }),
      _ev('turn/end', 5, 2000, {'reason': {'kind': 'completed'}}),
      _ev('user/message', 6, 3000, {'content': '问二'}),
      _ev('assistant/message', 7, 3100, {
        'content': [{'type': 'text', 'text': '答二'}],
        'usage': {'inputTokens': 4, 'outputTokens': 3},
      }),
      _ev('turn/end', 8, 4000, {'reason': {'kind': 'completed'}}),
    ]);
    final first = page.items.firstWhere((m) => m.text == '答一');
    final second = page.items.firstWhere((m) => m.text == '答二');
    expect(first.turnTokens, 1155);
    expect(second.turnTokens, 7);
  });

  test('deriveRows：轮收尾后出脚注，生成中/未落库/无用量不出', () {
    final user = ChatMessage(role: 'user', text: '问', seq: 1);
    final answer = ChatMessage(role: 'assistant', text: '答', seq: 2)
      ..turnFinishedAt = 2000;

    final rows = deriveRows(
      _input([user, answer], lastTurnTokens: 1155, sessionTokens: 1500),
    );
    expect(rows.last, isA<SessionTokenFooterRow>());
    final footer = rows.last as SessionTokenFooterRow;
    expect(footer.turnTokens, 1155);
    expect(footer.sessionTokens, 1500);

    expect(
      deriveRows(
        _input([user, answer], streaming: true, lastTurnTokens: 1155),
      ).whereType<SessionTokenFooterRow>(),
      isEmpty,
    );
    expect(
      deriveRows(_input([user, answer])).whereType<SessionTokenFooterRow>(),
      isEmpty,
    );
    final pending = ChatMessage(role: 'process', text: '', seq: -1);
    expect(
      deriveRows(
        _input(
          [user, answer, pending],
          lastTurnTokens: 1155,
          sessionTokens: 1500,
        ),
      ).whereType<SessionTokenFooterRow>(),
      isEmpty,
    );
  });

  testWidgets('TokenUsageFooter 显示本轮与本次对话并可点击', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TokenUsageFooter(
            turnTokens: 1155,
            sessionTokens: 1500,
            colors: const DsColors(false),
            onTap: () => taps++,
          ),
        ),
      ),
    );
    expect(find.textContaining('本轮 1.16k tokens'), findsOneWidget);
    expect(find.textContaining('本次对话 1.5k tokens'), findsOneWidget);
    await tester.tap(find.byType(TokenUsageFooter));
    expect(taps, 1);
  });
}
