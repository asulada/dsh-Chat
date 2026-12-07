import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dshchat/bridge/gateway_events.dart';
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

      test('盘符前多一个斜杠：去掉它（2026-12-07 真机日志 FILE_404）', () {
        // 正文里写的是 `/D:/Programs/…`：桥把首个 `/` 当「当前盘根」，
        // 拼出 `C:\d:\Programs\…`，于是永远 404。
        expect(
          workspaceImagePathOf(
            '/d:/Programs/Toonflow-app/docs/测试存档文件/ff_provider_ref.jpg',
          ),
          'd:/Programs/Toonflow-app/docs/测试存档文件/ff_provider_ref.jpg',
        );
        // 反斜杠版本：归一成正斜杠后同样去掉前导斜杠。
        expect(
          workspaceImagePathOf(r'/D:\Programs\shots\a.png'),
          'D:/Programs/shots/a.png',
        );
        // 真的 POSIX 绝对路径不受影响。
        expect(workspaceImagePathOf('/srv/shots/a.png'), '/srv/shots/a.png');
        // `/d/a.png`（没冒号）不是盘符，原样留着。
        expect(workspaceImagePathOf('/d/shots/a.png'), '/d/shots/a.png');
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

    // 2026-12-06 真机「图片一直显示取图中」：下面三条都钉住「任何情况下卡片
    // 都要落到一个可见结论」，不许停在「取图中…」，也不许点不动。
    testWidgets('取字节器抛 Error（不是 Exception）也落到卡片', (tester) async {
      await tester.pumpWidget(
        wrap(
          DsMarkdownImage(
            url: 'shots/err.png',
            colors: const DsColors(false),
            cwd: '/w/root',
            // JSON 强转失败是 TypeError、大文件是 OutOfMemoryError —— 都是 Error，
            // 早先只 catch Exception，`_loading` 就永远停在 true。
            loadBytes: (_) async => throw ArgumentError('bad json'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('取图中…'), findsNothing);
      expect(find.textContaining('取图失败'), findsOneWidget);
    });

    testWidgets('取字节器一直不回应：超时后给「取图超时」', (tester) async {
      final never = Completer<Uint8List>();
      await tester.pumpWidget(
        wrap(
          DsMarkdownImage(
            url: 'shots/hang.png',
            colors: const DsColors(false),
            cwd: '/w/root',
            loadBytes: (_) => never.future,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('取图中…'), findsOneWidget);

      await tester.pump(const Duration(seconds: 61));
      expect(find.text('取图超时'), findsOneWidget);
      expect(find.text('取图中…'), findsNothing);
    });

    testWidgets('卡片点一下强制重取：第二次拿到字节就出图', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        wrap(
          DsMarkdownImage(
            url: 'shots/retry.png',
            colors: const DsColors(false),
            cwd: '/w/root',
            loadBytes: (_) async {
              calls++;
              if (calls == 1) throw Exception('boom');
              return _png;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('取图失败'), findsOneWidget);

      await tester.tap(find.text('retry.png'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.byType(Image), findsOneWidget);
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

    // 2026-12-07 真机「路径解析失败（HTTP 429）」：一次进屏几十张图，桥的
    // 每对端 120 次/分钟配额一撞就是 429，卡片还各自立刻重来一遍。
    testWidgets('429 之后进冷却：划走再划回来不再打桥，点一下仍强制重取', (tester) async {
      DsMarkdownImage.debugResetCaches();
      addTearDown(DsMarkdownImage.debugResetCaches);
      var calls = 0;
      Widget build() => wrap(
        DsMarkdownImage(
          url: 'shots/rl.png',
          colors: const DsColors(false),
          cwd: '/w/root',
          loadBytes: (_) async {
            calls++;
            throw RequestException(
              'HTTP_429',
              '路径解析失败（HTTP 429）',
              statusCode: 429,
            );
          },
        ),
      );
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('请求太频繁，稍后再试'), findsOneWidget);

      // 重新挂载（模拟划出屏幕再划回来）：冷却期内一次请求都不发。
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('请求太频繁，稍后再试'), findsOneWidget);

      // 点一下是「我要现在就要」，绕过冷却。
      await tester.tap(find.text('rl.png'));
      await tester.pumpAndSettle();
      expect(calls, 2);
    });
  });
}
