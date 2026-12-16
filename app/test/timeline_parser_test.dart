/// Timeline 只读投影解析器的 wire 兼容性测试。
/// 场景对齐上游 packages/app-core/tests/harness-timeline.test.ts。
library;

import 'package:dshchat/bridge/timeline.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> task(String id, [Map<String, dynamic> extra = const {}]) =>
    <String, dynamic>{
      'id': id,
      'title': id,
      'parent': null,
      'done': [0, 1],
      'status': 'pending',
      'timeShare': 1,
    }..addAll(extra);

Map<String, dynamic> tree(List<dynamic> tasks) => <String, dynamic>{
      'id': 'plan',
      'title': 'Plan',
      'description': '',
      'tasks': tasks,
    };

TimelineTree? readTreeOf(List<dynamic> tasks) => readTree(
      Tree(id: 'plan', title: 'Plan', description: '', tasks: tasks),
    );

final Map<String, dynamic> report = <String, dynamic>{
  'id': 'r',
  'start': 1,
  'end': 2,
  'level': 0,
  'summary': <String, dynamic>{
    'progress': ['p'],
    'uncertainties': [],
    'userActions': [],
  },
};

void main() {
  test('按权重聚合嵌套工作，与顺序无关，并继承优先级', () {
    final plan = readTreeOf([
      task('first', {'status': 'active', 'parent': 'group', 'done': [1, 2]}),
      task('finished', {'status': 'done', 'timeShare': 3}),
      task('group', {'priority': 'P1'}),
      task('second', {'status': 'blocked', 'parent': 'group', 'priority': 'P0'}),
      task('removed', {'status': 'retired', 'timeShare': 100}),
    ]);
    expect(plan, isNotNull);
    final m = plan!.measure!;
    expect(m.status, 'active');
    expect(m.done, closeTo(0.8125, 1e-9));
    expect(m.active, closeTo(0.0625, 1e-9));
    expect(m.blocked, closeTo(0.125, 1e-9));
    expect(m.pending, closeTo(0, 1e-9));
    expect(plan.blocked, isTrue);
    expect(plan.tasks['first']!.priority, 'P1');
    expect(plan.tasks['second']!.priority, 'P0');
    expect(
      visibleTasks(plan.roots, {'group'}).map((t) => t.id).toList(),
      ['finished', 'group'],
    );
    final paused = readTreeOf([
      task('incomplete', {'status': 'paused', 'done': [1, 1]}),
    ])!;
    expect(percent(paused.measure!.done), '99.99%');
  });

  test('剩余子集不算看似合理的总量（坏字段失效）', () {
    final bads = [
      {'status': 'future'},
      {'timeShare': double.nan},
      {'timeShare': 0},
      {'done': [0, 0]},
      {'done': [3, 2]},
    ];
    for (final extra in bads) {
      final plan = readTreeOf([
        task('ok', {'status': 'done'}),
        task('other', extra),
      ]);
      // 坏字段的任务自身被忽略或通过校验，聚合总失败：measure 为 null。
      expect(plan?.tasks.length, 2, reason: '$extra');
      expect(plan?.measure, isNull, reason: '$extra');
    }
  });

  test('坏图/超大任务图隔离于报告', () {
    final graphs = [
      [task('a'), task('a')],
      [
        task('a', {'parent': 'b'}),
        task('b', {'parent': 'a'}),
      ],
      [task('a', {'parent': 'missing'})],
      [null],
      List<dynamic>.generate(1001, (i) => task('$i')),
    ];
    for (final items in graphs) {
      final view = readTimeline({
        'activeTreeId': 'plan',
        'trees': [tree(items)],
        'reports': [report],
        'extra': true,
      });
      expect(readTree(view?.active), isNull);
      expect(readReports(view!.reports!).length, 1);
    }
  });

  test('拒绝未知版本、隔离不兼容可选数据、按树/任务限定讨论', () {
    final view = {
      'activeTreeId': 'plan',
      'trees': [tree([task('a')])],
      'reports': [report],
    };
    expect(readTimeline({...view, 'version': 2}), isNull);
    expect(readTimeline({...view, 'trees': [], 'reports': []}), isNull);
    expect(
      readTree(readTimeline({...view, 'reports': 'changed'})?.active)?.measure?.done,
      closeTo(0, 1e-9),
    );
    expect(
      readReports([
        report,
        {...report, 'id': 'bad', 'start': 3},
        {...report, 'id': 'new', 'end': 4},
      ]).map((r) => r.id).toList(),
      ['new', 'r'],
    );
    final history = readHistory([
      {'at': 1, 'title': 'a', 'progress': 0.5},
      null,
    ]);
    expect(history.length, 1);
    expect(history.first.progress, '50%');
    const target = TargetTask('t', 'a');
    final note = {
      'target': {'kind': 'task', 'tree': 't', 'task': 'a'},
      'createdAt': 10,
      'text': 'q',
      'reply': {'text': 'a'},
    };
    final discussion = readDiscussion([
      note,
      {
        ...note,
        'target': {'kind': 'task', 'tree': 'other', 'task': 'a'},
      },
    ], target);
    expect(discussion.length, 1);
    expect(discussion.first.at, 10);
    expect(discussion.first.text, 'q');
    expect(discussion.first.reply, 'a');
  });
}
