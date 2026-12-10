/// 正文里的**裸工作区路径**成链（2026-12-10）。
///
/// 现场：助手回复把产物路径当普通文字写出来（`D:/ai/x/shot.png`），用户得
/// 自己复制去找，图和文件两个面板都要手动翻。上游 gpt_markdown 只把
/// http/https/mailto/xmpp 当链接，所以我们在 vendor 副本里加了 `autolinkPaths`
/// 开关（README.dsh.md 第 3 条）。
///
/// 测的是 `autolinkSpans` 本身 —— plusparse 渲染器对每段纯文本调它
/// （`renderer.dart:678`），所以这里断的就是屏幕上会出现的链接。
/// 两条口径一起钉住：① 只认绝对形式且末段带扩展名 —— `and/or`、`C:/setup`
/// 不能变蓝；② 开关关掉时（App 结算前就是这样传的）一条都不成链。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:material_ui/material_ui.dart';

/// 在一个真实 widget 环境里跑 [autolinkSpans]，取回链接地址。
Future<List<String>> _links(
  WidgetTester tester,
  String text, {
  required bool autolinkPaths,
}) async {
  await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
  final context = tester.element(find.byType(Scaffold));
  final spans = autolinkSpans(
    context,
    text,
    GptMarkdownConfig(
      autolinkPaths: autolinkPaths,
      style: const TextStyle(),
    ),
  );

  final out = <String>[];
  for (final span in spans) {
    if (span is LinkTextSpan) {
      out.add(span.url);
    }
  }
  return out;
}

void main() {
  testWidgets('结算后的裸绝对路径成链，地址就是路径原文', (tester) async {
    final links = await _links(
      tester,
      '产物在 D:/ai/dsh-Chat/.tmp/probe.png，打开看下。',
      autolinkPaths: true,
    );

    expect(links, <String>['D:/ai/dsh-Chat/.tmp/probe.png']);
  });

  testWidgets('开关关掉（结算前）同样的文本一条都不成链', (tester) async {
    final links = await _links(
      tester,
      '产物在 D:/ai/dsh-Chat/.tmp/probe.png，打开看下。',
      autolinkPaths: false,
    );

    expect(links, isEmpty);
  });

  testWidgets('反斜杠路径归一成 / 再当链接地址', (tester) async {
    final links = await _links(
      tester,
      r'见 D:\ai\dsh-Chat\.tmp\probe.png',
      autolinkPaths: true,
    );

    expect(links, <String>['D:/ai/dsh-Chat/.tmp/probe.png']);
  });

  testWidgets('UNC 路径成链', (tester) async {
    final links = await _links(
      tester,
      r'共享盘 \\nas\share\shot.png',
      autolinkPaths: true,
    );

    expect(links, <String>['//nas/share/shot.png']);
  });

  testWidgets('POSIX 绝对路径成链', (tester) async {
    final links = await _links(
      tester,
      '日志在 /var/log/dsh/bridge.log 里。',
      autolinkPaths: true,
    );

    expect(links, <String>['/var/log/dsh/bridge.log']);
  });

  testWidgets('括号与句末标点退回正文，不进链接', (tester) async {
    expect(
      await _links(tester, '（见 D:/ai/x/y.png）。', autolinkPaths: true),
      <String>['D:/ai/x/y.png'],
    );
    expect(
      await _links(tester, '就是 D:/ai/x/y.png，看下。', autolinkPaths: true),
      <String>['D:/ai/x/y.png'],
    );
  });

  testWidgets('相对片段、没有扩展名的盘符路径、版本号都不成链', (tester) async {
    final links = await _links(
      tester,
      '开关写 and/or，工作目录 C:/setup，还有 v1.2.3 这种版本号。',
      autolinkPaths: true,
    );

    expect(links, isEmpty);
  });

  testWidgets('拒绝 URL 里的 //（不是 POSIX 绝对路径）', (tester) async {
    final links = await _links(
      tester,
      '见 https://example.com/a/b.png',
      autolinkPaths: true,
    );

    // URL 自己那条由 autolink 负责，这里只要求路径分支别再认一遍。
    expect(links.where((u) => u.startsWith('//')), isEmpty);
  });

  testWidgets('两个开关互不牵连：关 URL 自动链接，路径照样成链', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    final context = tester.element(find.byType(Scaffold));
    final spans = autolinkSpans(
      context,
      '看 D:/ai/x/z.png 与 https://example.com/a',
      const GptMarkdownConfig(
        autolink: false,
        autolinkPaths: true,
        style: TextStyle(),
      ),
    );
    final urls = spans.whereType<LinkTextSpan>().map((s) => s.url).toList();

    expect(urls, <String>['D:/ai/x/z.png']);
  });

  testWidgets('只开 URL 自动链接时，路径不链', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    final context = tester.element(find.byType(Scaffold));
    final spans = autolinkSpans(
      context,
      '看 D:/ai/x/z.png',
      const GptMarkdownConfig(style: TextStyle()),
    );
    final urls = spans.whereType<LinkTextSpan>().map((s) => s.url).toList();

    expect(urls, isEmpty);
  });
}
