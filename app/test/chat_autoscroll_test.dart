/// 发送后自动贴底（2026-12-04 真机反馈）。
///
/// 用户往上翻历史时，拖拽会把「想贴底」的粘性意图（`_wantsBottom`）置 false；
/// 此时他自己发的消息进来，`_followBottom()` 按「用户正在看旧内容」的规则
/// 不会跟随——可那条消息本来就是他发的，他要看的是它和随后的回答。修法是
/// `ChatState.sendEpoch` 每次发送 +1，列表见到它变化就把意图点回来并滚过去。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/scroll_follow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('往上翻历史时自己发消息，列表自动回到最底部', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    // 不连桥：这里只验列表的滚动决策，send() 的网络分支不参与。
    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = ChatState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    state.messages = <ChatMessage>[
      for (var i = 0; i < 30; i++)
        ChatMessage(
          role: i.isEven ? 'user' : 'assistant',
          text: '第 $i 条消息，够长一行，用来把可滚区域撑起来。',
          seq: i + 1,
        ),
    ];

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

    final scrollable = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    final pos = tester.state<ScrollableState>(scrollable.first).position;
    expect(pos.maxScrollExtent, greaterThan(0));

    // 往上翻（手指往下拖 = 内容往下走 = 看更早的消息）。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(
      pos.maxScrollExtent - pos.pixels,
      greaterThan(kAtBottomTolerance),
      reason: '拖上去之后应当已经离开底部',
    );

    // 用户点发送：ChatState.send() 里的那一步。
    state.sendEpoch += 1;
    state.notifyUi();
    await tester.pumpAndSettle();

    expect(
      pos.maxScrollExtent - pos.pixels,
      lessThanOrEqualTo(1.0),
      reason: '自己发的消息必须看得见：列表要自动滚到最底部',
    );
  });
}
