// 「视频/音频文件行点下去没反应」的回归单测（2026-12-09 鸿蒙真机反馈）。
//
// 症状：鸿蒙没有 video_player 实现，视频块降级成文件行，文案写着
// 「点按查看路径」，实际 onTap 是 null —— 点下去既不放也不弹系统播放器。
// 修法：没有内嵌解码器时把视频/音频行接到 openWorkspaceFile（系统「打开方式」）。
//
// 测试环境是 linux，`inlineVideoEnabled` 恰好为 false，走的就是鸿蒙那条分支。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/media.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_media.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('视频文件行的点按已接上系统播放', (tester) async {
    final fetcher = MediaFetcher(gateway: GatewayClient(baseUrl: 'http://127.0.0.1:1'));
    await tester.pumpWidget(
      _wrap(
        DsMediaList(
          blocks: const [
            ContentMediaRef(
              mediaType: 'video/mp4',
              path: '/work/sess/out/clip.mp4',
              name: 'clip.mp4',
            ),
          ],
          fetcher: fetcher,
          colors: DsColors(false),
        ),
      ),
    );
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.text('视频 · 点按用系统播放器打开'), findsOneWidget);
    final ink = tester.widget<InkWell>(
      find.ancestor(of: find.text('clip.mp4'), matching: find.byType(InkWell)).first,
    );
    expect(ink.onTap, isNotNull);
  });

  testWidgets('音频文件行同样可交给系统', (tester) async {
    final fetcher = MediaFetcher(gateway: GatewayClient(baseUrl: 'http://127.0.0.1:1'));
    await tester.pumpWidget(
      _wrap(
        DsMediaList(
          blocks: const [
            ContentMediaRef(
              mediaType: 'audio/mpeg',
              path: '/work/sess/out/take.mp3',
              name: 'take.mp3',
            ),
          ],
          fetcher: fetcher,
          colors: DsColors(false),
        ),
      ),
    );
    expect(find.text('音频 · 点按用系统播放器打开'), findsOneWidget);
    final ink = tester.widget<InkWell>(
      find.ancestor(of: find.text('take.mp3'), matching: find.byType(InkWell)).first,
    );
    expect(ink.onTap, isNotNull);
  });
}
