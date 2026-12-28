/// 逐文件 diff 页：左右滑动切上一个/下一个文件（问题 5）。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_diff_page.dart';
import 'package:dshchat/ui/turn_changes.dart';

FileChange _file(String name) => FileChange(
  path: '/w/$name',
  created: false,
  hunks: const [],
  added: 1,
  removed: 0,
);

Widget _host(List<FileChange> files) => MaterialApp(
  home: ChatDiffPage(files: files, colors: DsColors(false)),
);

void main() {
  testWidgets('左滑到下一个文件，右滑回上一个（问题 5）', (tester) async {
    await tester.pumpWidget(_host([_file('a.dart'), _file('b.dart')]));
    await tester.pumpAndSettle();

    PageView pageView() => tester.widget<PageView>(find.byType(PageView));
    expect(pageView().controller!.page, 0);

    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1200);
    await tester.pumpAndSettle();
    expect(pageView().controller!.page, 1);

    await tester.fling(find.byType(PageView), const Offset(400, 0), 1200);
    await tester.pumpAndSettle();
    expect(pageView().controller!.page, 0);
  });

  testWidgets('点顶部文件标签也能切页', (tester) async {
    await tester.pumpWidget(_host([_file('a.dart'), _file('b.dart')]));
    await tester.pumpAndSettle();

    await tester.tap(find.text('b.dart').first);
    await tester.pumpAndSettle();
    final pv = tester.widget<PageView>(find.byType(PageView));
    expect(pv.controller!.page, 1);
  });

  // 2026-12-03 真机反馈：「滑动时内容变了、标题也变，但标题不居中」。
  // 标题 = 正文顶部那行文件路径 + 增删统计，必须居中，且跟着页走。
  testWidgets('文件标题居中，且随滑动换页', (tester) async {
    await tester.pumpWidget(_host([_file('a.dart'), _file('b.dart')]));
    await tester.pumpAndSettle();

    Text titleOf(String path) => tester.widget<Text>(find.text(path));

    expect(titleOf('/w/a.dart').textAlign, TextAlign.center);

    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1200);
    await tester.pumpAndSettle();

    expect(titleOf('/w/b.dart').textAlign, TextAlign.center);
  });

  testWidgets('进页就在第 4 个：顶栏给第 4/5 个，选中的 chip 自动滚进可视区', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final files = [
      for (var i = 0; i < 5; i++) _file('a_$i.dart'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ChatDiffPage(
          files: files,
          colors: DsColors(false),
          initialIndex: 3,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第 4/5 个'), findsOneWidget);
    final chip = tester.getRect(find.text('a_3.dart'));
    expect(chip.left, greaterThanOrEqualTo(0));
    expect(chip.right, lessThanOrEqualTo(360));
  });

  testWidgets('滑到第 5 个：顶栏跟着变，且原先屏外的第 5 枚 chip 被滚进来', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final files = [
      for (var i = 0; i < 5; i++) _file('a_$i.dart'),
    ];
    await tester.pumpWidget(
      MaterialApp(home: ChatDiffPage(files: files, colors: DsColors(false))),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 1/5 个'), findsOneWidget);

    for (var i = 0; i < 4; i++) {
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1200);
      await tester.pumpAndSettle();
    }

    expect(find.text('第 5/5 个'), findsOneWidget);
    final chip = tester.getRect(find.text('a_4.dart'));
    expect(chip.left, greaterThanOrEqualTo(0));
    expect(chip.right, lessThanOrEqualTo(360));
  });
}
