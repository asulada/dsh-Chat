/// 会话抽屉分组测试 —— 用户口径 **2026-12-02**：先按**工作区名**分组，
/// 根名只做兜底（没有工作区名的会话才按根并成一节）。
///
/// 为什么改：真机上会话全挤在一个叫 `D:\` 的组里。用户为「整个 D 盘都能看」
/// 加了一条宽根，2026-12-01 那版「按授权根名分组」于是把 `bak-file`、`dsh-Chat`、
/// `Toonflow-app` 全并进 `D:\` 一节，标题还看不出是哪个项目。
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
    test('有工作区名就按工作区分 —— 同一根下的两个项目不并成一节', () {
      expect(sessionGroupKeyOf(s('a', 1, ws: 'ws-a'), labels), 'ws:ws-a');
      expect(sessionGroupKeyOf(s('b', 1, ws: 'ws-b'), labels), 'ws:ws-b');
    });

    test('没有工作区名的会话退回 rootId', () {
      expect(sessionGroupKeyOf(s('a', 1), labels), 'r1');
      expect(sessionGroupKeyOf(s('a', 1), const {}), 'r1');
    });

    test('无工作区名也无 rootId → 空串（未分组）', () {
      expect(sessionGroupKeyOf(s('a', 1, rootId: ''), labels), '');
    });

    test('工作区名与 rootId 不会撞键（前缀隔开两套命名空间）', () {
      final workspaceNamedLikeRoot = sessionGroupKeyOf(s('a', 1, ws: 'r1'), labels);
      final rootKey = sessionGroupKeyOf(s('b', 1), labels);
      expect(workspaceNamedLikeRoot, isNot(rootKey));
    });
  });

  group('sessionGroupLabelOf', () {
    test('工作区键去掉前缀、根键查根名、空串兜底「未分组」', () {
      expect(sessionGroupLabelOf('ws:ws-a', labels), 'ws-a');
      expect(sessionGroupLabelOf('r1', labels), 'host-Chat');
      expect(sessionGroupLabelOf('', labels), '未分组');
      // 根名表里没有的 rootId（老桥 / 还没拉到根列表）原样显示，不留空标题。
      expect(sessionGroupLabelOf('r9', labels), 'r9');
    });
  });

  group('groupSessionsByRoot', () {
    test('同一根下的不同工作区各成一节，标题是工作区名', () {
      final groups = groupSessionsByRoot([
        s('a', 10, ws: 'bak-file'),
        s('b', 20, ws: 'dsh-Chat'),
      ], rootLabels: labels);
      expect(groups.length, 2);
      // 组序按组内最新会话倒序：dsh-Chat 的 b(20) 压过 bak-file 的 a(10)。
      expect(groups.map((g) => g.label).toList(), ['dsh-Chat', 'bak-file']);
      expect(groups.map((g) => g.key).toList(), ['ws:dsh-Chat', 'ws:bak-file']);
    });

    test('没有工作区名的会话按根并成一节（根名做标题）', () {
      final groups = groupSessionsByRoot([
        s('a', 10, rootId: 'r1'),
        s('b', 20, rootId: 'r2'),
      ], rootLabels: labels);
      expect(groups.map((g) => g.key).toList(), ['r2', 'r1']);
      expect(groups.map((g) => g.label).toList(), ['notes', 'host-Chat']);
    });

    test('工作区会话与同根下无工作区的会话互不干扰', () {
      final groups = groupSessionsByRoot([
        s('ws', 30, ws: 'bak-file'),
        s('bare', 20, rootId: 'r1'),
      ], rootLabels: labels);
      expect(groups.map((g) => g.label).toList(), ['bak-file', 'host-Chat']);
      expect(groups.map((g) => g.count).toList(), [1, 1]);
    });

    test('组按组内最新会话时间倒序；组内也按时间倒序', () {
      final groups = groupSessionsByRoot([
        s('old', 10, ws: 'w1'),
        s('new', 90, ws: 'w2'),
        s('mid', 50, ws: 'w1'),
      ], rootLabels: labels);
      expect(groups.map((g) => g.label).toList(), ['w2', 'w1']);
      expect(
        groups[1].rows.map((r) => r.session.id).toList(),
        ['mid', 'old'],
      );
    });

    test('同一时刻按标题升序（二次键，保证稳定）', () {
      const t = 1000;
      final groups = groupSessionsByRoot([
        s('z', t, ws: 'w'),
        s('a', t, ws: 'w'),
      ], rootLabels: labels);
      // 标题是「标题 z」「标题 a」，升序 → a 在前。
      expect(groups.single.rows.map((r) => r.session.id).toList(), ['a', 'z']);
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
