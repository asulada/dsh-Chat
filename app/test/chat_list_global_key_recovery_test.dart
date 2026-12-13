// 2026-12-13 真机红屏回归：列表子树一次构建异常之后，不许把整页弄成红屏。
//
// 现场（鸿蒙 Flutter-OH 3.50）：
//   `渲染出错: _AssertionError: framework.dart:2175 '_elements.contains(e…`
//   —— `_InactiveElements.remove` 的断言；随后每帧刷
//   `Cannot get renderObject of inactive element`，栈在
//   `_updateSticky` ← `_onStateChanged` 的 post-frame 回调。
//
// 链条（本文件第 1 个用例把它钉死）：
//   1. `_ChatListState.build` 的 LayoutBuilder 子树里任何一次**瞬时**构建异常，
//      都会被 `_LayoutBuilderElement` 降级成 ErrorWidget（灰块，可恢复）；
//   2. 但异常从 `inflateWidget` 冒出去时，框架会把那一层带 GlobalKey 的元素
//      标成 `failed`（framework.dart `_deactivateFailedChildSilently`），
//      failed 元素仍留在 GlobalKey 注册表里、`_parent == null`；
//   3. 下一帧列表重建、再次挂同一个 `KeyedSubtree(key: GlobalKey)` →
//      `_retakeInactiveElement` → `_InactiveElements.remove` 断言 → 红屏；
//   4. 断言打断 finalizeTree，同一帧被停用的元素留在 inactive，
//      post-frame 的 `_updateSticky` 每帧再报一次渲染异常。
//
// 所以：列表的容器根与两段 sliver 都不许挂 GlobalKey（AGENTS.md 十一条红线
// 的同一条理由）。本用例在旧实现上必然红屏，在无 GlobalKey 实现上只是灰一帧。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/chat_sticky_collapse.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 只在「第一次构建」时让列表构建路径抛错的状态。
///
/// `trackedEntry` 被列表里的 `ListenableBuilder`（挂载期就会 build）读取，
/// 用它在 LayoutBuilder 子树里制造一次真实设备上同性质的瞬时异常。
class _BoomOnceState extends ChatState {
  _BoomOnceState(super.gateway);

  bool boom = true;

  @override
  StickyBlockEntry? get trackedEntry {
    if (boom) {
      throw StateError('模拟一次瞬时构建异常（真机上可能是任意一次）');
    }
    return super.trackedEntry;
  }
}

List<ChatMessage> _messages(int count) => [
  for (var i = 0; i < count; i++)
    ChatMessage(
      role: i.isEven ? 'user' : 'assistant',
      text: '第 $i 条消息，够长一行，用来把可滚区域撑起来。',
      seq: i + 1,
    ),
];

Widget _app(ChatState state) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 360,
      height: 600,
      child: ChatList(state: state, colors: DsColors(false)),
    ),
  ),
);

void main() {
  testWidgets('子树一次构建异常后，下一帧不会撞 GlobalKey 重挂断言', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = _BoomOnceState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    state.messages = _messages(30);

    await tester.pumpWidget(_app(state));
    await tester.pump();
    // 第一帧的异常被框架接住（灰块），这里不追究它是谁抛的。
    expect(tester.takeException(), isNotNull, reason: '第一帧应当抛出模拟异常');

    // 异常消失后的重建：旧实现会在这里因为 failed 的 GlobalKey 元素
    // 仍登记在注册表里而撞 `_elements.contains` 断言（红屏）。
    state.boom = false;
    await tester.pumpWidget(_app(state));
    await tester.pump();

    expect(tester.takeException(), isNull, reason: '一次瞬时异常不该变成永久红屏');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 列表本身要真的恢复出来（不是一直停在 ErrorWidget 上）。
    expect(find.byType(CustomScrollView), findsOneWidget);
  });

  testWidgets('会话切换后立即 notify + pump 不抛异常', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = ChatState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    state.messages = _messages(20);

    await tester.pumpWidget(_app(state));
    await tester.pump();

    // 切会话：换 id、换消息，然后连着通知几帧（流式/历史快照会这么跳）。
    state.sessionId = 's2';
    state.messages = _messages(6);
    for (var i = 0; i < 3; i++) {
      state.notifyListeners();
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '第 ${i + 1} 次通知');
    }

    // 连会话 id 都不变时的重复通知（最常见的一条路径）。
    for (var i = 0; i < 3; i++) {
      state.notifyListeners();
      await tester.pump();
    }
    expect(tester.takeException(), isNull);

    // 从有消息切回「空列表」（空态 ↔ 列表来回切）。
    state.sessionId = 's3';
    state.messages = [];
    state.notifyListeners();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('空态切到有消息、分界 0 → >0 后多次 notify 不抛', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = ChatState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    await tester.pumpWidget(_app(state));
    await tester.pump();

    // 空列表：全部在 center 段（分界 0）。
    expect(state.messages, isEmpty);
    // 长出消息：分界变 >0，两段 sliver 同时出现。
    state.messages = _messages(12);
    for (var i = 0; i < 4; i++) {
      state.notifyListeners();
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '第 ${i + 1} 次通知');
    }

    // 再翻一页更早历史（列表头部前插，分界继续变大）。
    state.messages = [
      ..._messages(12),
      ..._messages(4).map(
        (m) =>
            ChatMessage(role: m.role, text: '更早的 ${m.text}', seq: m.seq - 100),
      ),
    ];
    for (var i = 0; i < 3; i++) {
      state.notifyListeners();
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
    expect(find.byType(CustomScrollView), findsOneWidget);
  });

  testWidgets('列表容器根与两段 sliver 都不挂 GlobalKey', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = ChatState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';
    state.messages = _messages(8);

    await tester.pumpWidget(_app(state));
    await tester.pump();

    // center 只用来做「零滚动线锚点」，用值 key 就够；GlobalKey 会被框架
    // retake（重挂）并可能进入 failed 状态，是红屏的入口。
    final scrollView = tester.widget<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    expect(scrollView.center, isA<ValueKey<String>>());
    expect(scrollView.center, isNot(isA<GlobalKey>()));

    // 列表子树里与「行/容器身份」相关的 key 都必须是值 key。
    final bad = <String>[];
    void visit(Element e) {
      final w = e.widget;
      final k = w.key;
      if (k is GlobalKey) {
        if (w is KeyedSubtree || w is SliverList || w is SliverToBoxAdapter) {
          bad.add('${w.runtimeType}#$k');
        }
      }
      e.visitChildElements(visit);
    }

    visit(tester.element(find.byType(ChatList)));
    expect(bad, isEmpty, reason: '列表里又挂上 GlobalKey 了：$bad');
  });

  testWidgets('停用元素的 context 取列表盒子返回 null（不抛异常）', (tester) async {
    // 真机红屏的第二条症状是每帧刷
    //   FlutterError: Cannot get renderObject of inactive element.
    // 来源就是粘性条重算时对已停用元素调 findRenderObject。
    // 这里把「帧回调里攥着上一帧的 context」这个处境直接造出来。
    BuildContext? stale;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            stale = context;
            return const SizedBox(width: 10, height: 10);
          },
        ),
      ),
    );
    await tester.pump();
    expect(liveRenderBox(stale), isNotNull, reason: '还挂在树上时应当拿得到 RenderBox');

    // 换成另一棵树：旧 context 对应的元素被停用/卸载。
    await tester.pumpWidget(
      const MaterialApp(home: SizedBox(width: 10, height: 10)),
    );
    await tester.pump();
    expect(liveRenderBox(stale), isNull);
    // 旧实现 `context.findRenderObject()` 在这里抛 inactive 断言，
    // 异常冒进帧回调就是 2026-12-13 红屏的刷屏来源。
    expect(tester.takeException(), isNull);
  });

  testWidgets('列表在空态↔非空态之间换掉时，旧列表排的帧回调不炸', (tester) async {
    // ChatPage 是 `st.isEmpty ? EmptyGreeting : ChatList`：空态翻转时列表整棵
    // 换掉（unmount），但之前排下的 post-frame 回调还在队列里。这类「回调对着
    // 已经不在树上的元素干活」正是红屏的第二条症状，换掉后必须安静。
    final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = ChatState(gateway);
    addTearDown(state.dispose);
    state.sessionId = 's1';

    Widget page() => MaterialApp(
      home: Scaffold(
        body: state.messages.isEmpty
            ? const Center(child: Text('空态'))
            : SizedBox(
                width: 360,
                height: 600,
                child: ChatList(state: state, colors: DsColors(false)),
              ),
      ),
    );

    await tester.pumpWidget(page());
    await tester.pump();
    expect(tester.takeException(), isNull);

    state.messages = _messages(10);
    state.notifyListeners();
    // 重新构建页面：列表刚建出来，粘性条重算的帧回调还排在队尾。
    await tester.pumpWidget(page());
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(ChatList), findsOneWidget);

    // 立刻换回空态（列表 unmount），随后再到下一帧让队列里的回调跑完。
    state.messages = const [];
    state.notifyListeners();
    await tester.pumpWidget(page());
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(ChatList), findsNothing);
  });
}
