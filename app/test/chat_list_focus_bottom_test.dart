/// 列表里的输入框获得焦点要贴底（2026-12-04 真机反馈）。
///
/// 用户报「输入自定义回答，输入框被下面的思考栏遮挡」。自定义回答框在提问卡
/// 尾部、也就是列表最后一行；它出现时列表不会自己往下走，于是这一行落在视口
/// 底边之外——而正文视口底边又正好压在输入条上沿之下 6dp（`chatListOverlap`）
/// 并叠着渐隐羽化。键盘弹起时 Flutter 只会把光标「勉强塞进视口底边」，塞进去
/// 的那一行仍然被输入条盖住。修法是列表在「输入框拿到焦点」时主动滚到底：
/// 提问卡整体落在渐隐带之上，输入框自然露出来。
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
  testWidgets('自定义回答框拿到焦点，列表自动贴底', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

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
            child: ChatList(
              state: state,
              colors: DsColors(false),
              // 尾部的「提问卡」：一块撑高的内容 + 自定义回答输入框。
              trailing: Column(
                mainAxisSize: MainAxisSize.min,
                children: const [
                  SizedBox(height: 300),
                  SelectionContainer.disabled(
                    child: TextField(
                      decoration: InputDecoration(hintText: '或输入自定义回答…'),
                    ),
                  ),
                ],
              ),
            ),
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
    expect(pos.maxScrollExtent, greaterThan(200));

    // 光标往上挪一小段：输入框已离开底部，但还在构建范围里。
    pos.jumpTo(pos.maxScrollExtent - 60);
    await tester.pump();
    expect(pos.maxScrollExtent - pos.pixels, greaterThan(kAtBottomTolerance));
    expect(find.byType(TextField), findsOneWidget);

    // 点一下那个输入框（只请求焦点，不做命中测试）。
    await tester.showKeyboard(find.byType(TextField));
    await tester.pumpAndSettle();

    expect(
      pos.maxScrollExtent - pos.pixels,
      lessThanOrEqualTo(kAtBottomTolerance),
      reason: '输入框拿到焦点后应当回到最底部，否则它会被输入条盖住',
    );
  });

  // 2026-12-05 真机：「排队任务也把自定义输入框遮住了」——排队条 / 思考中条是
  // 动态冒出来的，它们一出现正文视口就矮一截，而滚动位置不变，原本贴着底的
  // 最后一行被推到新冒出来的条底下（自定义回答框只剩上边框）。
  testWidgets('底部条把视口挤矮，列表重新贴底', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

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

    var height = 600.0;
    late StateSetter reHeight;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              reHeight = setState;
              return SizedBox(
                width: 360,
                height: height,
                child: ChatList(
                  state: state,
                  colors: DsColors(false),
                  trailing: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      SizedBox(height: 300),
                      SelectionContainer.disabled(
                        child: TextField(
                          decoration: InputDecoration(hintText: '或输入自定义回答…'),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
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
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pump();
    expect(
      pos.maxScrollExtent - pos.pixels,
      lessThanOrEqualTo(kAtBottomTolerance),
    );

    // 底部条冒出来：视口从 600 矮到 470，滚动位置本身不动。
    height = 470;
    reHeight(() {});
    await tester.pumpAndSettle();

    expect(
      pos.maxScrollExtent - pos.pixels,
      lessThanOrEqualTo(kAtBottomTolerance),
      reason: '视口变矮后要重新贴到新底部，否则最后一行被新冒出来的条盖住',
    );
  });
}
