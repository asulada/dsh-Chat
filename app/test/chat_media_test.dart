/// 助手回复里的媒体块（桥 `media-blocks-v1`，2026-11-27）：
/// content 解析、历史装配、两种渲染形态（图片占位 / 文件行）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:dshchat/bridge/content.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/bridge/media.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_media.dart';
import 'package:dshchat/ui/media_player.dart';

Map<String, dynamic> _mediaBlock(
  String path, {
  String mediaType = 'image/png',
  String? name,
}) => {
  'type': 'media',
  'mediaType': mediaType,
  'path': path,
  'name': name ?? baseNameOf(path),
};

Map<String, dynamic> _assistantEvent(List<dynamic> content, {int seq = 3}) => {
  'type': 'assistant/message',
  'seq': seq,
  'time': 1700000000000,
  'data': {
    'message': {'content': content},
  },
};

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 360, child: child)),
);

void main() {
  group('ContentParts：媒体块', () {
    test('从 content 数组里挑出 media 块，其余文本照收', () {
      final parts = ContentParts.from([
        {'type': 'text', 'text': '图在这：'},
        _mediaBlock('D:/ai/x/frame1s.png'),
        {'type': 'text', 'text': '看完了吗'},
      ]);
      expect(parts.text, '图在这：\n看完了吗');
      expect(parts.media.length, 1);
      expect(parts.media.first.path, 'D:/ai/x/frame1s.png');
      expect(parts.media.first.name, 'frame1s.png');
      expect(parts.media.first.isImage, isTrue);
      // 媒体块不能被当成正文（否则气泡里会多出一段 [null] 之类）。
      expect(parts.text.contains('frame1s'), isFalse);
    });

    test('没有 path 的块直接丢（点不开的东西不上屏）', () {
      final parts = ContentParts.from([
        {
          'type': 'media',
          'mediaType': 'image/png',
          'path': '',
          'name': 'a.png',
        },
        _mediaBlock('D:/ok.png'),
      ]);
      expect(parts.media.length, 1);
      expect(parts.media.single.path, 'D:/ok.png');
    });

    test('缺 mediaType 时按扩展名兜底', () {
      final ref = ContentMediaRef.from({
        'type': 'media',
        'path': 'D:/a/clip.mp4',
        'name': 'clip.mp4',
      });
      expect(ref.mediaType, 'video/mp4');
      expect(ref.isVideo, isTrue);
      expect(ref.kindLabel, '视频');
    });

    test('未知扩展名降级成文件，不报错', () {
      final ref = ContentMediaRef.from({
        'type': 'media',
        'path': 'D:/a/x.bin',
        'name': 'x.bin',
      });
      expect(ref.mediaType, 'application/octet-stream');
      expect(ref.kindLabel, '文件');
    });

    test('同一路径只留一条，最多 8 条（与桥上限一致）', () {
      final content = <dynamic>[
        for (var i = 0; i < 12; i++) _mediaBlock('D:/a/$i.png'),
        _mediaBlock('D:/a/3.png'), // 重复
      ];
      final refs = mediaRefsOf(content);
      expect(refs.length, maxMediaPerMessage);
      expect(refs.map((r) => r.path).toSet().length, refs.length);
    });

    test('反斜杠路径也能取到文件名（历史数据里可能有）', () {
      final ref = ContentMediaRef.from({
        'type': 'media',
        'mediaType': 'image/png',
        'path': r'C:\Users\wangke\pic\a.png',
        'name': '',
      });
      expect(ref.name, 'a.png');
    });

    test('toJson round-trip 字段相等', () {
      const ref = ContentMediaRef(
        mediaType: 'video/webm',
        path: 'D:/a/b.webm',
        name: 'b.webm',
      );
      final back = ContentMediaRef.from(ref.toJson());
      expect(back, ref);
    });
  });

  group('历史装配：只有媒体块的助手消息也要上屏', () {
    test('assistant/message 只带 media 块 → 一条 text 为空的助手消息', () {
      final page = HistoryPage.fromEvents([
        _assistantEvent([_mediaBlock('D:/ai/x/frame1s.png')]),
      ]);
      expect(page.items.length, 1);
      final msg = page.items.single;
      expect(msg.role, 'assistant');
      expect(msg.text, '');
      expect(msg.media.length, 1);
      expect(msg.media.single.path, 'D:/ai/x/frame1s.png');
    });

    test('正文 + 媒体块：同一条消息里两个都在', () {
      final page = HistoryPage.fromEvents([
        _assistantEvent([
          {'type': 'text', 'text': '图在下面'},
          _mediaBlock('D:/ai/x/a.png'),
        ]),
      ]);
      expect(page.items.single.text, '图在下面');
      expect(page.items.single.media.length, 1);
    });

    test('空 content 的 assistant/message 仍然不产生消息（老口径不变）', () {
      final page = HistoryPage.fromEvents([_assistantEvent(const [])]);
      expect(page.items, isEmpty);
    });

    test('正文块是空串时同样不产生消息', () {
      final page = HistoryPage.fromEvents([
        _assistantEvent(const [
          {'type': 'text', 'text': ''},
        ]),
      ]);
      expect(page.items, isEmpty);
    });

    test('只有空白字符的正文：老口径仍产生一条消息（ContentParts 不 trim，本批不改）', () {
      final page = HistoryPage.fromEvents([
        _assistantEvent(const [
          {'type': 'text', 'text': '   '},
        ]),
      ]);
      expect(page.items.length, 1);
      expect(page.items.single.text, '   ');
      expect(page.items.single.media, isEmpty);
    });
  });

  group('渲染', () {
    testWidgets('视频块出文件行（名称 + 类型），点击弹路径', (tester) async {
      await tester.pumpWidget(
        _host(
          DsMediaList(
            blocks: const [
              ContentMediaRef(
                mediaType: 'video/mp4',
                path: 'D:/ai/x/clip.mp4',
                name: 'clip.mp4',
              ),
            ],
            colors: const DsColors(false),
            fetcher: null,
          ),
        ),
      );
      expect(find.text('clip.mp4'), findsOneWidget);
      expect(find.textContaining('视频'), findsOneWidget);

      await tester.tap(find.text('clip.mp4'));
      await tester.pumpAndSettle();
      expect(find.text('D:/ai/x/clip.mp4'), findsOneWidget);
      expect(find.textContaining('暂不内嵌播放'), findsOneWidget);
    });

    testWidgets('图片块取不到时显示原因，不当成加载中转圈', (tester) async {
      Future<Uint8List> deny(ContentMediaRef ref) async {
        // 根外路径：桥的 roots/resolve 回 404，客户端翻成 FILE_404。
        throw RequestException('FILE_404', '文件不存在或不在授权目录内');
      }

      await tester.pumpWidget(
        _host(
          DsMediaList(
            blocks: const [
              ContentMediaRef(
                mediaType: 'image/png',
                path: 'D:/Programs/FrameGrab/frame1s.png',
                name: 'frame1s.png',
              ),
            ],
            colors: const DsColors(false),
            fetcher: deny,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('文件不存在或不在授权目录内'), findsOneWidget);
    });

    testWidgets('图片加载态与成图共用固定 260×180 盒子', (tester) async {
      final gate = Completer<Uint8List>();
      Future<Uint8List> pending(ContentMediaRef ref) => gate.future;
      await tester.pumpWidget(
        _host(
          DsMediaList(
            blocks: const [
              ContentMediaRef(
                mediaType: 'image/png',
                path: 'D:/ai/x/frame1s.png',
                name: 'frame1s.png',
              ),
            ],
            colors: const DsColors(false),
            fetcher: pending,
          ),
        ),
      );
      await tester.pump();
      final box = find.byKey(const ValueKey('media-image-box'));
      expect(tester.getSize(box), const Size(260, 180));

      gate.complete(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(tester.getSize(box), const Size(260, 180));
    });
  });
  group('markdownImageTargets / normalizeMediaPath（正文内联图片的对位口径）', () {
    test('取出 markdown 图片语法的目标，反斜杠与尖括号都认', () {
      const text =
          '前文\n![左人放大](D:\\ai\\短剧\\out\\left_1.5s.png)\n'
          '[链接](D:\\ai\\a.md) 与 ![](<D:\\a b\\x.png>)';
      final targets = markdownImageTargets(text);
      // 链接（没有感叹号）不算图片；带空格的尖括号写法也算一个目标。
      expect(targets, hasLength(2));
      expect(targets.first, r'D:\ai\短剧\out\left_1.5s.png');
      expect(targets.last, r'D:\a b\x.png');
    });

    test('路径归一后正反斜杠视作同一路径', () {
      expect(normalizeMediaPath(r'D:\ai\a.png'), 'D:/ai/a.png');
      expect(normalizeMediaPath('D:/ai/a.png'), 'D:/ai/a.png');
    });

    test('没有图片语法时返回空，不影响尾部列表', () {
      expect(markdownImageTargets('只是提到 D:\\ai\\a.png'), isEmpty);
    });
  });

  group('音频块（2026-12-29 真机：点正文下面的音频提示「手机端暂不内嵌播放」）', () {
    const audio = ContentMediaRef(
      mediaType: 'audio/flac',
      path: 'D:/Programs/Toonflow-app/.tmp/no9hook10s.flac',
      name: 'no9hook10s.flac',
    );
    const video = ContentMediaRef(
      mediaType: 'video/mp4',
      path: 'D:/ai/x/clip.mp4',
      name: 'clip.mp4',
    );
    const image = ContentMediaRef(
      mediaType: 'image/png',
      path: 'D:/ai/x/a.png',
      name: 'a.png',
    );

    test('有解析器且平台能内嵌播放：音频出播放行、视频出内嵌块、图片出图', () {
      expect(
        mediaTileKindFor(audio, hasResolver: true, inlinePlayable: true),
        MediaTileKind.audio,
      );
      expect(
        mediaTileKindFor(video, hasResolver: true, inlinePlayable: true),
        MediaTileKind.video,
      );
      expect(
        mediaTileKindFor(image, hasResolver: true, inlinePlayable: true),
        MediaTileKind.image,
      );
    });

    test('没解析器或桌面平台：音频退回文件行（点按看路径），图片不受影响', () {
      expect(
        mediaTileKindFor(audio, hasResolver: false, inlinePlayable: true),
        MediaTileKind.file,
      );
      expect(
        mediaTileKindFor(audio, hasResolver: true, inlinePlayable: false),
        MediaTileKind.file,
      );
      expect(
        mediaTileKindFor(video, hasResolver: true, inlinePlayable: false),
        MediaTileKind.file,
      );
      expect(
        mediaTileKindFor(image, hasResolver: false, inlinePlayable: false),
        MediaTileKind.image,
      );
    });

    testWidgets('桌面/测试宿主机（无内嵌播放）：音频点按仍弹路径说明，不崩', (tester) async {
      // 宿主机测试里 inlineVideoEnabled 为假（只认 android/ios/ohos），走文件行兜底。
      Future<MediaSource> deny(ContentMediaRef ref) async =>
          throw UnimplementedError();
      await tester.pumpWidget(
        _host(
          DsMediaList(
            blocks: const [audio],
            colors: const DsColors(false),
            fetcher: null,
            sourceResolver: deny,
          ),
        ),
      );
      expect(find.text('no9hook10s.flac'), findsOneWidget);
      expect(find.textContaining('点按看路径'), findsOneWidget);
      await tester.tap(find.text('no9hook10s.flac'));
      await tester.pumpAndSettle();
      expect(find.text('D:/Programs/Toonflow-app/.tmp/no9hook10s.flac'), findsOneWidget);
      expect(find.textContaining('暂不内嵌播放'), findsOneWidget);
    });
  });
}
