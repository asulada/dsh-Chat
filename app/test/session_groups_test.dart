/// 会话抽屉分组测试 —— 用户口径 2026-12-01：**按会话所属授权根的名字分组**
/// （根名取 `/api/v1/roots` 的 `label`），组内按时间倒序；不再有时间分桶。
/// 根名未知（老桥 / 还没拉到根列表 / rootId 为空）时退回工作区名，
/// 保证分组永远有标题、也不会把不同工作区混进同一节。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/ui/session_groups.dart';

/// 会话夹具：[rootId] 默认为 r1，[ws] 为工作区名。
DshSession s(
  String id,
  int updatedAt, {
  String ws = '',
  String rootId = 'r1',
}) {
  final j = <String, dynamic>{
    'id': id,
    'rootId': rootId,
    'updatedAt': updatedAt,
    'running': false,
    'blank': false,
    'title': '标题 $id',
    if (ws.isNotEmpty) 'workspaceTitle': ws,
  };
  return DshSession.fromJson(j);
}

/// 根名表：r1 = host-Chat，r2 = 另一个根。
const Map<String, String> labels = {'r1': 'host-Chat', 'r2': 'notes'};

void main() {
  group('sessionGroupKeyOf', () {
    test('rootId 能查到根名时按 rootId 分（同一根下不同工作区并成一节）', () {
      expect(
        sessionGroupKeyOf(s('a', 1, ws: 'ws-a'), labels),
        'r1',
      );
      expect(
        sessionGroupKeyOf(s('b', 1, ws: 'ws-b'), labels),
        'r1',
      );
    });

    test('根名未知时退回工作区名；都没有则空串（未分组）', () {
      expect(sessionGroupKeyOf(s('a', 1, ws: 'ws-a'), const {}), 'ws-a');
      expect(sessionGroupKeyOf(s('a', 1, ws: 'ws-a', rootId: ''), labels), 'ws-a');
      expect(sessionGroupKeyOf(s('a', 1), const {}), '');
    });
  });

  group('sessionGroupLabelOf', () {
    test('根名优先，空串兜底「未分组」，工作区名原样', () {
      expect(sessionGroupLabelOf('r1', labels), 'host-Chat');
      expect(sessionGroupLabelOf('', labels), '未分组');
      expect(sessionGroupLabelOf('ws-a', labels), 'ws-a');
      expect(sessionGroupLabelOf('r9', labels), 'r9');
    });
  });

  group('groupSessionsByRoot', () {
    test('一个根一节，标题用根名', () {
      final groups = groupSessionsByRoot([
        s('a', 10, rootId: 'r1'),
        s('b', 20, rootId: 'r2'),
      ], rootLabels: labels);
      expect(groups.map((g) => g.key).toList(), ['r2', 'r1']);
      expect(groups.map((g) => g.label).toList(), ['notes', 'host-Chat']);
      expect(groups.map((g) => g.count).toList(), [1, 1]);
    });

    test('同一根下不同工作区的会话并成一节', () {
      final groups = groupSessionsByRoot([
        s('a', 10, ws: 'ws-a'),
        s('b', 20, ws: 'ws-b'),
      ], rootLabels: labels);
      expect(groups.length, 1);
      expect(groups.single.key, 'r1');
      expect(groups.single.rows.map((r) => r.session.id).toList(), ['b', 'a']);
    });

    test('组按组内最新会话时间倒序；组内也按时间倒序', () {
      final groups = groupSessionsByRoot([
        s('old-r1', 10, rootId: 'r1'),
        s('new-r2', 90, rootId: 'r2'),
        s('mid-r1', 50, rootId: 'r1'),
      ], rootLabels: labels);
      expect(groups.map((g) => g.key).toList(), ['r2', 'r1']);
      expect(
        groups[1].rows.map((r) => r.session.id).toList(),
        ['mid-r1', 'old-r1'],
      );
    });

    test('同一时刻按标题升序（二次键，保证稳定）', () {
      const t = 1000;
      final groups = groupSessionsByRoot([
        s('z', t, rootId: 'r1'),
        s('a', t, rootId: 'r1'),
      ], rootLabels: labels);
      // 标题是「标题 z」「标题 a」，升序 → a 在前。
      expect(groups.single.rows.map((r) => r.session.id).toList(), ['a', 'z']);
    });

    test('根名未知时退回工作区名分组（老桥 / 根列表没拉到）', () {
      final groups = groupSessionsByRoot([
        s('a', 10, ws: 'ws-a'),
        s('b', 20, ws: 'ws-b'),
        s('c', 30, ws: 'ws-a'),
      ]);
      // 组序仍按「组内最新会话」倒序：ws-a 的最新是 c(30)，压过 ws-b 的 b(20)。
      expect(groups.map((g) => g.label).toList(), ['ws-a', 'ws-b']);
      expect(groups[0].rows.map((r) => r.session.id).toList(), ['c', 'a']);
    });

    test('无根无工作区的会话落「未分组」', () {
      final groups = groupSessionsByRoot([
        s('x', 10, rootId: ''),
        s('y', 20, ws: 'w', rootId: ''),
      ]);
      expect(groups.map((g) => g.label).toList(), ['w', '未分组']);
      expect(groups[1].key, '');
    });

    test('空输入 → 空列表', () {
      expect(groupSessionsByRoot(const []), isEmpty);
    });
  });
}
