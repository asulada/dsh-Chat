// 用户消息时间戳（2026-12-12 用户口径）：只在用户自己发的消息下方显示，
// 四档文案照上游 `asulada/dsh-Chat` 的 message_time.dart，不自创格式。
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/message_actions.dart';
import 'package:dshchat/ui/message_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final now = DateTime(2026, 12, 12, 22, 30);

  int at(DateTime t) => t.millisecondsSinceEpoch;

  test('同一天只给 HH:mm', () {
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 12, 9, 5)), now: now),
      '09:05',
    );
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 12, 0, 0)), now: now),
      '00:00',
    );
  });

  test('零点前后算两天，不能都当今天', () {
    // 23:59 与 00:01 差两分钟但不同天（真机上「今天」按日历日切）。
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 11, 23, 59)), now: now),
      '昨天 23:59',
    );
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 12, 0, 1)), now: now),
      '00:01',
    );
  });

  test('昨天带「昨天」前缀', () {
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 11, 8, 7)), now: now),
      '昨天 08:07',
    );
  });

  test('同年更早给 M月d日', () {
    expect(
      messageTimeLabel(at(DateTime(2026, 3, 4, 15, 20)), now: now),
      '3月4日 15:20',
    );
  });

  test('跨年补年份', () {
    expect(
      messageTimeLabel(at(DateTime(2025, 12, 31, 23, 0)), now: now),
      '2025年12月31日 23:00',
    );
  });

  test('未来时间（桥与本机时钟偏差）按今天算，不显示「明天」', () {
    expect(
      messageTimeLabel(at(DateTime(2026, 12, 13, 1, 30)), now: now),
      '01:30',
    );
  });
  mainActions();
}

// 位置口径（2026-12-13 用户：「你回复的消息 消息时间 放在分叉 图标的后面」）：
// 助手回复的时间画在操作条尾部（分叉图标之后，同一行），用户消息仍在气泡下方。
// 这里直接测操作条：`showTime` + `sentAt` 才出时间，且同一个 Text 就在分叉图标
// 所在的 Row 里（用 `find.descendant` 限定，防止它悄悄跑回气泡下方）。

void _assertActionTime(WidgetTester tester) {
  final label = messageTimeLabel(DateTime(2026, 12, 13, 9, 46).millisecondsSinceEpoch);
  final text = find.text(label);
  expect(text, findsOneWidget, reason: '动作条尾部应有时间');
  // 必须落在同一个 Row 里（和 copy/点赞/朗读/分享/分叉并列），不是另起一行。
  final row = find.ancestor(
    of: find.byIcon(Icons.call_split),
    matching: find.byType(Row),
  );
  expect(find.descendant(of: row.first, matching: text), findsOneWidget);
}

void mainActions() {
  testWidgets('助手动作条尾部显示时间（分叉图标后）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DsMessageActions(
            colors: const DsColors(false),
            text: '回复正文',
            sentAt: DateTime(2026, 12, 13, 9, 46).millisecondsSinceEpoch,
            showTime: true,
            onFork: () {},
          ),
        ),
      ),
    );
    _assertActionTime(tester);
  });

  testWidgets('不给 showTime 时动作条不画时间', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DsMessageActions(
            colors: const DsColors(false),
            text: '回复正文',
            sentAt: DateTime(2026, 12, 13, 9, 46).millisecondsSinceEpoch,
            onFork: () {},
          ),
        ),
      ),
    );
    expect(
      find.text(messageTimeLabel(DateTime(2026, 12, 13, 9, 46).millisecondsSinceEpoch)),
      findsNothing,
    );
  });
}

