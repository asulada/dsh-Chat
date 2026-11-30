/// 交付卡/产物卡打开文件时的路径补全（2026-12-01 真机「文件读取失败」）。
///
/// 桥的 `/roots/resolve` 只收绝对路径，相对路径回 400 `PATH_NOT_ABSOLUTE`；
/// 而内核 `present` 工具给的常是相对会话 cwd 的路径，卡片点开就失败。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/ui/file_open.dart';

void main() {
  group('absolutizeWorkspacePath', () {
    test('已经是绝对路径：只统一斜杠，不拼 cwd', () {
      expect(
        absolutizeWorkspacePath(r'D:\ai\短剧\out\x.png', r'E:\other'),
        'D:/ai/短剧/out/x.png',
      );
      expect(absolutizeWorkspacePath('/home/me/x.png', '/home/me'), '/home/me/x.png');
    });

    test('相对路径：拼到会话 cwd 后面（cwd 结尾斜杠会被吃掉）', () {
      expect(
        absolutizeWorkspacePath('out/crops/x.png', r'D:\ai\短剧\参考视频测试'),
        'D:/ai/短剧/参考视频测试/out/crops/x.png',
      );
      expect(
        absolutizeWorkspacePath('out/crops/x.png', 'D:/ai/短剧/参考视频测试/'),
        'D:/ai/短剧/参考视频测试/out/crops/x.png',
      );
    });

    test('相对路径但没有 cwd：原样返回（让桥给出准确错误码）', () {
      expect(absolutizeWorkspacePath('out/x.png', null), 'out/x.png');
      expect(absolutizeWorkspacePath('out/x.png', ''), 'out/x.png');
    });

    test('相对路径里的反斜杠先归一，避免拼出混合分隔符', () {
      expect(
        absolutizeWorkspacePath(r'out\crops\x.png', 'D:/ai/short'),
        'D:/ai/short/out/crops/x.png',
      );
    });
  });
}
