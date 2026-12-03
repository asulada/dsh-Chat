// 钉住的本轮提问卡（2026-12-03 用户要求）：
// 「用户的消息因为往上拉看不见了以后，就在最上方增加一个小字体卡片……
//   点击可以展开用户的消息内容，可以进行完整的查看。」
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/pinned_question.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _long =
    '这是用户当时提的那个很长很长的问题，'
    '后面还跟着一堆细节和补充说明，一直写到手都酸了才停下来，'
    '并且在最后面还有一句只有展开才看得见的落脚话。';

/// 一个真会话里状态由列表持有的小宿主：点卡片翻转展开态。
class _Host extends StatefulWidget {
  const _Host({
    required this.text,
    this.images = 0,
    this.maxExpandedHeight = 0,
  });

  final String text;
  final int images;
  final double maxExpandedHeight;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 340,
            child: PinnedQuestionCard(
              text: widget.text,
              images: widget.images,
              colors: const DsColors(false),
              expanded: _expanded,
              maxExpandedHeight: widget.maxExpandedHeight,
              onToggle: () => setState(() => _expanded = !_expanded),
            ),
          ),
        ),
      ),
    );
  }
}

Text _label(WidgetTester tester) => tester.widget<Text>(
  find.descendant(
    of: find.byType(PinnedQuestionCard),
    matching: find.byType(Text),
  ),
);

void main() {
  testWidgets('折叠态只有一行、超出部分省略', (tester) async {
    await tester.pumpWidget(const _Host(text: _long));
    await tester.pump();

    final label = _label(tester);
    expect(label.maxLines, 1);
    expect(label.overflow, TextOverflow.ellipsis);
    expect(label.data, _long);
  });

  testWidgets('超长提问折叠态只留前一段（免得整段进布局）', (tester) async {
    final veryLong = List.filled(400, '问').join();
    await tester.pumpWidget(_Host(text: veryLong));
    await tester.pump();

    final data = _label(tester).data!;
    expect(data.length, lessThan(veryLong.length));
    expect(data.endsWith('…'), isTrue);
  });

  testWidgets('点一下展开整段提问，再点一下收起', (tester) async {
    await tester.pumpWidget(const _Host(text: _long));
    await tester.pump();

    await tester.tap(find.byType(PinnedQuestionCard));
    await tester.pumpAndSettle();
    final expanded = _label(tester);
    expect(expanded.maxLines, isNull);
    expect(expanded.data, _long);

    await tester.tap(find.byType(PinnedQuestionCard));
    await tester.pumpAndSettle();
    expect(_label(tester).maxLines, 1);
  });

  testWidgets('展开态装得下就不套滚动容器（不然看着像下面还有）', (tester) async {
    // 2026-12-03 用户反馈：短提问也套一层可滚的容器，一拖就回弹/出滚动痕迹，
    // 让人误以为下面还有内容。
    await tester.pumpWidget(const _Host(text: _long, maxExpandedHeight: 400));
    await tester.pump();

    await tester.tap(find.byType(PinnedQuestionCard));
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byType(PinnedQuestionCard)).height,
      lessThan(400 + DsSpacing.questionPinPadV * 2),
    );
    expect(find.byType(SingleChildScrollView), findsNothing);
  });

  testWidgets('展开态超过限高才内部滚动（别把正文整片盖住）', (tester) async {
    final veryLong = List.filled(400, '问').join();
    await tester.pumpWidget(_Host(text: veryLong, maxExpandedHeight: 60));
    await tester.pump();

    expect(find.byType(SingleChildScrollView), findsNothing);
    await tester.tap(find.byType(PinnedQuestionCard));
    await tester.pumpAndSettle();
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(
      tester.getSize(find.byType(PinnedQuestionCard)).height,
      lessThan(60 + DsSpacing.questionPinPadV * 2 + 4),
    );
  });

  testWidgets('超限内滚：内容末尾留出渐隐带的高度，滚到底末行不被淡化', (tester) async {
    final veryLong = List.filled(400, '问').join();
    await tester.pumpWidget(_Host(text: veryLong, maxExpandedHeight: 60));
    await tester.pump();
    await tester.tap(find.byType(PinnedQuestionCard));
    await tester.pumpAndSettle();

    final pad = tester.widget<Padding>(
      find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Padding),
          )
          .first,
    );
    expect(
      (pad.padding as EdgeInsets).bottom,
      DsSpacing.pinFadeHeight,
      reason: '内容末尾要留出渐隐带的高度，否则滚到底时末行被淡掉',
    );
  });

  testWidgets('纯图提问没有文字也有占位', (tester) async {
    await tester.pumpWidget(const _Host(text: '   ', images: 2));
    await tester.pump();
    expect(find.text('［图片 ×2］'), findsOneWidget);
  });

  testWidgets('卡片整体可点（图标区也算命中）', (tester) async {
    await tester.pumpWidget(const _Host(text: _long));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    expect(_label(tester).maxLines, isNull);
  });
}
