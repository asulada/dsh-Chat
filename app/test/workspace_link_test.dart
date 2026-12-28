// 消息内「工作区文件链接」的判定与解析（ui/workspace_link.dart）。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/media_fullscreen.dart';
import 'package:dshchat/ui/md_viewer.dart';
import 'package:dshchat/ui/workspace_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('workspacePathOf', () {
    test('http/https 不归本模块', () {
      expect(workspacePathOf('https://example.com/a.md'), isNull);
      expect(workspacePathOf('http://x/y.txt'), isNull);
    });

    test('绝对路径直接用', () {
      expect(
        workspacePathOf('/media/wangke/OFFICE/workspace/README.md'),
        '/media/wangke/OFFICE/workspace/README.md',
      );
    });

    test('file:// 去掉 scheme', () {
      // Windows 上 Dart 的 Uri.toFilePath() 会把 file:///tmp/a.md 转成
      // \tmp\a.md —— 解析时反斜杠已归一成正斜杠，两种平台都该给 /tmp/a.md。
      expect(workspacePathOf('file:///tmp/a.md'), '/tmp/a.md');
    });

    test('Windows 盘符绝对路径不拼 cwd（2026-12-04 真机）', () {
      expect(
        workspacePathOf(
          r'D:\ai\dsh-Chat\AGENTS.md',
          cwd: r'D:\ai\dsh-Chat',
        ),
        'D:/ai/dsh-Chat/AGENTS.md',
      );
      expect(
        workspacePathOf('D:/ai/dsh-Chat/AGENTS.md', cwd: '/w'),
        'D:/ai/dsh-Chat/AGENTS.md',
      );
    });

    test('相对路径要拼 cwd，且必须命中可读扩展名', () {
      expect(
        workspacePathOf('docs/README.md', cwd: '/w'),
        '/w/docs/README.md',
      );
      // 不在白名单里的扩展名不当文件
      expect(workspacePathOf('docs/a.unknownext', cwd: '/w'), isNull);
      // 没有 cwd 就不猜
      expect(workspacePathOf('docs/README.md'), isNull);
    });

    test('行尾标点剥掉', () {
      expect(workspacePathOf('/w/a.md.'), '/w/a.md');
      expect(workspacePathOf('/w/a.md)'), '/w/a.md');
    });

    test('空串与纯文字不算', () {
      expect(workspacePathOf('   '), isNull);
      expect(workspacePathOf('看看这个'), isNull);
    });

    group('Windows 绝对路径（2026-12-02 真机）', () {
      test('盘符 + 反斜杠：原样认绝对，不再拼 cwd', () {
        expect(
          workspacePathOf(
            r'D:\Programs\Toonflow-app\data\.tmp\h3test\out\cmp3.png',
            cwd: r'D:\ai\proj',
          ),
          'D:/Programs/Toonflow-app/data/.tmp/h3test/out/cmp3.png',
        );
      });

      test('盘符 + 正斜杠', () {
        expect(
          workspacePathOf('D:/x/docs/a.md', cwd: '/w'),
          'D:/x/docs/a.md',
        );
      });

      test('UNC 路径', () {
        expect(
          workspacePathOf(r'\\server\share\docs\a.md'),
          '//server/share/docs/a.md',
        );
      });

      test('没有扩展名的 Windows 绝对路径仍当文件', () {
        expect(workspacePathOf(r'D:\x\docs\a.unknownext'), 'D:/x/docs/a.unknownext');
      });

      test('盘符前多一个斜杠：去掉它（与 md_image 同口径）', () {
        expect(
          workspacePathOf('/d:/Programs/Toonflow-app/docs/plan.md'),
          'd:/Programs/Toonflow-app/docs/plan.md',
        );
        expect(
          workspacePathOf(r'/D:\Programs\docs\a.md', cwd: '/w'),
          'D:/Programs/docs/a.md',
        );
        // 真 POSIX 路径 / 无冒号形态不受影响。
        expect(workspacePathOf('/srv/docs/a.md'), '/srv/docs/a.md');
        expect(workspacePathOf('/d/docs/a.md'), '/d/docs/a.md');
      });
    });

    group('视频/音频链接（2026-12-28 真机：点视频名字转圈后卡死）', () {
      test('绝对与相对的视频/音频路径都认', () {
        expect(
          workspacePathOf(r'D:\w\out\S02-单镜-轮流说话.mp4', cwd: '/w'),
          'D:/w/out/S02-单镜-轮流说话.mp4',
        );
        expect(
          workspacePathOf('out/S02-单镜-轮流说话.mp4', cwd: '/w'),
          '/w/out/S02-单镜-轮流说话.mp4',
        );
        expect(workspacePathOf('out/配音.mp3', cwd: '/w'), '/w/out/配音.mp3');
        expect(workspacePathOf('out/配音.wav', cwd: '/w'), '/w/out/配音.wav');
        // 普通图片不是文本也不是音视频，相对路径照旧不认。
        expect(workspacePathOf('out/shot.png', cwd: '/w'), isNull);
      });

      test('isPlayableWorkspacePath 只认视频/音频', () {
        expect(isPlayableWorkspacePath('a/b.mp4'), isTrue);
        expect(isPlayableWorkspacePath('a/b.MP4'), isTrue);
        expect(isPlayableWorkspacePath('a/b.mkv'), isTrue);
        expect(isPlayableWorkspacePath('a/b.mp3'), isTrue);
        expect(isPlayableWorkspacePath('a/b.md'), isFalse);
        expect(isPlayableWorkspacePath('a/b.txt'), isFalse);
        expect(isPlayableWorkspacePath('a/b.png'), isFalse);
        expect(isPlayableWorkspacePath('a/b.unknownext'), isFalse);
      });

      testWidgets('正文点视频路径：不进 MdViewerPage（不再白底转圈）', (tester) async {
        final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
        final colors = DsColors(false);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => openWorkspacePath(
                    context,
                    state,
                    r'D:\w\S02-单镜-轮流说话.mp4',
                    colors: colors,
                  ),
                  child: const Text('点我'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('点我'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // 修复前这里就是 MdViewerPage（白色底 + 标题 + 转圈，随后 OOM 卡死）。
        expect(find.byType(MdViewerPage), findsNothing);
        // 走了文件入口：要么内嵌播放器可用时直接进视频播放页，要么先给
        // 「正在打开…」/读取失败的反馈（测试机 HTTP 是假的 400，很快落到失败提示）。
        final routed =
            find.byType(FullscreenVideoPage).evaluate().isNotEmpty ||
            find.textContaining('正在打开').evaluate().isNotEmpty ||
            find.textContaining('文件读取失败').evaluate().isNotEmpty ||
            find.textContaining('打开失败').evaluate().isNotEmpty;
        expect(routed, isTrue, reason: '视频链接应经 openWorkspaceFile 分流');
        await tester.pump(const Duration(seconds: 31));
        await tester.pumpAndSettle();
      });

      testWidgets('正文点 .md 链接：仍进 MdViewerPage', (tester) async {
        final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
        final colors = DsColors(false);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => openWorkspacePath(
                    context,
                    state,
                    'D:/w/README.md',
                    colors: colors,
                  ),
                  child: const Text('点我'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('点我'));
        await tester.pump();
        await tester.pump();
        expect(find.byType(MdViewerPage), findsOneWidget);
        await tester.pumpAndSettle();
      });
    });
  });
}
