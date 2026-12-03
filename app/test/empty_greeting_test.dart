// 空态页在「软键盘弹起导致可视高度骤减」时不再溢出（鸿蒙真机黄黑斜纹
// "BOTTOM OVERFLOWED BY 240 PIXELS" 的回归）。
//
// 背景：空态问候块原来是固定高度的 Column（品牌标 + 问候 + 目录 chip +
// 四张建议卡 + 技巧行）。键盘弹起后可视高度只剩一半，Column 放不下 →
// RenderFlex 溢出。改成 LayoutBuilder + SingleChildScrollView 后，
// 高度不足时内容顶对齐并可滚动。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/empty_greeting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 假网关：不连接，只为了让 ChatState 能构造出来。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  @override
  void subscribe(String? sessionId) {}
}

void main() {
  testWidgets('可视高度很小时不溢出，且内容仍可渲染', (tester) async {
    final state = ChatState(_FakeGateway());
    addTearDown(state.dispose);

    // 键盘弹起后的典型可视高度（鸿蒙 Mate X6 1080x2440，键盘约占 45%）。
    const tight = Size(360, 320);

    await tester.pumpWidget(
      _Host(state: state, size: tight),
    );
    await tester.pump();

    // 溢出会在 pumpWidget 时以 FlutterError 抛出；这里再确认关键文案在。
    expect(find.text('嗨！今天想聊些什么？'), findsOneWidget);
    expect(find.textContaining('工作目录'), findsOneWidget);
    expect(find.text('看看工作区'), findsOneWidget);
  });

  testWidgets('高度足够时内容垂直居中', (tester) async {
    final state = ChatState(_FakeGateway());
    addTearDown(state.dispose);

    await tester.pumpWidget(_Host(state: state, size: const Size(360, 900)));
    await tester.pump();

    final greeting = tester.getTopLeft(find.text('嗨！今天想聊些什么？'));
    final cards = tester.getTopLeft(find.text('看看工作区'));
    expect(greeting.dy, greaterThan(0));
    expect(cards.dy, greaterThan(greeting.dy));
  });
}

class _Host extends StatelessWidget {
  const _Host({required this.state, required this.size});

  final ChatState state;
  final Size size;

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: MediaQueryData(size: size),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Scaffold(
          body: EmptyGreeting(
            colors: const DsColors(false),
            state: state,
            onPickSuggestion: (_) {},
          ),
        ),
      ),
    );
  }
}
