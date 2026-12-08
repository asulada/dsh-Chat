/// 输入条待发送图片的版式回归。
///
/// 2026-11-17 的真机反馈是「长文件名盖住发送键、发不出去」：当时待发图是
/// 输入条第二行里的**文件名 chip**，无宽度上限的 Chip 把右侧加图钮与发送钮
/// 挤出 Row。
/// 2026-12-03 又反馈「预览图太小 / 不好点，一点就删除了」：待发图改成输入条
/// **上方**的缩略图带（`composer_images.dart`），文件名不再上屏，所以「长名
/// 撑宽」这条老病根直接没了 —— 本用例改成守新契约：
/// ①无 RenderFlex 溢出；②缩略图边长 = `composerImageThumb`；③发送钮仍在屏内
/// 可点；④删除只认右上角那枚叉。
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
    imageFile = File('${tmpDir.path}/$_longName');
    imageFile.writeAsBytesSync(<int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG 魔数
      ...List<int>.filled(64, 0),
    ]);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dsh/platform'), null);
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  Future<void> pumpComposer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dsh/platform'),
      (method) {
        // 2026-12-08 起「相册」走多选通道（pickImages），单选通道留给其他入口。
        final one = <String, Object>{
          'path': imageFile.path,
          'name': _longName,
          'mediaType': 'image/png',
        };
        if (method.method == 'pickImage') {
          return Future<Map<String, Object>>.value(one);
        }
        if (method.method == 'pickImages') {
          return Future<List<Map<String, Object>>>.value(<Map<String, Object>>[
            one,
          ]);
        }
        return null;
      },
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

  group('待发送图片是缩略图带（2026-12-03 真机反馈）', () {
    testWidgets('长文件名不撑宽输入条，缩略图定宽、发送键仍在屏内可点', (tester) async {
      await pumpComposer(tester);
      await pickLongNamedImage(tester);

      // 图片已挂上：文件名不再上屏（缩略图里没有文本），靠稳定 key 找。
      expect(find.text(_longName), findsNothing);
      final thumb = find.byKey(pendingImageKey(0));
      expect(thumb, findsOneWidget);

      // ① 没有任何布局溢出（旧 chip 实现这里会抛 RenderFlex overflow）。
      expect(tester.takeException(), isNull);

      // ② 缩略图定宽定高：再长的文件名也影响不到它。
      final thumbSize = tester.getSize(thumb);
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
      expect(find.byKey(pendingImageKey(0)), findsOneWidget);

      // 删除只认那枚叉：命中区 24（不再像旧实现那样补到 32、盖住大半个图面）。
      final del = find.byKey(pendingImageRemoveKey(0));
      expect(del, findsOneWidget);
      expect(
        tester
            .getSize(
              find.ancestor(of: del, matching: find.byType(SizedBox)).first,
            )
            .width,
        greaterThanOrEqualTo(DsSpacing.composerImageRemoveHit),
      );
      await tester.tap(del);
      await tester.pumpAndSettle();

      expect(find.byKey(pendingImageKey(0)), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
