/// 会话抽屉分组 —— 用户口径 2026-12-01：**按会话所属授权根的名字分组**
/// （根名取 `/api/v1/roots` 的 `label`），组内按时间倒序；
/// 不再按「今天/昨天/更早」分桶（那版见 git 历史 `a91c1d9`，
/// 更早的「工作区优先」版见 `611bfc7`）。
/// 从 chat_state.dart 拆出（宪法 §7 单文件 ≤500 行）：纯函数、无状态。
library;

import '../bridge/models.dart';

/// 抽屉里一行会话。
class SessionRow {
  const SessionRow(this.session);

  final DshSession session;
}

/// 一个分组 = 一个授权根（老桥 / 根名未知时退回一个工作区）。
class SessionGroup {
  const SessionGroup({
    required this.key,
    required this.label,
    required this.rows,
  });

  /// 稳定分组键：rootId；退回工作区时就是工作区名；`''` = 未分组。
  /// 抽屉的「工作区」筛选按它比对（见 drawer_org.drawerSessionVisible）。
  final String key;

  /// 分组标题（根名 / 工作区名 / 「未分组」）。
  final String label;

  /// 组内行（已按时间倒序排好）。
  final List<SessionRow> rows;

  /// 组内会话数（组标题右侧显示）。
  int get count => rows.length;
}

/// 无根无工作区时的兜底标题。
const String ungroupedLabel = '未分组';

/// 分组键：`rootId` 能查到根名就用它（同一根下的会话并成一节）；
/// 查不到（老桥没这个接口 / 还没拉到根列表 / rootId 为空）退回工作区名，
/// 都没有则 `''`。这条兜底保证根名未知时观感与改动前一致。
String sessionGroupKeyOf(DshSession s, Map<String, String> rootLabels) {
  final rootId = s.rootId;
  if (rootId.isNotEmpty && rootLabels[rootId] != null) return rootId;
  final title = s.workspaceTitle;
  return (title == null || title.isEmpty) ? '' : title;
}

/// 分组标题：根名 → 工作区名（key 本身）→ 「未分组」。
String sessionGroupLabelOf(String key, Map<String, String> rootLabels) {
  if (key.isEmpty) return ungroupedLabel;
  final label = rootLabels[key];
  return (label == null || label.isEmpty) ? key : label;
}

/// 组内排序：时间倒序（最新在前），同一时刻按标题升序（二次键）。
int _compareRows(DshSession a, DshSession b) {
  final byTime = b.updatedAt.compareTo(a.updatedAt);
  if (byTime != 0) return byTime;
  return a.displayTitle.compareTo(b.displayTitle);
}

/// 抽屉分组总入口：按授权根聚成一节一节，组按「组内最新会话」时间倒序，
/// 组内按时间倒序。空输入 → 空列表。
List<SessionGroup> groupSessionsByRoot(
  List<DshSession> sessions, {
  Map<String, String> rootLabels = const {},
}) {
  final buckets = <String, List<DshSession>>{};
  for (final s in sessions) {
    buckets.putIfAbsent(sessionGroupKeyOf(s, rootLabels), () => []).add(s);
  }
  final groups = [
    for (final e in buckets.entries)
      SessionGroup(
        key: e.key,
        label: sessionGroupLabelOf(e.key, rootLabels),
        rows: (e.value.toList()..sort(_compareRows))
            .map(SessionRow.new)
            .toList(growable: false),
      ),
  ];
  groups.sort((a, b) {
    final byTime = b.rows.first.session.updatedAt.compareTo(
      a.rows.first.session.updatedAt,
    );
    if (byTime != 0) return byTime;
    return a.label.compareTo(b.label);
  });
  return groups;
}
