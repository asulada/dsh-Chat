/// 软键盘弹出时提问卡不许撑破 body（2026-12-13 用户截图
/// `BOTTOM OVERFLOWED BY 159 PIXELS`）。
///
/// 卡片挂在 `Column` 的**非 flex** 子项上，拿到的是无界高度约束；
/// 旧实现只按「屏幕高 × 0.5」定上限，键盘一弹 body 被 `Scaffold` 压矮到
/// 不到 250dp，卡片照样长到 390dp → 直接溢出黄黑斜纹并盖住输入条。
/// 现在 `ChatPage` 用 `LayoutBuilder` 把 body 实际高度 ×
/// `DsSpacing.hitlPanelBodyFraction` 传给面板，面板再与屏高上限取小。
library;

import 'package:dshchat/bridge/questions.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/hitl_state.dart';
import 'package:dshchat/ui/question_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

PendingQuestion _multi(int count) => PendingQuestion(
  callId: 'call-1',
  sessionId: 's1',
  rpcId: 'rpc-1',
  questions: [
    for (var i = 1; i <= count; i++)
      UserQuestion(
        id: 'q$i',
        question: '第 $i 个问题？',
        options: [
          UserQuestionOption(label: '选项$i-A'),
          UserQuestionOption(label: '选项$i-B'),
        ],
      ),
  ],
);

/// 复刻 ChatPage 的 body：`Column [HitlPanel(maxHeight), Expanded(列表)]`。
Widget _body(HitlState hitl, {required double bodyHeight}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      height: bodyHeight,
      child: LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            HitlPanel(
              maxHeight: box.maxHeight * DsSpacing.hitlPanelBodyFraction,
              state: hitl,
              sessionId: 's1',
              colors: const DsColors(false),
              onAnswer: (_, _) {},
              onDecide: (_, _) {},
            ),
            const Expanded(child: SizedBox.expand()),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('键盘把 body 压到 230dp 时提问卡不溢出（面板内滚动）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2440);
    tester.view.devicePixelRatio = 3.13;
    addTearDown(tester.view.reset);
    final hitl = HitlState()..onQuestionRequested(_multi(2));

    // 键盘占掉大半个屏后 body 只剩这么多（真机 346×781dp 近似值）。
    await tester.pumpWidget(_body(hitl, bodyHeight: 230));
    await tester.pump();

    expect(tester.takeException(), isNull, reason: '卡片必须收在 body 内');
    // 内容超高就靠面板内滚动兜住，卡片本身仍可见。
    expect(find.text('第 1 / 2 题'), findsOneWidget);
  });

  testWidgets('无键盘（body 646dp）时面板仍按屏高一半给足空间', (tester) async {
    tester.view.physicalSize = const Size(1080, 2440);
    tester.view.devicePixelRatio = 3.13;
    addTearDown(tester.view.reset);
    final hitl = HitlState()..onQuestionRequested(_multi(2));

    await tester.pumpWidget(_body(hitl, bodyHeight: 646));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('第 1 / 2 题'), findsOneWidget);
  });
}
