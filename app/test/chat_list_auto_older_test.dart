/// 「翻到最顶再往下拽一次就加载更早的一页」（2026-12-10 用户口径）。
///
/// 用户原话：「加载更早消息，这个按钮不需要必须点击，翻到这里，用户再从上往下
/// 滑动一次，就加载」。所以最顶的下拉越界要直接触发翻页——按钮留着当显式入口，
/// 不再是唯一入口。
///
/// 判据在 `topPullOf`（`lib/ui/scroll_follow.dart`）：只认带 dragDetails 的
/// 用户手势，程序滚动（贴底跳转、翻页后的位置校正、回弹）一律不算。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/scroll_follow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 只数「翻了几次页」，不去打桥。
class _CountingState extends ChatState {
  _CountingState(super.gateway);

  int olderCalls = 0;

  @override
  Future<void> loadOlder() async {
    olderCalls++;
  }
}

Future<_CountingState> _pumpList(
  WidgetTester tester, {
  bool hasMore = true,
  bool loading = false,
}) async {
  tester.view.physicalSize = const Size(1080, 1800);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final gateway = GatewayClient(baseUrl: 'http://127.0.0.1:1');
  gateway.capabilities = <String>[DsCapabilities.history];
  gateway.supportedFrames = <String>['history'];
  final state = _CountingState(gateway);
  addTearDown(state.dispose);
  state.sessionId = 's1';
  state.historyHasMore = hasMore;
  state.loadingOlder = loading;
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
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return state;
}

/// 滚到列表最顶（更早历史那一头）。
Future<ScrollPosition> _jumpToTop(WidgetTester tester) async {
  // 先做一次很小的**用户**上滑：`_wantsBottom` 只有真手势才撤销，不撤的话
  // 每次 pump 后粘性跟随又把列表贴回底部，`jumpTo(minScrollExtent)` 白跳。
  final nudge = await tester.startGesture(
    tester.getCenter(find.byType(CustomScrollView)),
  );
  await nudge.moveBy(const Offset(0, -24));
  await tester.pump();
  await nudge.up();
  await tester.pump();

  final scrollable = find.descendant(
    of: find.byType(CustomScrollView),
    matching: find.byType(Scrollable),
  );
  final pos = tester.state<ScrollableState>(scrollable.first).position;
  pos.jumpTo(pos.minScrollExtent);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return pos;
}

/// 像真手指那样分段往下拽 [distance]。
///
/// 不用 `tester.drag` 一次位移到底：列表在 `SelectionArea` 里，一次大跳把行构建/
/// 回收得太多，选区委托会在 `flutter_test` 里断言 `attached`（真机不会）。
/// 收尾也不 `pumpAndSettle`：加载态那个转圈是无限动画，settle 永远等不到。
Future<void> _pullDown(WidgetTester tester, double distance) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(CustomScrollView)),
  );
  const step = 24.0;
  var moved = 0.0;
  while (moved < distance) {
    final dy = (distance - moved) < step ? distance - moved : step;
    await gesture.moveBy(Offset(0, dy));
    await tester.pump();
    moved += dy;
  }
  await gesture.up();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('翻到最顶再往下拽一次，直接加载更早的一页', (tester) async {
    final state = await _pumpList(tester);

    // 列表一上来是贴底的，最上面那一行（含按钮）此刻还没构建；翻到顶才看得见。
    expect(find.text('加载更早消息'), findsNothing);
    await _jumpToTop(tester);
    expect(find.text('加载更早消息'), findsOneWidget);

    // 一次正常下拉（远超阈值）：不点按钮也翻页。
    await _pullDown(tester, 120);

    expect(state.olderCalls, 1, reason: '下拉越界应当自动翻页');
  });

  testWidgets('只拽一点点（不到阈值）不翻页', (tester) async {
    final state = await _pumpList(tester);
    await _jumpToTop(tester);

    await _pullDown(tester, kOlderAutoLoadPull / 3);

    expect(state.olderCalls, 0, reason: '抖一下不该触发翻页');
  });

  testWidgets('已经在一页里加载时，再拽也不重复请求', (tester) async {
    final state = await _pumpList(tester, loading: true);
    await _jumpToTop(tester);

    await _pullDown(tester, 200);

    expect(state.olderCalls, 0, reason: '在途请求期间不重复翻页');
  });

  testWidgets('服务端没有更早历史时，下拉不翻页', (tester) async {
    final state = await _pumpList(tester, hasMore: false);
    await _jumpToTop(tester);
    expect(find.text('加载更早消息'), findsNothing);

    await _pullDown(tester, 200);

    expect(state.olderCalls, 0);
  });

  testWidgets('程序滚动（贴底跳转）不算下拉', (tester) async {
    final state = await _pumpList(tester);
    final pos = await _jumpToTop(tester);

    // 先跳到最底、再跳回最顶：两次都是程序滚动，不该被当成「要更早的一页」。
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pump();
    pos.jumpTo(pos.minScrollExtent);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(state.olderCalls, 0);
  });
}
