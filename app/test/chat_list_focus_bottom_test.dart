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
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/scroll_follow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 让测试能主动广播一次状态变化（模拟流式 delta 到达）。
class _PokeState extends ChatState {
  _PokeState(super.gateway);

  void poke() => notifyListeners();
}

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

  // 2026-12-05 真机：「不在正文最底部输入文字到输入框，就会自动跳到最底部」——
  // 输入框随草稿换行长高、排队条冒出来，视口就矮一截；那时用户明明在上面读，
  // 列表却把他拽回底部。口径：只有「变矮之前就在底部」才补贴底。
  testWidgets('往上翻着读时视口变矮，正文不跟着跳到底部', (tester) async {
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
                child: ChatList(state: state, colors: DsColors(false)),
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

    // 用户往上翻着读（不是拖拽，粘性意图 still true——正是真机那种状态）。
    pos.jumpTo(pos.maxScrollExtent - 300);
    await tester.pump();
    final pixelsBefore = pos.pixels;
    expect(
      pos.maxScrollExtent - pos.pixels,
      greaterThan(kAtBottomTolerance * 4),
      reason: '先确认用户确实在离底部很远的地方',
    );

    // 输入框换行把底部条撑高：视口 600 → 470。
    height = 470;
    reHeight(() {});
    await tester.pumpAndSettle();

    expect(
      pos.pixels,
      pixelsBefore,
      reason: '用户在上面读内容时，视口变矮不该把正文拽回最底部',
    );
  });

  // 2026-12-05 用户要求：给个设置，「关闭就不跳了，打开才跳，默认打开」。
  // 关掉后发送照样要跳（那是他自己发的消息，必须看得见）。
  testWidgets('关掉「输入时自动滚到底部」后，只有发送才贴底', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    appSettings.setInputJumpToBottom(false);
    addTearDown(() => appSettings.setInputJumpToBottom(true));

    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = _PokeState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    state.messages = <ChatMessage>[
      for (var i = 0; i < 30; i++)
        ChatMessage(
          role: i.isEven ? 'user' : 'assistant',
          text: 'message $i lorem ipsum dolor sit amet',
          seq: i + 1,
        ),
    ];

    var tailHeight = 0.0;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return SizedBox(
                width: 360,
                height: 600,
                child: ChatList(
                  state: state,
                  colors: DsColors(false),
                  trailing: SizedBox(height: tailHeight),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final scrollable = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    final pos = tester.state<ScrollableState>(scrollable.first).position;
    pos.jumpTo(pos.maxScrollExtent - 200);
    await tester.pump();
    final pixelsBefore = pos.pixels;

    // 内容变高 + 一次状态刷新（历史重拉、草稿换行这类）——开关关着就不许跟。
    tailHeight = 400;
    rebuild(() {});
    state.poke();
    // 用 pumpAndSettle：跟随是 animateTo，只 pump 两帧动画还没走完，断言会假通过。
    await tester.pumpAndSettle();
    expect(
      pos.pixels,
      pixelsBefore,
      reason: '关掉「输入时自动滚到底部」后，状态变化不该把正文拽到底部',
    );

    // 发消息：sendEpoch 变了就必须贴底。
    state.sendEpoch += 1;
    state.poke();
    await tester.pumpAndSettle();
    expect(
      pos.maxScrollExtent - pos.pixels,
      lessThanOrEqualTo(kAtBottomTolerance),
      reason: '自己发的消息必须滚到看得见的地方',
    );
  });

  // 2026-12-05 真机：「模型在思考的时候，正文长按，功能框刚弹出来就没了」——
  // 流式期间每个 delta 都贴底滚动一次，而选区菜单是跟着选区锚点走的浮层，
  // 正文一通滚动菜单就收起来了（探针实测：文本一字不改、只把列表滚一下，
  // 菜单也会消失——Flutter 的选区菜单跟着选区锚点走，锚点一动就收）。所以有选区时暂停跟随。
  testWidgets('长按选中后不自动贴底，选区菜单不会被滚掉', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = _PokeState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    state.messages = <ChatMessage>[
      for (var i = 0; i < 30; i++)
        ChatMessage(
          role: i.isEven ? 'user' : 'assistant',
          text: 'message $i lorem ipsum dolor sit amet',
          seq: i + 1,
        ),
    ];
    // 模型正在思考：流式态才是「跟着贴底」的触发条件。
    state.streaming = true;
    state.streamText = 'streaming lorem ipsum dolor sit amet';

    // 尾部内容会在「模型吐字」那一步变高，等价于正文继续长。
    var tailHeight = 0.0;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return SizedBox(
                width: 360,
                height: 600,
                child: ChatList(
                  state: state,
                  colors: DsColors(false),
                  trailing: SizedBox(height: tailHeight),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final scrollable = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    final pos = tester.state<ScrollableState>(scrollable.first).position;
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pump();

    final body = find.textContaining('message 29', findRichText: true);
    expect(body, findsWidgets, reason: '先确认正文渲染出来了');
    await tester.longPress(body.first);
    await tester.pump();
    expect(
      find.byType(AdaptiveTextSelectionToolbar),
      findsWidgets,
      reason: '长按正文应当弹出选区菜单',
    );

    final extentAtPress = pos.maxScrollExtent;
    final pixelsAtPress = pos.pixels;

    // 模型继续吐字：内容变高，列表收到一次状态变化（原本会跟着贴底）。
    tailHeight = 400;
    rebuild(() {});
    state.poke();
    await tester.pump();
    await tester.pump();

    expect(
      pos.maxScrollExtent,
      greaterThan(extentAtPress + 20),
      reason: '内容要真的变高，否则这条用例验不到滚动',
    );
    expect(
      pos.pixels,
      pixelsAtPress,
      reason: '有选区时不许自动贴底，否则菜单被滚掉',
    );
    expect(
      find.byType(AdaptiveTextSelectionToolbar),
      findsWidgets,
      reason: '有选区时贴底滚动会把菜单收掉，跟随必须暂停',
    );
  });

  testWidgets('点正文外的输入条只聚焦，不把正文拽到底部；发送才贴底', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = _PokeState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    state.messages = <ChatMessage>[
      for (var i = 0; i < 30; i++)
        ChatMessage(
          role: i.isEven ? 'user' : 'assistant',
          text: 'message $i lorem ipsum dolor sit amet',
          seq: i + 1,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 600,
            child: Column(
              children: [
                Expanded(
                  child: ChatList(state: state, colors: DsColors(false)),
                ),
                const TextField(
                  decoration: InputDecoration(hintText: '发消息'),
                ),
              ],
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
    pos.jumpTo(pos.maxScrollExtent - 300);
    await tester.pump();
    final pixelsBefore = pos.pixels;
    expect(
      pos.maxScrollExtent - pos.pixels,
      greaterThan(kAtBottomTolerance * 4),
    );

    await tester.showKeyboard(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(
      pos.pixels,
      pixelsBefore,
      reason: '输入条不在正文列表里，聚焦它不该把正文拽到底部',
    );

    state.sendEpoch += 1;
    state.poke();
    await tester.pumpAndSettle();
    expect(
      pos.maxScrollExtent - pos.pixels,
      lessThanOrEqualTo(kAtBottomTolerance),
      reason: '点发送后才应滚到最底部',
    );
  });
}