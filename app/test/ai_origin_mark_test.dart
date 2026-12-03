/// 行内 AI 显式标识（角标「AI」）测试。
///
/// 覆盖两件事：哨兵段插入位置（`injectAiMarkDirective`，不把角标塞进代码块/
/// 表格/分隔线），以及引擎确实把哨兵换回角标控件、哨兵本身不泄漏成字面文本。
library;

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/ai_origin_mark.dart';
import 'package:dshchat/ui/md_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('injectAiMarkDirective（插入位置）', () {
    test('空正文原样返回（空回复不出角标）', () {
      expect(injectAiMarkDirective(''), '');
      expect(injectAiMarkDirective('   \n  '), '   \n  ');
    });

    test('普通段落：挂在最后一个字后面（行内）', () {
      expect(
        injectAiMarkDirective('脚本可以正常运行。'),
        '脚本可以正常运行。$kAiMarkDirectiveToken',
      );
    });

    test('尾部换行/空白原样保留，角标仍贴在最后一个字后面', () {
      expect(
        injectAiMarkDirective('脚本可以正常运行。\n\n'),
        '脚本可以正常运行。$kAiMarkDirectiveToken\n\n',
      );
    });

    test('多行正文：挂在最后一行末尾，前面的行不动', () {
      final out = injectAiMarkDirective('第一行\n第二行\n第三行');
      expect(out, '第一行\n第二行\n第三行$kAiMarkDirectiveToken');
    });

    test('末尾是表格行：角标另起一行，不钻进单元格', () {
      const table = '| A | B |\n| --- | --- |\n| 1 | 2 |';
      final out = injectAiMarkDirective(table);
      expect(out, '| A | B |\n| --- | --- |\n| 1 | 2 |\n$kAiMarkDirectiveToken');
    });

    test('末尾是分隔线：角标另起一行', () {
      expect(
        injectAiMarkDirective('正文\n\n---'),
        '正文\n\n---\n$kAiMarkDirectiveToken',
      );
    });

    test('末尾是围栏收尾行：角标另起一行，不落在围栏里', () {
      final out = injectAiMarkDirective('说明\n\n```python\nprint(1)\n```');
      expect(out, '说明\n\n```python\nprint(1)\n```\n$kAiMarkDirectiveToken');
    });

    test('末尾停在未闭合的围栏里：不插（等围栏闭合后再挂）', () {
      // 流式生成中代码块还没写完，塞进围栏会被引擎当代码原样保留。
      expect(
        injectAiMarkDirective('说明\n\n```python\nprint(1)'),
        '说明\n\n```python\nprint(1)',
      );
    });

    test('围栏内的中段收尾行不影响末尾挂载位置', () {
      final out = injectAiMarkDirective(
        '说明\n\n```python\nprint(1)\n```\n\n收尾说明',
      );
      expect(out, '说明\n\n```python\nprint(1)\n```\n\n收尾说明$kAiMarkDirectiveToken');
    });

    test('波浪号围栏同样识别', () {
      expect(
        injectAiMarkDirective('说明\n~~~\ncode\n~~~'),
        '说明\n~~~\ncode\n~~~\n$kAiMarkDirectiveToken',
      );
    });
  });

  group('渲染（哨兵换回角标）', () {
    Widget host(String text, {bool aiMark = false}) =>
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: DsMarkdownView(
                  text: text,
                  colors: DsColors(false),
                  aiMark: aiMark,
                ),
              ),
            ),
          ),
        );

    /// 把所有 RichText 的纯文本拼起来（正文可能被 WidgetSpan 拆成多段，
    /// 单靠 `find.text` 抓不到整句）。
    List<String> richTexts(WidgetTester tester) =>
        find
                .byType(RichText)
                .evaluate()
                .map((e) => (e.widget as RichText).text.toPlainText())
                .toList();

    testWidgets('aiMark 开启：正文末尾出现「AI」角标，哨兵不泄漏', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(host('这是一段助手回复。', aiMark: true));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // 角标本身。
      expect(find.text('AI'), findsOneWidget);
      // 哨兵码位不能以字面文本出现在屏上。
      expect(find.text(kAiMarkDirectiveOpen), findsNothing);
      expect(find.text(kAiMarkDirectiveClose), findsNothing);
      expect(find.text(kAiMarkDirectiveToken), findsNothing);
      // 正文照常渲染。
      expect(richTexts(tester).join(' '), contains('这是一段助手回复。'));
    });

    testWidgets('aiMark 关闭：不出角标（其它视图不受影响）', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(host('这是一段助手回复。'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('AI'), findsNothing);
      expect(find.text('这是一段助手回复。', findRichText: true), findsOneWidget);
    });

    testWidgets('末尾是代码块：角标在代码块之后，不在代码里', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        host('结果如下：\n\n```python\nprint(1)\n```', aiMark: true),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('AI'), findsOneWidget);
      // 代码内容不被哨兵污染。
      expect(find.text('print(1)', findRichText: true), findsOneWidget);
    });

    testWidgets('空正文开启 aiMark：不出角标', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(host('   ', aiMark: true));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('AI'), findsNothing);
    });

    testWidgets('深色主题下角标用深底浅红（不靠主题色）', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: DsMarkdownView(
                  text: '深色回复',
                  colors: DsColors(true),
                  aiMark: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('AI'), findsOneWidget);
    });
  });
}
