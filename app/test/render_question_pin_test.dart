// 钉住提问卡的离屏渲染（不装机看排版）：输出 ref/question-pin-preview.png。
//
// 和 render_md_test.dart 同一套路：真机没在手边时用它检查字号、圆角、内边距、
// 省略号落点；换成 token 后重跑这张图，diff 一眼就能看出间距动没动。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/pinned_question.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _question =
    '帮我把这个仓库的 CI 改成只在 main 上跑 analyze 和 test，'
    '顺便看一下为什么鸿蒙的 hap 构建要加 --no-codesign，'
    '还有 release 里那个 patched SDK 到底该放哪一层目录。';

/// 一条真装不下限高的长提问：用来看「限高内滚」那一档。
final _longQuestion = List.filled(12, _question).join();

/// 把系统黑体注册成默认族，让 PNG 里能看清汉字。
///
/// 测试环境只带 Ahem 占位字形（整张图全是方框，看不出字号和内边距）。
/// 注册成 `Roboto` 是因为框架的默认族就是它；没有这个字体文件（CI/Linux）
/// 就跳过——图会退化成方框，但断言只关心文件写出来了。
Future<void> _loadCjkFont() async {
  final file = File(r'C:\Windows\Fonts\simhei.ttf');
  if (!file.existsSync()) return;
  final bytes = file.readAsBytesSync();
  final loader = FontLoader('Roboto')
    ..addFont(Future.value(ByteData.view(bytes.buffer)));
  await loader.load();
}

void main() {
  testWidgets('导出钉住提问卡 PNG（折叠 + 展开）', (tester) async {
    // 同 render_md_test.dart：吞掉 teardown 期间的 fontsChange 系统消息。
    const BasicMessageChannel<dynamic>(
      'flutter/system',
      JSONMessageCodec(),
    ).setMessageHandler((message) async {});
    tester.view.physicalSize = const Size(1080, 1200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await _loadCjkFont();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFFFFFFFF),
          body: RepaintBoundary(
            child: Container(
              width: 360,
              color: const Color(0xFFFFFFFF),
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.screenPad,
                vertical: DsSpacing.chatListTopGap,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '折叠态（提问滑出视口后常驻）',
                    style: TextStyle(fontSize: 11, color: Color(0xFF8A8F99)),
                  ),
                  const SizedBox(height: 6),
                  PinnedQuestionCard(
                    text: _question,
                    colors: const DsColors(false),
                    expanded: false,
                    maxExpandedHeight: 0,
                    onToggle: () {},
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '展开态（点一下看全文）',
                    style: TextStyle(fontSize: 11, color: Color(0xFF8A8F99)),
                  ),
                  const SizedBox(height: 6),
                  PinnedQuestionCard(
                    text: _question,
                    colors: const DsColors(false),
                    expanded: true,
                    maxExpandedHeight: 160,
                    onToggle: () {},
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '展开态·超长提问（装不下才在限高内滚，拖得动）',
                    style: TextStyle(fontSize: 11, color: Color(0xFF8A8F99)),
                  ),
                  const SizedBox(height: 6),
                  PinnedQuestionCard(
                    text: _longQuestion,
                    colors: const DsColors(false),
                    expanded: true,
                    maxExpandedHeight: 96,
                    onToggle: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final boundary = tester.firstRenderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first,
    );
    late final ByteData? bytes;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    });
    final refDir = Directory('../ref');
    expect(refDir.existsSync(), isTrue, reason: 'ref/ 应随仓库分发');
    final out = File('${refDir.path}/question-pin-preview.png');
    out.writeAsBytesSync(bytes!.buffer.asUint8List());
    expect(out.existsSync(), isTrue);
  });
}
