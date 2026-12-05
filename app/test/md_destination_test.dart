/// 链接 / 图片目标串的转义口径（2026-12-02 真机回归）。
///
/// 现场：助手回复里写 `![三版全帧](<D:\…\data\.tmp\h3test\out\cmp3.png>)`，
/// 客户端显示「文件不在授权目录内」。根因不在授权，而在解析：CommonMark 把
/// `\.` 当转义吃掉，`data\.tmp` 变成 `data.tmp`，于是拿一个不存在的路径去
/// 取字节，桥回 404。修法见 vendor/gpt_markdown 的 `unescapeDestination`。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/plusparse/plusparse.dart';

/// 按文档顺序收集段落里的图片 / 链接目标串。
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
  group('Windows 绝对路径的反斜杠原样保留', () {
    test('尖括号形式（真机现场那条）', () {
      expect(
        _targets(
          r'![三版全帧](<D:\Programs\Toonflow-app\data\.tmp\h3test\out\cmp3.png>)',
        ),
        [r'D:\Programs\Toonflow-app\data\.tmp\h3test\out\cmp3.png'],
      );
    });

    test('不带尖括号', () {
      expect(
        _targets(r'![a](D:\x\data\.tmp\out\a.png)'),
        [r'D:\x\data\.tmp\out\a.png'],
      );
    });

    test(r'UNC 路径（\\server\share）', () {
      expect(
        _targets(r'![a](<\\server\share\data\.tmp\a.png>)'),
        [r'\\server\share\data\.tmp\a.png'],
      );
    });

    test('链接定义里的 Windows 路径', () {
      expect(
        _targets('![a][r]\n\n[r]: <D:\\x\\data\\.tmp\\a.png>'),
        [r'D:\x\data\.tmp\a.png'],
      );
    });

    test('中文与空格（不在转义集里，本来就不该动）', () {
      expect(
        _targets(r'![图](<D:\工作\我的 项目\.cache\a.png>)'),
        [r'D:\工作\我的 项目\.cache\a.png'],
      );
    });
  });

  group('非 Windows 目标串仍按 CommonMark 反转义', () {
    test('网址里的反斜杠转义照旧生效', () {
      expect(_targets(r'[a](https://e.com/a\*b)'), ['https://e.com/a*b']);
    });

    test('相对路径照旧反转义', () {
      expect(_targets(r'[a](docs/a\*b.md)'), ['docs/a*b.md']);
    });

    test('普通图片路径不受影响', () {
      expect(_targets('![x](app/build/shots/x.png)'), ['app/build/shots/x.png']);
    });
  });
}
