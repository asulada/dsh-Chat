import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/md_image.dart';

/// 1×1 透明 PNG（工作区取字节的假数据）。
final Uint8List _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  group('workspaceImagePathOf：把正文里的图片地址分类', () {
    test('网络图不归本地管（交给 Image.network）', () {
      expect(workspaceImagePathOf('https://x.test/a.png'), isNull);
      expect(workspaceImagePathOf('HTTP://x.test/a.png'), isNull);
    });

    test('data: 不归本地管', () {
      expect(workspaceImagePathOf('data:image/png;base64,AAAA'), isNull);
    });

    test('绝对路径直接可用', () {
      expect(
        workspaceImagePathOf('/media/w/A/shot.png', cwd: '/media/w/A'),
        '/media/w/A/shot.png',
      );
    });

    test('相对路径按会话 cwd 拼（这是本次修复的主场景）', () {
      expect(
        workspaceImagePathOf(
          'app/build/shots/vivo-home.png',
          cwd: '/media/w/OFFICE/workspace/dsh-Chat',
        ),
        '/media/w/OFFICE/workspace/dsh-Chat/app/build/shots/vivo-home.png',
      );
    });

    test('cwd 末尾带斜杠时不出现双斜杠', () {
      expect(
        workspaceImagePathOf('a/b.png', cwd: '/media/w/A/'),
        '/media/w/A/a/b.png',
      );
    });

    test('cwd 缺失时相对路径放弃（不猜）', () {
      expect(workspaceImagePathOf('a/b.png'), isNull);
    });

    test('file:// 去掉 scheme', () {
      expect(
        workspaceImagePathOf('file:///media/w/A/x.jpeg'),
        '/media/w/A/x.jpeg',
      );
    });

    test('非图片扩展名不抢（.md 走全屏查看页）', () {
      expect(workspaceImagePathOf('docs/plan.md', cwd: '/w'), isNull);
      expect(workspaceImagePathOf('/w/src/a.dart'), isNull);
    });

    test('行尾标点被剔掉', () {
      expect(
        workspaceImagePathOf('shots/a.png)。', cwd: '/w'),
        '/w/shots/a.png',
      );
    });

    test('大小写扩展名也认', () {
      expect(workspaceImagePathOf('shots/A.PNG', cwd: '/w'), '/w/shots/A.PNG');
    });

    group('Windows 绝对路径（2026-12-02 真机）', () {
      test('盘符 + 反斜杠：认绝对并归一到正斜杠', () {
        expect(
          workspaceImagePathOf(
            r'D:\Programs\Toonflow-app\data\.tmp\h3test\out\cmp3.png',
            cwd: r'D:\ai\proj',
          ),
          'D:/Programs/Toonflow-app/data/.tmp/h3test/out/cmp3.png',
        );
      });

      test('盘符 + 正斜杠', () {
        expect(
          workspaceImagePathOf('D:/x/shots/a.png', cwd: '/w'),
          'D:/x/shots/a.png',
        );
      });

      test('UNC 路径', () {
        expect(
          workspaceImagePathOf(r'\\server\share\shots\a.png'),
          '//server/share/shots/a.png',
        );
      });

      test('Windows 相对路径仍按 cwd 拼，且 cwd 也归一', () {
        expect(
          workspaceImagePathOf('shots\\a.png', cwd: r'D:\ai\proj'),
          'D:/ai/proj/shots/a.png',
        );
      });
    });
  });

  group('DsMarkdownImage', () {
    Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(body: Center(child: child)),
    );

    testWidgets('工作区路径：调注入的取字节器并渲染出来', (tester) async {
      final asked = <String>[];
      await tester.pumpWidget(
        wrap(
          DsMarkdownImage(
            url: 'shots/a.png',
            colors: const DsColors(false),
            cwd: '/w/root',
            loadBytes: (path) async {
              asked.add(path);
              return _png;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(asked, ['/w/root/shots/a.png']);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('取不到字节时给文件卡（不裂图），并显示文件名', (tester) async {
      await tester.pumpWidget(
        wrap(
          DsMarkdownImage(
            url: 'shots/broken.png',
            colors: const DsColors(false),
            cwd: '/w/root',
            loadBytes: (_) async => throw Exception('boom'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.text('broken.png'), findsOneWidget);
      expect(find.text('取图失败'), findsOneWidget);
    });

    testWidgets('没有取字节器也给卡片（比如老会话拿不到 cwd）', (tester) async {
      await tester.pumpWidget(
        wrap(
          DsMarkdownImage(
            url: 'shots/c.png',
            colors: const DsColors(false),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.text('待定位工作目录'), findsOneWidget);
    });

    testWidgets('cwd 后到也能补上：didUpdateWidget 重算路径并加载', (tester) async {
      final asked = <String>[];
      Widget build(String? cwd) => wrap(
        DsMarkdownImage(
          url: 'shots/late.png',
          colors: const DsColors(false),
          cwd: cwd,
          loadBytes: (p) async {
            asked.add(p);
            return _png;
          },
        ),
      );
      await tester.pumpWidget(build(null));
      await tester.pumpAndSettle();
      expect(asked, isEmpty);
      expect(find.text('待定位工作目录'), findsOneWidget);

      await tester.pumpWidget(build('/w/root'));
      await tester.pumpAndSettle();
      expect(asked, ['/w/root/shots/late.png']);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('data: 内联图直接解码', (tester) async {
      await tester.pumpWidget(
        wrap(
          DsMarkdownImage(
            url: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==',
            colors: const DsColors(false),
          ),
        ),
      );
      await tester.pump();
      // 字节解出来就交给 Image.memory（内容是否为合法 PNG 由 Flutter 决定）。
      expect(find.byType(Image), findsOneWidget);
    });
  });
}
