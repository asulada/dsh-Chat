/// 长回复滑进视口时不重解析 markdown（2026-12-13 用户反馈「有工具执行过程
/// 滑动查看比较卡顿」）。
///
/// `gpt_markdown` 在 build 里解析整段文本，`SliverList` 滚动会反复回收重建行；
/// 现在非流式正文按「文本 + 主题 + 开关」缓存整棵子树，命中时返回**同一个
/// widget 实例**，Flutter 直接跳过重建（连解析都不做）。
library;

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/md_cache.dart';
import 'package:dshchat/ui/md_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _colors = DsColors(false);

Widget _view(String text, {bool streaming = false}) => MaterialApp(
  home: Scaffold(
    body: DsMarkdownView(text: text, colors: _colors, streaming: streaming),
  ),
);

void main() {
  setUp(DsMarkdownCache.instance.clear);

  testWidgets('同一段非流式正文重复渲染命中缓存（返回同一 widget 实例）', (tester) async {
    final a = DsMarkdownView(text: '# 标题\n\n**粗** 正文', colors: _colors);
    final b = DsMarkdownView(text: '# 标题\n\n**粗** 正文', colors: _colors);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: a)));
    final built = DsMarkdownCache.instance.builds;
    expect(built, 1, reason: '首次构建要真正解析一次');

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: b)));
    expect(
      DsMarkdownCache.instance.builds,
      built,
      reason: '同文本第二次渲染必须命中缓存，不再解析',
    );
    expect(DsMarkdownCache.instance.length, 1);
  });

  testWidgets('流式正文不走缓存（每帧文本都在变）', (tester) async {
    await tester.pumpWidget(_view('流式一', streaming: true));
    await tester.pumpWidget(_view('流式二', streaming: true));
    expect(DsMarkdownCache.instance.builds, 0);
    expect(DsMarkdownCache.instance.length, 0);
  });

  test('LRU 有上限，且最近使用的不会被淘汰', () {
    final cache = DsMarkdownCache.instance;
    for (var i = 0; i < DsMarkdownCache.maxEntries + 5; i++) {
      cache.put('k$i', () => const SizedBox());
    }
    expect(cache.length, DsMarkdownCache.maxEntries);
    final before = cache.builds;
    cache.put('k${DsMarkdownCache.maxEntries + 4}', () => const SizedBox());
    expect(cache.builds, before, reason: '最后写入的键仍在缓存里');
  });
}
