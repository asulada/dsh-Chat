/// 输入条待发送图片回归（真机反馈 2026-11-17 + 2026-11-30）：
///
/// - 2026-11-17：文件名过长时 Chip 一路撑宽，把右侧「+」与发送钮挤出 Row
///   （表现为「长文件名盖住发送键、发不出去」）。
/// - 2026-11-30：改成缩略图后，长文件名根本不上屏，风险变成「一张图就把
///   输入区撑破」或「发送键被挤掉」——本用例守这两条底线。
///
/// 现状（composer_images.dart）：输入区上方独立一行，每张图是
/// `DsSpacing.composerImageThumb` 见方的圆角缩略图（`Image.memory` +
/// `BoxFit.cover`），右上角一颗 `Icons.close` 删除键；文件名只挂在 `Tooltip`
/// 里（长按可见、读屏可读），不进画面。
///
/// 本用例走真实选图链路（mock host/platform 通道 + 真实临时文件）验证：
/// ①无 RenderFlex 溢出异常；②缩略图边长就是 token 值；③发送钮仍在屏内可点；
/// ④点右上角叉能清掉这张图。
library;

import 'dart:io';

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 100 字符的 ASCII 文件名（模拟相机/微信转存的长名；纯 ASCII 最容易撑宽）。
const _longName =
    'this_is_a_very_long_picked_image_file_name_from_the_camera_roll_'
    'that_used_to_cover_the_send_button_20261117.png';

/// 逻辑屏宽（360dp × 3.0 = 1080px，与 md_view_test 同口径）。
const _screenWidth = 360.0;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late File imageFile;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 临时文件放 build/ 下（已 gitignore；宪法禁 /tmp）。
    tmpDir = Directory('build/composer-image-name-test')
      ..createSync(recursive: true);
    // 真实 PNG 头 + 少量填充，够 pickComposerImage 读字节做 base64。
    // 解码会失败（不是完整 PNG），缩略图退成占位图标——正好把 errorBuilder
    // 那条路也走一遍，且不能因此抛异常。
    imageFile = File('${tmpDir.path}/$_longName');
    imageFile.writeAsBytesSync(<int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG 魔数
      ...List<int>.filled(64, 0),
    ]);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('host/platform'), null);
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  Future<void> pumpComposer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('host/platform'),
          (method) => method.method == 'pickImage'
              ? Future<Map<String, Object>>.value(<String, Object>{
                  'path': imageFile.path,
                  'name': _longName,
                  'mediaType': 'image/png',
                })
              : null,
        );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Composer(
            colors: DsColors(false),
            onSend: (_) {},
            onSendWithImages: (_, _) {},
            onCancel: () {},
            onCommand: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// 点加图钮走完整链路（读文件是真实 IO，必须 runAsync 才能完成）。
  Future<void> pickLongNamedImage(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.add));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    // 2026-11-22 起「+」先弹附件面板，点「相册」才走原来的选图通路。
    await tester.runAsync(() async {
      await tester.tap(find.text('相册'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
  }

  group('输入条长文件名不挤掉发送键（2026-11-17 真机反馈）', () {
    testWidgets('长文件名不出现在画面、缩略图吃 token 尺寸、发送键仍在屏内', (tester) async {
      await pumpComposer(tester);
      await pickLongNamedImage(tester);

      // 图片已挂上：缩略图以 Tooltip（文件名）标记存在。
      expect(find.byTooltip(_longName), findsOneWidget);
      // 文件名不再上屏（缩略图本身就是「哪张图」）。
      expect(find.text(_longName), findsNothing);

      // ① 没有任何布局溢出（旧实现这里会抛 RenderFlex overflow）。
      expect(tester.takeException(), isNull);

      // ② 缩略图边长 = token，不会随文件名长度变化。
      final thumbSize = tester.getSize(find.byTooltip(_longName));
      expect(thumbSize.width, DsSpacing.composerImageThumb);
      expect(thumbSize.height, DsSpacing.composerImageThumb);

      // ③ 发送键（有图 + 空文本 → send 态实心箭头）仍在屏内、可点。
      final sendIcon = find.byIcon(Icons.arrow_upward);
      expect(sendIcon, findsOneWidget);
      final sendRect = tester.getRect(sendIcon);
      expect(sendRect.right, lessThanOrEqualTo(_screenWidth));
      expect(sendRect.left, greaterThanOrEqualTo(0.0));

      await tester.tap(sendIcon);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('点缩略图右上角的叉可清掉待发送图片', (tester) async {
      await pumpComposer(tester);
      await pickLongNamedImage(tester);
      expect(find.byTooltip(_longName), findsOneWidget);

      // 删除键只属于这张缩略图：在它的 Tooltip 子树里找 Icons.close。
      final closeBtn = find.descendant(
        of: find.byTooltip(_longName),
        matching: find.byIcon(Icons.close),
      );
      expect(closeBtn, findsOneWidget);
      await tester.tap(closeBtn);
      await tester.pumpAndSettle();

      expect(find.byTooltip(_longName), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
