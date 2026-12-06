/// 输入条多图与「+ / 文件夹」常驻的回归（2026-11-21 工单 2、5）。
///
/// 工单 5 的根因：`showAddImage: _sendKeyState != stop` 把「+」与文件夹两个
/// 按钮一起包在 `if (showAddImage)` 里，运行中空输入时整排消失。修法是按钮
/// 常驻、只在未连接时置灰。
///
/// 工单 2 的根因：`_pendingImage` 是单个字段，选第二张图会覆盖第一张。修法
/// 改成列表 + 横排（可横滑，最多 6 张）。
///
/// 2026-11-30 追加：待发送图片改成缩略图（真机反馈「上传图片在输入区的上方
/// 不能预览」），并且同一张图不许重复加入（「能重复添加相同文件」）。所以这里
/// ①按 Tooltip 里的文件名找缩略图；②同一文件连选两次只留一张 + SnackBar。
library;

import 'dart:io';

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _screenWidth = 360.0;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  var pickCount = 0;
  var lastLimit = -1;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 临时文件放 build/ 下（已 gitignore；宪法禁 /tmp）。
    tmpDir = Directory('build/composer-multi-image-test')
      ..createSync(recursive: true);
    pickCount = 0;
    lastLimit = -1;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dsh/platform'), null);
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  /// 每次选图返回一个新文件名（pic_1.png / pic_2.png …），验证多图不被覆盖。
  ///
  /// `sameFile: true` 时永远返回同一个路径、同一份字节——用来验证按内容去重
  /// （模拟相册里连点两下同一张图）。注意字节必须逐张不同，否则正常用例会被
  /// 去重逻辑拦下来。
  ///
  /// `batch` = 一次系统选择器回几张（2026-12-05 起相册支持多选，通道
  /// `pickImages` 回的是列表）。
  Future<void> pumpComposer(
    WidgetTester tester, {
    bool streaming = false,
    bool sameFile = false,
    int batch = 1,
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dsh/platform'), (
          method,
        ) {
          if (method.method != 'pickImages') return null;
          final args = method.arguments as Map<Object?, Object?>?;
          lastLimit = args?['limit'] as int? ?? -1;
          final items = <Object?>[];
          for (var i = 0; i < batch; i++) {
            if (!sameFile) pickCount += 1;
            final name = sameFile ? 'dup.png' : 'pic_$pickCount.png';
            final file = File('${tmpDir.path}/$name');
            if (!sameFile || !file.existsSync()) {
              file.writeAsBytesSync(<int>[
                0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
                // 每张图多补一个字节，让「不同图」在字节层面真的不同；
                // 末尾填充不影响 PNG 魔数判定（解码失败退占位图标，也验 errorBuilder）。
                ...List<int>.filled(32 + pickCount, 0),
              ]);
            }
            items.add(<String, Object>{
              'path': file.path,
              'name': name,
              'mediaType': 'image/png',
            });
          }
          return Future<List<Object?>>.value(items);
        });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Composer(
            colors: DsColors(false),
            onSend: (_) {},
            onSendWithImages: (_, _) {},
            onCancel: () {},
            onCommand: (_) {},
            streaming: streaming,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// 点「+」→ 面板 →「相册」（2026-11-22 起「+」先弹附件面板，不再直跳相册）。
  Future<void> tapAdd(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.add));
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await tester.pumpAndSettle();
    // 面板里只该有本仓真能跑的两格。
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('文件'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('相册'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await tester.pumpAndSettle();
  }

  group('多图（工单 2）', () {
    testWidgets('连选两张图都以缩略图留在待发送列表里', (tester) async {
      await pumpComposer(tester);
      await tapAdd(tester);
      await tapAdd(tester);

      // 缩略图带上没有文件名文本，按稳定 key 数图片。
      expect(find.byKey(pendingImageKey(0)), findsOneWidget);
      expect(find.byKey(pendingImageKey(1)), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 两张并排仍在屏内（76 + 8 + 76 < 360，老实现的 chip 会挤出屏）。
      final first = tester.getRect(find.byTooltip('pic_1.png'));
      final second = tester.getRect(find.byTooltip('pic_2.png'));
      expect(first.right, lessThanOrEqualTo(_screenWidth));
      expect(second.right, lessThanOrEqualTo(_screenWidth));
      expect(second.left, greaterThan(first.left));
    });

    testWidgets('删掉第一张只移除它，第二张还在', (tester) async {
      await pumpComposer(tester);
      await tapAdd(tester);
      await tapAdd(tester);

      // 删除第一张：只剩一张，且它是原来第二张（下标前移，图仍在）。
      await tester.tap(find.byKey(pendingImageRemoveKey(0)));
      await tester.pumpAndSettle();

      expect(find.byKey(pendingImageKey(0)), findsOneWidget);
      expect(find.byKey(pendingImageKey(1)), findsNothing);
    });
  });

  group('相同图片去重（2026-11-30 真机反馈）', () {
    testWidgets('同一个文件连选两次只留一张，并提示已在列表里', (tester) async {
      await pumpComposer(tester, sameFile: true);
      await tapAdd(tester);
      expect(find.byTooltip('dup.png'), findsOneWidget);

      await tapAdd(tester);

      expect(find.byTooltip('dup.png'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.textContaining('已经在待发送列表里了'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('相册一次多选（2026-12-05 真机反馈「要可以多选」）', () {
    testWidgets('一次勾三张，三张都以缩略图留在待发送列表', (tester) async {
      await pumpComposer(tester, batch: 3);
      await tapAdd(tester);

      expect(find.byKey(pendingImageKey(0)), findsOneWidget);
      expect(find.byKey(pendingImageKey(1)), findsOneWidget);
      expect(find.byKey(pendingImageKey(2)), findsOneWidget);
      expect(tester.takeException(), isNull);
      // 上限按剩余空位传给系统选择器（6 − 0）。
      expect(lastLimit, 6);
    });

    testWidgets('超过 6 张只留 6 张，并说明多的没加入', (tester) async {
      await pumpComposer(tester, batch: 8);
      await tapAdd(tester);

      expect(find.byKey(pendingImageKey(5)), findsOneWidget);
      expect(find.byKey(pendingImageKey(6)), findsNothing);
      expect(find.textContaining('最多带'), findsWidgets);
    });

    testWidgets('同一批里勾了同一张两次只留一张', (tester) async {
      await pumpComposer(tester, sameFile: true, batch: 2);
      await tapAdd(tester);

      expect(find.byTooltip('dup.png'), findsOneWidget);
      expect(find.byKey(pendingImageKey(1)), findsNothing);
      expect(find.textContaining('已经在待发送列表里了'), findsOneWidget);
    });
  });

  group('缩略图尺寸', () {
    testWidgets('缩略图是 token 见方，不是按文件名宽度自由伸展', (tester) async {
      await pumpComposer(tester);
      await tapAdd(tester);

      final size = tester.getSize(find.byTooltip('pic_1.png'));
      expect(size.width, DsSpacing.composerImageThumb);
      expect(size.height, DsSpacing.composerImageThumb);
    });

    testWidgets('第一张缩略图贴着左边缘（2026-12-03「没有左对齐」）', (tester) async {
      await pumpComposer(tester);
      await tapAdd(tester);
      await tapAdd(tester);

      // 外层 Column 默认居中，图片条没撑满时整条会被摆在正中间。
      final first = tester.getRect(find.byTooltip('pic_1.png'));
      expect(first.left, closeTo(DsSpacing.composerMargin, 0.5));
    });
  });

  group('点缩略图看大图（2026-12-03「预览不好点，一点就删除了」）', () {
    testWidgets('点缩略图开全屏预览，图片不被删掉', (tester) async {
      await pumpComposer(tester);
      await tapAdd(tester);

      await tester.tap(find.byTooltip('pic_1.png'));
      await tester.pumpAndSettle();

      // 预览页是黑底 InteractiveViewer 的独立路由。
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.byTooltip('pic_1.png'), findsOneWidget);
    });
  });

  group('「+」按钮常驻（工单 5；2026-11-22 起对齐 host-go 只留 `+`）', () {
    testWidgets('运行中空输入时按钮仍在（以前会整排消失）', (tester) async {
      await pumpComposer(tester, streaming: true);
      await tester.pump();

      expect(find.byIcon(Icons.add), findsOneWidget);
      // @ 引用入口移进「+」面板（plus_panel 的『文件』格），输入条不再挂文件夹钮。
      expect(find.byIcon(Icons.folder_open_outlined), findsNothing);

      final addRect = tester.getRect(find.byIcon(Icons.add));
      expect(addRect.right, lessThanOrEqualTo(_screenWidth));
      expect(addRect.left, greaterThanOrEqualTo(0.0));
    });

    testWidgets('未连接时按钮仍在但置灰不可点', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Composer(
              colors: DsColors(false),
              onSend: (_) {},
              onSendWithImages: (_, _) {},
              onCancel: () {},
              onCommand: (_) {},
              enabled: false,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.add), findsOneWidget);
      expect(find.byIcon(Icons.folder_open_outlined), findsNothing);
      final addButton = find.ancestor(
        of: find.byIcon(Icons.add),
        matching: find.byType(InkResponse),
      );
      expect(addButton, findsNothing); // 禁用态不挂点击响应
    });
  });
}
