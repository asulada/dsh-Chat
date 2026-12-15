/// markdown 渲染结果的进程内缓存（2026-12-13 用户反馈「有工具执行过程时
/// 滑动查看比较卡顿」）。
///
/// `gpt_markdown` 在 build 里把整段文本解析成部件树 —— 长回复（尤其带代码块/
/// 表格）每次滑进视口都要重解析一遍，`SliverList` 滚动时反复回收再建，帧就掉了。
/// 这里按「文本 + 主题 + 渲染开关」缓存**已经建好的整棵子树**：
/// 命中时返回**同一个 widget 实例**，Flutter 的 `updateChild` 见到
/// `child.widget == newWidget` 会直接跳过重建，连解析都不做。
///
/// 只缓存非流式（流式文本每帧都变，缓存毫无意义还会把 LRU 挤爆）。
/// 键里不带宽度：markdown 子树不依赖宽度（换行由 RenderParagraph 按约束算），
/// 折叠/宽窗切换时同一份子树仍然正确。
library;

import 'package:material_ui/material_ui.dart';

class DsMarkdownCache {
  DsMarkdownCache._();

  static final DsMarkdownCache instance = DsMarkdownCache._();

  /// 最多缓存多少段正文；超出按最久未用淘汰（一条会话常见几十条）。
  static const maxEntries = 32;

  final _entries = <String, Widget>{};

  /// 真正构造 markdown 子树的次数（测试与自查用）。
  int builds = 0;

  int get length => _entries.length;

  /// 取缓存，未命中则 `create()` 构造并存入。
  Widget put(String key, Widget Function() create) {
    final hit = _entries.remove(key);
    if (hit != null) {
      _entries[key] = hit; // 移到队尾 = 最近使用
      return hit;
    }
    final built = create();
    builds += 1;
    _entries[key] = built;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    return built;
  }

  void clear() {
    _entries.clear();
    builds = 0;
  }
}
