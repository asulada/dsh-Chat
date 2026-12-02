/// 链接 / 图片目标串的转义口径（2026-12-02 真机回归）。
///
/// 现场：助手回复里写 `![三版全帧](<D:\…\data\.tmp\h3test\out\cmp3.png>)`，
/// 客户端显示「文件不在授权目录内」。根因不在授权，而在解析：CommonMark 把
/// `\.` 当转义吃掉，`data\.tmp` 变成 `data.tmp`，于是拿一个不存在的路径去
/// 取字节，桥回 404。修法见 vendor/gpt_markdown 的 `unescapeDestination`。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/plusparse/plusparse.dart';

/// 按文档顺序收集第一个段落里的图片 / 链接目标串。
List<String> _targets(String markdown) {
  final doc = Plusparse.parse(markdown);
  final out = <String>[];
  for (final block in doc.children) {
    if (block is! MdParagraph) continue;
    for (final inline in block.children) {
      if (inline is MdImage) out.add(inline.url);
      if (inline is MdLink) out.add(inline.url);
    }
  }
  return out;
}

void main() {
  test('Windows 绝对路径里的反斜杠原样保留（尖括号形式）', () {
    expect(
      _targets(r'![三版全帧](<D:\Programs\Toonflow-app\data\.tmp\h3test\out\cmp3.png>)'),
      [r'D:\Programs\Toonflow-app\data\.tmp\h3test\out\cmp3.png'],
    );
  });

  test('Windows 绝对路径里的反斜杠原样保留（不带尖括号）', () {
    expect(
      _targets(r'![a](D:\x\data\.tmp\out\a.png)'),
      [r'D:\x\data\.tmp\out\a.png'],
    );
  });

  test('UNC 路径同样保留反斜杠', () {
    expect(
      _targets(r'![a](<\\server\share\data\.tmp\a.png>)'),
      [r'\\server\share\data\.tmp\a.png'],
    );
  });

  test('链接定义里的 Windows 路径也保留', () {
    expect(
      _targets('![a][r]\n\n[r]: <D:\\x\\data\\.tmp\\a.png>'),
      [r'D:\x\data\.tmp\a.png'],
    );
  });

  test('非 Windows 目标串仍按 CommonMark 反转义', () {
    expect(_targets(r'[a](https://e.com/a\*b)'), ['https://e.com/a*b']);
    expect(_targets(r'[a](docs/a\*b.md)'), ['docs/a*b.md']);
  });

  test('中文标点与空格不在转义集里，路径照旧', () {
    expect(
      _targets(r'![图](<D:\工作\我的 项目\.cache\a.png>)'),
      [r'D:\工作\我的 项目\.cache\a.png'],
    );
  });
}
