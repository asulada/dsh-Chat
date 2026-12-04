/// 全屏图片查看器的几何回归（2026-12-04 真机反馈）。
///
/// 原实现是 `Center > InteractiveViewer > Image`：InteractiveViewer 是
/// `Center` 的松约束子项，盒子大小就等于图片自身尺寸，拖动时图片被自己的
/// 默认 `Clip.hardEdge` 裁掉——用户看到的是「按原图大小显示，其余全黑，
/// 一拖就被黑边盖住」。修法是让 InteractiveViewer 撑满整屏，图片在盒子内
/// `BoxFit.contain` 等比缩放。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dshchat/ui/image_viewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 1×1 透明 PNG：够 Image.memory 解出尺寸，不需要相册里的真图。
final Uint8List _tinyPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

void main() {
  testWidgets('预览页的 InteractiveViewer 占满整屏，不会把图裁在自身盒子里', (tester) async {
    const logical = Size(360, 800);
    tester.view.physicalSize = logical * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );

    unawaited(openImageViewer(ctx, bytes: _tinyPng));
    await tester.pumpAndSettle();

    final viewer = find.byType(InteractiveViewer);
    expect(viewer, findsOneWidget);
    final size = tester.getSize(viewer);
    expect(size.width, logical.width);
    expect(size.height, logical.height);
  });
}
