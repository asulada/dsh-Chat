/// Timeline 入口条与进度条的 widget 测试（2026-12-16）。
/// 验证只读时间线在宿主挂了投影时能上屏、坏图时禁用点按、Sheet 两 tab 可开。
library;

import 'package:dshchat/bridge/timeline.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/timeline_dock.dart';
import 'package:dshchat/ui/timeline_lists.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

TimelineView _view({bool withTasks = true}) {
  final tasks = <dynamic>[
    <String, dynamic>{
      'id': 'a',
      'parent': null,
      'title': '迁移登录接口',
      'done': [2, 4],
      'status': 'active',
      'timeShare': 3,
    },
    <String, dynamic>{
      'id': 'b',
      'parent': null,
      'title': '补单测',
      'done': [0, 1],
      'status': 'done',
      'timeShare': 1,
    },
  ];
  final tree = <String, dynamic>{
    'id': 'plan',
    'title': '迁移计划',
    'description': '',
    'tasks': withTasks ? tasks : <dynamic>[null],
  };
  return readTimeline(<String, dynamic>{
    'activeTreeId': 'plan',
    'trees': [tree],
  })!;
}

void main() {
  testWidgets('入口条显示树标题与 50% 进度（按权重聚合）', (tester) async {
    final view = _view();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimelineDockBar(
            view: view,
            colors: DsColors(false),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.text('迁移计划'), findsOneWidget);
    // 两任务权重 3:1，done = 0.5*0.75 + 1*0.25 = 0.625 → 62.5%。
    expect(find.text('62.5%'), findsOneWidget);
  });

  testWidgets('坏图单树时入口条禁用点按（unavailable 不误导）', (tester) async {
    final view = _view(withTasks: false);
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimelineDockBar(
            view: view,
            colors: DsColors(false),
            onTap: () => tapped = true,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TimelineDockBar));
    await tester.pump();
    expect(tapped, isFalse);
  });

  testWidgets('点入口条弹 Sheet，任务 tab 显示任务标题', (tester) async {
    final view = _view();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TimelineDockBar(
              view: view,
              colors: DsColors(false),
              onTap: () => runTimelineSheet(context, view, DsColors(false)),
            ),
          ),
        ),
      ),
    );
    // 用 Builder 提供有效 context，tap 走真实 Navigator 弹 Sheet。
    await tester.tap(find.byType(TimelineDockBar));
    await tester.pumpAndSettle();
    expect(find.text('任务'), findsOneWidget);
    expect(find.text('报告'), findsOneWidget);
    expect(find.text('迁移登录接口'), findsOneWidget);
  });

  testWidgets('TimelineMeter 四段按 measure 渲染不溢出', (tester) async {
    final plan = readTree((_view()).active)!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimelineMeter(measure: plan.measure!, colors: DsColors(false)),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
