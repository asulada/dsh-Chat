// 消息时间戳（2026-12-12 用户反馈）：「对话里每条消息都没有时间戳」。
//
// 数据本来就在（history 装配时 user/assistant 消息都带 `startedAt: event.time`），
// 缺的是渲染。这里验四件事：文案分档（当天/昨天/同年/跨年）、用户右对齐、
// 助手左对齐、流式消息不给时间。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_message_items.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/message_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 固定的「今天」：2026-12-12 10:00。
final _now = DateTime(2026, 12, 12, 10, 0);

int _ms(DateTime at) => at.millisecondsSinceEpoch;

ChatState _stateWith(List<ChatMessage> messages) {
  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
  state.sessionId = 's1';
  state.messages = messages;
  return state;
}

Widget _app(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 360, height: 600, child: child)),
);

/// 正文里那段小字的左边缘 x（用来判对齐：贴左 = 助手，贴右 = 用户）。
double _textLeft(WidgetTester tester, String label) =>
    tester.getTopLeft(find.text(label).first).dx;

void main() {
  group('messageTimeLabel', () {
    test('当天只给时分', () {
      expect(messageTimeLabel(_ms(DateTime(2026, 12, 12, 9, 5)), now: _now), '09:05');
    });

    test('昨天补「昨天」', () {
      expect(
        messageTimeLabel(_ms(DateTime(2026, 12, 11, 23, 59)), now: _now),
        '昨天 23:59',
      );
    });

    test('同年补月日、跨年补年份', () {
      expect(
        messageTimeLabel(_ms(DateTime(2026, 12, 1, 8, 0)), now: _now),
        '12月1日 08:00',
      );
      expect(
        messageTimeLabel(_ms(DateTime(2025, 12, 31, 21, 0)), now: _now),
        '2025年12月31日 21:00',
      );
    });

    test('桥与本机时钟偏差造成的未来时间按当天走，不写「明天」', () {
      expect(messageTimeLabel(_ms(DateTime(2026, 12, 12, 23, 30)), now: _now), '23:30');
    });
  });

  testWidgets('用户消息时间右对齐、助手消息时间左对齐', (tester) async {
    final today = DateTime.now();
    final userAt = DateTime(today.year, today.month, today.day, 9, 5);
    final botAt = DateTime(today.year, today.month, today.day, 9, 6);
    final state = _stateWith([
      ChatMessage(
        role: 'user',
        text: '这条是用户发的',
        seq: 1,
        startedAt: _ms(userAt),
      ),
      ChatMessage(
        role: 'assistant',
        text: '这条是助手回的',
        seq: 2,
        startedAt: _ms(botAt),
      ),
    ]);
    await tester.pumpWidget(_app(ChatList(state: state, colors: DsColors(false))));
    await tester.pumpAndSettle();

    expect(find.text('09:05'), findsOneWidget);
    expect(find.text('09:06'), findsOneWidget);
    // 用户那条贴着右缘（时间文字左边缘落在右半屏），助手那条贴左。
    expect(_textLeft(tester, '09:05') > 180, isTrue);
    expect(_textLeft(tester, '09:06') < 180, isTrue);
  });

  testWidgets('流式消息（还没落库）不显示时间戳', (tester) async {
    final state = _stateWith([]);
    final message = ChatMessage(
      role: 'assistant',
      text: '还在生成的正文',
      streaming: true,
      startedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await tester.pumpWidget(
      _app(
        MessageItem(message: message, colors: DsColors(false), index: 0, state: state),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MessageTimeLabel), findsNothing);
  });

  testWidgets('落库后同一条消息就有时间戳', (tester) async {
    final state = _stateWith([]);
    final at = DateTime.now();
    final message = ChatMessage(
      role: 'assistant',
      text: '已经落库的正文',
      seq: 7,
      startedAt: _ms(DateTime(at.year, at.month, at.day, 8, 0)),
    );
    await tester.pumpWidget(
      _app(
        MessageItem(message: message, colors: DsColors(false), index: 0, state: state),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MessageTimeLabel), findsOneWidget);
    expect(find.text('08:00'), findsOneWidget);
  });
}
