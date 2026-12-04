/// 钉住提问卡的方位判据（2026-12-04 真机反馈）。
///
/// 用户报「进入会话时卡片不显示，要滑动才显示」：进会话首帧贴底后，当前轮
/// 的提问行早被列表回收、量不到位置；旧判据只拿「最靠前的已构建提问行」做
/// 参照，只有一条提问时参照不存在，于是永远判不出方位、卡片一直不出现。
/// 现在改成拿「最靠前的在场行」做参照：比它更靠前的提问必然在视口上方。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/pinned_question.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 造一个会话状态：`turns` 轮，每轮一条提问 + `replies` 条长正文。
ChatState _stateWith(int turns, {int replies = 24}) {
  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
  addTearDown(state.dispose);
  state.sessionId = 's1';
  var seq = 1;
  final messages = <ChatMessage>[];
  for (var t = 0; t < turns; t++) {
    messages.add(
      ChatMessage(role: 'user', text: '第 $t 轮提问：把正文撑满，把提问顶上去', seq: seq++),
    );
    for (var i = 0; i < replies; i++) {
      messages.add(
        ChatMessage(
          role: 'assistant',
          text: '第 $t 轮第 $i 段正文，够长一行，用来把可滚区域撑起来。',
          seq: seq++,
        ),
      );
    }
  }
  state.messages = messages;
  return state;
}

Future<void> _pumpList(WidgetTester tester, ChatState state) async {
  tester.view.physicalSize = const Size(1080, 1800);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 360,
          height: 600,
          child: ChatList(state: state, colors: DsColors(false)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 钉住卡的当前不透明度（卡片只在栈里换个透明度出现/消失）。
double _cardOpacity(WidgetTester tester) {
  final card = find.byType(PinnedQuestionCard);
  expect(card, findsOneWidget, reason: '钉住卡应当已经生成');
  return tester
      .widgetList<AnimatedOpacity>(
        find.ancestor(of: card, matching: find.byType(AnimatedOpacity)),
      )
      .first
      .opacity;
}

void main() {
  testWidgets('进会话贴底后，提问已被回收也照样钉住，不用先滑一下', (tester) async {
    final state = _stateWith(1);
    await _pumpList(tester, state);

    // 首屏贴底：提问在第一屏就被推到视口上方，行本身已不在树上（量不到位置，
    // 正是本次反馈的前提）。
    expect(_cardOpacity(tester), 1.0, reason: '进会话就该看到钉住的提问');
    expect(
      tester.widget<PinnedQuestionCard>(find.byType(PinnedQuestionCard)).text,
      '第 0 轮提问：把正文撑满，把提问顶上去',
    );
  });

  testWidgets('提问还在视口里时不钉（短会话）', (tester) async {
    final state = _stateWith(1, replies: 1);
    await _pumpList(tester, state);

    expect(
      find.byType(PinnedQuestionCard),
      findsNothing,
      reason: '提问没滑出视口，顶部不该多一张卡',
    );
  });

  testWidgets('往上翻历史时钉住的是翻到的那一轮提问', (tester) async {
    final state = _stateWith(3, replies: 16);
    await _pumpList(tester, state);
    expect(
      tester.widget<PinnedQuestionCard>(find.byType(PinnedQuestionCard)).text,
      '第 2 轮提问：把正文撑满，把提问顶上去',
      reason: '贴底时应钉最后一轮',
    );

    // 手指往下拖 = 内容往下走 = 看更早的消息，一次拖一点直到跨过一整轮
    // （每一轮的高度取决于字体实测行高，别写死一个拖拽距离）。
    final lastText = '第 2 轮提问：把正文撑满，把提问顶上去';
    String shown = lastText;
    for (var i = 0; i < 10 && shown == lastText; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      final card = find.byType(PinnedQuestionCard);
      if (card.evaluate().isEmpty) break;
      shown = tester.widget<PinnedQuestionCard>(card).text;
    }
    expect(
      shown,
      '第 1 轮提问：把正文撑满，把提问顶上去',
      reason: '翻到上一轮以后，卡片要换成那一轮的提问',
    );
  });
}
