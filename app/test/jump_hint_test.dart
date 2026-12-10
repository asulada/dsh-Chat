// 跳转进度浮标（2026-12-11 用户反馈）：
// 「正文目录点击用户回答进行跳转，加载数据没有任何提示，过一段时间才跳过去」。
//
// 目录/引用点中的那一轮如果还没进正文（更早的历史要按需翻页），`_jumpToEntry`
// 就一页页 `loadOlder()` 往前够，最坏 12 页、每页一次网络往返。这期间正文一动
// 不动、面板已经关掉，用户看到的就是「点了没反应」。所以这里验三件事：
// 翻页期间浮标在、翻完就撤、目标已在正文里时根本不出现。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/jump_hint.dart';
import 'package:dshchat/ui/quote_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 目标那一轮（seq 1）：更早的历史，得翻页才够得着。
const _targetText = '目标这一轮：这是一句更早的提问，得往前翻页才看得到。';

/// 已在正文里的这一条（不需要翻页的反例靶子）。
const _loadedText = '已在正文里的这一条，点它就该直接跳，不该翻页。';

/// 12 条已加载消息（seq 2..13）+ 服务端还有更早历史。
///
/// `loadOlder` 走了一次「慢」的翻页（30ms）：只用真网络的话，翻页会立刻
/// 失败退回，浮标一来一去根本抓不住。
class _PagingState extends ChatState {
  _PagingState() : super(GatewayClient(baseUrl: 'http://127.0.0.1:1'));

  int loadCalls = 0;

  @override
  Future<void> loadOlder() async {
    loadCalls++;
    loadingOlder = true;
    notifyUi();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    if (loadCalls == 1) {
      messages = <ChatMessage>[
        ChatMessage(role: 'user', text: _targetText, seq: 1),
        ...messages,
      ];
    } else {
      historyHasMore = false;
    }
    loadingOlder = false;
    notifyUi();
  }
}

_PagingState _stateWith12() {
  final state = _PagingState();
  state.sessionId = 's1';
  state.historyHasMore = true;
  state.messages = <ChatMessage>[
    ChatMessage(role: 'user', text: _loadedText, seq: 2),
    for (var i = 3; i <= 13; i++)
      ChatMessage(
        role: i.isEven ? 'user' : 'assistant',
        text: '第 $i 条，够长一行，用来把可滚区域撑起来。',
        seq: i,
      ),
  ];
  return state;
}

Widget _app(ChatState state) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 360,
      height: 600,
      child: ChatList(state: state, colors: DsColors(false)),
    ),
  ),
);

/// 有界推进：浮标里那个转圈是无限动画，`pumpAndSettle` 会一直等下去。
Future<void> _pumpUntilGone(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60 && finder.evaluate().isNotEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('浮标：转圈 + 文字，页数跟着走，窄盒里不溢出', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 120,
              child: JumpProgressHint(colors: DsColors(false), pages: 0),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('正在向前翻页，找这一轮…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 120,
              child: JumpProgressHint(colors: DsColors(false), pages: 3),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // 120 宽放不下整句：走省略号，但不许报溢出。
    expect(find.text('正在向前翻页… 已翻 3 页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('目标轮次还没加载：翻页期间浮标在，翻到就撤', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final state = _stateWith12();
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(state));
    await tester.pumpAndSettle();
    expect(find.byType(JumpProgressHint), findsNothing);

    final quote = QuoteTarget.fromRole(
      messageSeq: 1,
      role: 'user',
      text: _targetText,
    );
    expect(state.jumpToQuote(quote), isTrue);
    // 第一帧：翻页请求已经发出，浮标该上屏了。
    await tester.pump();
    expect(find.byType(JumpProgressHint), findsOneWidget);
    expect(find.text('正在向前翻页，找这一轮…'), findsOneWidget);

    // 翻页落地（30ms 后）→ 目标进正文 → 跳过去 → 浮标必须撤掉。
    await tester.pump(const Duration(milliseconds: 40));
    await _pumpUntilGone(tester, find.byType(JumpProgressHint));
    expect(find.byType(JumpProgressHint), findsNothing);
    expect(state.loadCalls, greaterThanOrEqualTo(1));
    expect(find.text(_targetText), findsOneWidget);
  });

  testWidgets('目标已在正文里：不翻页，也不挂浮标', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final state = _stateWith12();
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(state));
    await tester.pumpAndSettle();

    final quote = QuoteTarget.fromRole(
      messageSeq: 2,
      role: 'user',
      text: _loadedText,
    );
    expect(state.jumpToQuote(quote), isTrue);
    await tester.pump();
    expect(find.byType(JumpProgressHint), findsNothing);

    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byType(JumpProgressHint), findsNothing);
    expect(state.loadCalls, 0);
  });
}
