// 引用横幅「点一下跳回原文」（2026-12-08 用户反馈）：
// 「点击引用的内容跳到引用内容的正文是不是更好？现在引用的太多，看不到引用
// 的完整内容了」。
//
// 横幅只有两行，长引用必然看不全；所以点横幅 = 正文滚到被引用的那条消息，
// 并让那一行亮一下（否则一堆相似气泡里分辨不出跳到了哪）。
// 正文里框选的引用没有锚点行，不能跳——那一路由装配层弹全文（见
// showQuoteTextSheet），这里只验证 chat 侧不滚动、返回 false。

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/quote_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 引用目标（用户消息 i=10 / seq 11）用一段独一无二的文字。
///
/// 只挑**用户**消息当靶子：助手正文走 markdown（RichText），`find.text` 匹配
/// 不到；用户气泡是普通 `Text`，按文本定位最稳。
const _targetText = '引用目标：这一段就是被引用的正文，长到横幅放不下。';

ChatState _stateWith30() {
  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
  state.sessionId = 's1';
  state.messages = <ChatMessage>[
    for (var i = 0; i < 30; i++)
      ChatMessage(
        role: i.isEven ? 'user' : 'assistant',
        text: i == 10 ? _targetText : '第 $i 条消息，够长一行，用来把可滚区域撑起来。',
        seq: i + 1,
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

/// 正处在「跳过去亮一下」状态的行（底色是引用条的 c800/c100）。
List<DecoratedBox> _flashBands(WidgetTester tester) {
  final band = DsColors(false).mdCitationBg;
  return tester
      .widgetList<DecoratedBox>(find.byType(DecoratedBox))
      .where((w) {
        final d = w.decoration;
        return d is BoxDecoration && d.color == band;
      })
      .toList();
}

ScrollPosition _position(WidgetTester tester) {
  final scrollable = find.descendant(
    of: find.byType(CustomScrollView),
    matching: find.byType(Scrollable),
  );
  return tester.state<ScrollableState>(scrollable.first).position;
}

void main() {
  test('rowKey：用户/助手带消息锚点，正文选段没有', () {
    final you = QuoteTarget.fromRole(
      messageSeq: 7,
      role: 'user',
      text: '你说的话',
    );
    final assistant = QuoteTarget.fromRole(
      messageSeq: 7,
      role: 'assistant',
      text: '我说的话',
    );
    expect(you.rowKey, 'u7');
    expect(assistant.rowKey, 'a7');
    // 正文选段（seq = -1）没有锚点行，跳不过去。
    expect(QuoteTarget.selection('框选的一段').rowKey, isNull);
  });

  testWidgets('点引用横幅：正文滚到被引用的那条，并亮一下', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final state = _stateWith30();
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(state));
    await tester.pumpAndSettle();

    final pos = _position(tester);
    // 正文是「中段锚定」的 CustomScrollView：往上（更早的消息）是负像素，
    // 所以「能滚多远」要按 minScrollExtent 量，不是 maxScrollExtent。
    expect(pos.pixels - pos.minScrollExtent, greaterThan(300));
    // 打开会话先停在最底部：被引用的那条（seq 12）在上面很远。
    final before = pos.pixels;
    expect(find.text(_targetText), findsNothing);

    final quote = QuoteTarget.fromRole(
      messageSeq: 11,
      role: 'user',
      text: _targetText,
    );
    expect(state.jumpToQuote(quote), isTrue);
    // 跳转是「每帧量一次、最多十轮」的伺服循环，收尾才点亮目标行；
    // 所以按「高亮出现了」为条件推进，最多 30 帧。
    for (var i = 0; i < 30 && _flashBands(tester).isEmpty; i++) {
      await tester.pump();
    }
    await tester.pump();

    expect(pos.pixels, lessThan(before - 200));
    // 目标行落在视口里（不是「跳到附近还得自己找」）。
    final view = tester.getRect(find.byType(CustomScrollView));
    final target = tester.getRect(find.text(_targetText));
    expect(target.top, greaterThanOrEqualTo(view.top - 1));
    expect(target.bottom, lessThanOrEqualTo(view.bottom + 1));
    // 亮一下：不然从一堆长得一样的气泡里看不出跳到了哪一条。
    expect(_flashBands(tester), isNotEmpty);

    // 亮的是「一下」，不是一直糊着正文。
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pump();
    expect(_flashBands(tester), isEmpty);
  });

  testWidgets('横幅可点：带「可以点」的箭头，点它回调 onTap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuotePreview(
            quote: QuoteTarget.fromRole(
              messageSeq: 3,
              role: 'assistant',
              text: '被引用的一段话',
            ),
            colors: DsColors(false),
            onClear: () {},
            onTap: () => taps++,
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    await tester.tap(find.byType(QuotePreview));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('正文选段没有锚点：点横幅弹出完整原文', (tester) async {
    // 超过横幅预览上限，好区分「横幅里的截断预览」与「sheet 里的全文」。
    final long = '框选的正文${'啊' * 400}尾巴';
    final quote = QuoteTarget.selection(long);
    expect(quote.fullText, long);
    expect(quote.text.length, lessThan(long.length));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showQuoteTextSheet(ctx, quote, DsColors(false)),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text(long), findsOneWidget);
  });
  testWidgets('正文选段的引用没有锚点：不滚动，返回 false', (tester) async {
    tester.view.physicalSize = const Size(1080, 1800);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final state = _stateWith30();
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(state));
    await tester.pumpAndSettle();

    final pos = _position(tester);
    final before = pos.pixels;
    expect(state.jumpToQuote(QuoteTarget.selection('框选的一段正文')), isFalse);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(pos.pixels, before);
    expect(_flashBands(tester), isEmpty);
  });
}
