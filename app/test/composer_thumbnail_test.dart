/// 待发送图片缩略图带的行为回归（2026-12-03 真机反馈）。
///
/// 三条用户可见的约定，全部在 `composer_images.dart` 里：
///   1. 点缩略图 = 看大图（进入全屏查看器），不再是「点了没反应」；
///   2. 删除只认右上角那枚 18dp 的叉，命中区 24（原来整张图都盖着删除键）；
///   3. 整条撑满一行再横滑、正向排布 —— 单张图也贴左边缘，不会被居中。
///
/// 缩略图里没有文件名文本，所以这里一律用 `pendingImageKey` / 
/// `pendingImageRemoveKey` 定位，不靠 `find.text`。
library;

import 'dart:io';

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1×1 透明 PNG：够 `Image.memory` 解出尺寸，不需要相册真图。
final List<int> _tinyPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

const _screenWidth = 360.0;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  var pickCount = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmpDir = Directory('build/composer-thumbnail-test')
      ..createSync(recursive: true);
    pickCount = 0;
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
        // 相册入口 2026-12-08 起走 pickImages（多选），单选通道仍保留。
        if (method.method != 'pickImage' && method.method != 'pickImages') {
          return null;
        }
        pickCount += 1;
        // 每次选图给一个不同文件名，避免两条记录共用同一 path 缓存键。
        final file = File('${tmpDir.path}/shot_$pickCount.png')
          ..writeAsBytesSync(_tinyPng);
        final one = <String, Object>{
          'path': file.path,
          'name': 'shot_$pickCount.png',
          'mediaType': 'image/png',
        };
        if (method.method == 'pickImages') {
          return Future<List<Map<String, Object>>>.value(<Map<String, Object>>[
            one,
          ]);
        }
        return Future<Map<String, Object>>.value(one);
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

  Future<void> pickImage(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.add));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('相册'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('点缩略图进入全屏查看器（不再是点了没反应）', (tester) async {
    await pumpComposer(tester);
    await pickImage(tester);

    expect(find.byType(InteractiveViewer), findsNothing);
    await tester.tap(find.byKey(pendingImageKey(0)));
    await tester.pumpAndSettle();

    // 大图 = 同一个 `openImageViewer`：可缩放的 InteractiveViewer 铺满整屏。
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('删除键命中区只有 24，不再盖住整张图', (tester) async {
    await pumpComposer(tester);
    await pickImage(tester);

    final thumbRect = tester.getRect(find.byKey(pendingImageKey(0)));
    final removeRect = tester.getRect(find.byKey(pendingImageRemoveKey(0)));
    // 命中区是缩略图的一个角落，不是整张图：面积占比要在一成上下。
    final ratio =
        (removeRect.width * removeRect.height) /
        (thumbRect.width * thumbRect.height);
    expect(ratio, lessThan(0.15));
    expect(removeRect.width, DsSpacing.composerImageRemoveSize);
    // 命中区补到 24（图只有 18），仍只占角落一块。
    final hitSize = tester
        .getSize(find.ancestor(of: find.byKey(pendingImageRemoveKey(0)),
            matching: find.byType(SizedBox)).first)
        .width;
    expect(hitSize, DsSpacing.composerImageRemoveHit);
    // 落在图内（右上角），不会跑到输入条外面去。
    expect(removeRect.right, lessThanOrEqualTo(thumbRect.right + 0.5));
    expect(removeRect.top, greaterThanOrEqualTo(thumbRect.top - 0.5));
  });

  testWidgets('单张缩略图贴左边缘，不被外层居中', (tester) async {
    await pumpComposer(tester);
    await pickImage(tester);

    final thumbRect = tester.getRect(find.byKey(pendingImageKey(0)));
    // 输入条本身有 12dp 外边距；缩略图带与它对齐，左边距远小于屏宽的居中量。
    expect(thumbRect.left, lessThan(_screenWidth / 4));
  });

  testWidgets('多张按顺序横排、每张都定宽', (tester) async {
    await pumpComposer(tester);
    await pickImage(tester);
    await pickImage(tester);

    final first = tester.getRect(find.byKey(pendingImageKey(0)));
    final second = tester.getRect(find.byKey(pendingImageKey(1)));
    expect(first.width, DsSpacing.composerImageThumb);
    expect(second.width, DsSpacing.composerImageThumb);
    // 正向排布：第二张在第一张右边，间距 tabChipGap。
    expect(second.left, greaterThan(first.right));
    expect(second.left - first.right, closeTo(DsSpacing.tabChipGap, 0.5));
  });

  testWidgets('坏字节不炸整条输入区，退成占位图标', (tester) async {
    await pumpComposer(tester);
    // 直接选一个内容不是图片的文件：base64 解得出、Image 解不出。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dsh/platform'),
      (method) {
        if (method.method != 'pickImage' && method.method != 'pickImages') {
          return null;
        }
        final file = File('${tmpDir.path}/broken.png')
          ..writeAsStringSync('not an image');
        final one = <String, Object>{
          'path': file.path,
          'name': 'broken.png',
          'mediaType': 'image/png',
        };
        if (method.method == 'pickImages') {
          return Future<List<Map<String, Object>>>.value(<Map<String, Object>>[
            one,
          ]);
        }
        return Future<Map<String, Object>>.value(one);
      },
    );
    await pickImage(tester);

    expect(find.byKey(pendingImageKey(0)), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });
}
