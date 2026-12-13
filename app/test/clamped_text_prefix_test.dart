/// 收起态只排版前缀（2026-12-13 滑动卡顿真机实测：build 尖峰 80–100ms）。
///
/// 工具输出动辄几十 KB，引擎对整串做 shaping 会直接吃掉几十毫秒；收起态只需要
/// 判断「会不会超出 maxLines」，因此拿 `maxLines * 200` 个字符的前缀排版就够。
library;

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/clamped_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(String text) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: SizedBox(
        width: 320,
        child: DsClampedText(
        text: text,
        style: DsTypography.small,
        maxHeight: 96,
        actionColor: DsColors(false).link,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('超长正文收起态只渲染前缀，但仍给出「展开全文」', (tester) async {
    final long = List.generate(4000, (i) => '第$i行 内容内容内容').join('\n');
    await tester.pumpWidget(_host(long));
    await tester.pump();

    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .where((t) => (t.data ?? '').isNotEmpty)
        .toList();
    final body = texts.first;
    expect(body.maxLines, isNotNull);
    expect(
      body.data!.length,
      lessThan(4000),
      reason: '收起态不该把整段几十 KB 交给引擎排版',
    );
    expect(find.textContaining('展开全文'), findsOneWidget);
  });

  testWidgets('点「展开全文」后排全文并提供「收起全文」', (tester) async {
    final long = List.generate(4000, (i) => '第$i行 内容内容内容').join('\n');
    await tester.pumpWidget(_host(long));
    await tester.pump();
    await tester.tap(find.textContaining('展开全文'));
    await tester.pump();

    final body = tester
        .widgetList<Text>(find.byType(Text))
        .firstWhere((t) => (t.data ?? '').startsWith('第0行'));
    expect(body.maxLines, isNull);
    expect(body.data!.length, greaterThan(20000));
    expect(find.textContaining('收起全文'), findsOneWidget);
  });

  testWidgets('短文本不截断也不出按钮', (tester) async {
    await tester.pumpWidget(_host('一行短文本'));
    await tester.pump();
    expect(find.textContaining('展开全文'), findsNothing);
    expect(find.text('一行短文本'), findsOneWidget);
  });
}
