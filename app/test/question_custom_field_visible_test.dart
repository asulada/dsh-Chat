/// 回归：正文里提问卡的「自定义回答」输入框，键盘弹起后不能被输入条盖住
/// （2026-12-08 真机三报）。
///
/// 病根不在卡片的布局：`EditableText` 拿到焦点／键盘弹起时会走
/// `RenderEditable.showOnScreen` → `RenderViewportBase.showInViewport` →
/// `viewport.getOffsetToReveal(descendant, …)`。本列表是
/// `CustomScrollView(center:, anchor:)` 的两段结构，这套 reveal 计算在上面
/// 会算反方向（输入框完整落在视口里，却给出 lead 为正、trailing 为负），于是
/// 把正文往下推一百多 dp，输入框正好落到输入条底下。
/// 修法见 `lib/ui/chat_list_reveal.dart`（`ListRevealSink` 把请求换成贴底）。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_shell.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/question_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

PendingQuestion _question({int options = 3}) => PendingQuestion(
  callId: 'call-1',
  sessionId: 's1',
  questions: [
    UserQuestion(
      id: 'q1',
      header: '方向',
      question: '接下来往哪个方向走？',
      options: [
        for (var i = 0; i < options; i++)
          UserQuestionOption(label: '选项 $i —— 一整句话的标签，用来把卡片撑高一点'),
      ],
    ),
  ],
);

/// 与真机同构：Scaffold（默认 resizeToAvoidBottomInset）+ ChatShell（正文吃
/// 输入条上沿以下的 overlap）+ 提问卡排在正文流末尾。
Widget _app({
  required ChatState state,
  required HitlState hitl,
  required DsColors colors,
  required double composerHeight,
}) => MaterialApp(
  home: Scaffold(
    body: ChatShell(
      colors: colors,
      header: const SizedBox(height: 56),
      body: ChatList(
        state: state,
        colors: colors,
        trailing: HitlPanel(
          state: hitl,
          sessionId: 's1',
          colors: colors,
          onAnswer: (_, _) {},
          onDecide: (_, _) {},
        ),
      ),
      composer: SizedBox(height: composerHeight),
    ),
  ),
);

const double _composerHeight = 120;

void main() {
  /// 造一台「12 条消息 + 一张提问卡」的会话。
  ({ChatState state, HitlState hitl}) setup(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = ChatState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    state.messages = <ChatMessage>[
      for (var i = 0; i < 12; i++)
        ChatMessage(
          role: i.isEven ? 'user' : 'assistant',
          text: '第 $i 条消息，一段够长的正文用来把可滚区域撑起来。',
          seq: i + 1,
        ),
    ];
    return (state: state, hitl: HitlState()..onQuestionRequested(_question()));
  }

  testWidgets('键盘弹起后，提问卡的自定义回答框仍在输入条上方', (tester) async {
    final env = setup(tester);
    const colors = DsColors(false);
    await tester.pumpWidget(
      _app(
        state: env.state,
        hitl: env.hitl,
        colors: colors,
        composerHeight: _composerHeight,
      ),
    );
    await tester.pumpAndSettle();

    final scrollable = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    final pos = tester.state<ScrollableState>(scrollable.first).position;
    final field = find.byType(TextField);
    expect(field, findsOneWidget, reason: '提问卡应当带自定义回答框');

    double composerTop() =>
        tester.getTopLeft(find.byType(ChatShell)).dy +
        tester.getSize(find.byType(ChatShell)).height -
        _composerHeight;

    // 用户滚到正文最底部（提问卡整块进来），再点进自定义回答框。
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(field);
    await tester.pumpAndSettle();

    // 机制层：拿到焦点那一下必须「贴底」，而不是被框架算出的偏移推走。
    expect(
      pos.pixels,
      moreOrLessEquals(pos.maxScrollExtent, epsilon: 0.5),
      reason: '输入框请求露出光标时应当贴底，不该把正文往下推',
    );
    expect(
      tester.getRect(field).bottom,
      lessThanOrEqualTo(composerTop()),
      reason: '还没弹键盘时输入框就不该被输入条盖住',
    );

    // 键盘弹起（真机上 viewInsets 由 IME 推上来）。
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();

    final fieldRect = tester.getRect(field);
    expect(
      fieldRect.bottom,
      lessThanOrEqualTo(composerTop()),
      reason: '自定义回答框的底边必须落在输入条上沿之上，否则被输入条盖住',
    );
    expect(fieldRect.top, greaterThanOrEqualTo(0), reason: '不能整块被挤到屏幕外');
  });

  testWidgets('键盘弹起后接着打字，输入框不往下漂', (tester) async {
    final env = setup(tester);
    const colors = DsColors(false);
    await tester.pumpWidget(
      _app(
        state: env.state,
        hitl: env.hitl,
        colors: colors,
        composerHeight: _composerHeight,
      ),
    );
    await tester.pumpAndSettle();

    final pos = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final field = find.byType(TextField);

    pos.jumpTo(pos.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();

    final top =
        tester.getTopLeft(find.byType(ChatShell)).dy +
        tester.getSize(find.byType(ChatShell)).height -
        _composerHeight;

    // 每敲一个字，`EditableText` 都会再要一次 reveal——都得仍然是贴底。
    for (var i = 0; i < 3; i++) {
      await tester.enterText(field, '方向选 $i');
      await tester.pumpAndSettle();
      expect(
        tester.getRect(field).bottom,
        lessThanOrEqualTo(top),
        reason: '第 ${i + 1} 次输入后输入框仍不能被输入条盖住',
      );
    }
  });
}
