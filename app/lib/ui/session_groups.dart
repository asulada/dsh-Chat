/// 会话抽屉分组。
///
/// **2026-12-02 改口径（用户拍板）**：先按**工作区名**分，根名只做兜底。
/// 起因是真机上会话全挤在一个叫 `D:\` 的组里 —— 用户为「整个 D 盘都能看」
/// 加了一条宽根，那条根比任何具体根都短，于是同一条根下的 `bak-file`、
/// `dsh-Chat`、`Toonflow-app` 全被并成一节，组标题还是根名，看不出是哪个项目。
/// 桥侧同时把它自己的 bug 修了（`matchRoot` 改成取最长匹配，见桥仓
/// `docs/project/PITFALLS.md` §宽根排在前面，会话全归它），但**组标题仍以
/// 工作区名为准**：一条根下本来就有多个项目，按根名分组等于把它们藏起来。
///
/// 2026-12-01 那版「按授权根名分组」（`label` 取 `/api/v1/roots`）见 git 历史；
/// 更早的「今天/昨天/更早」时间分桶见 `a91c1d9`。
/// 从 chat_state.dart 拆出（宪法 §7 单文件 ≤500 行）：纯函数、无状态。
library;

import '../bridge/models.dart';

/// 抽屉里一行会话。
class SessionRow {
  const SessionRow(this.session);

  final DshSession session;
}

/// 一个分组 = 一个工作区（没有工作区名时退回一个授权根）。
class SessionGroup {
  const SessionGroup({
    required this.key,
    required this.label,
    required this.rows,
  });

  /// 稳定分组键：工作区名带 [workspaceKeyPrefix] 前缀，退回根时就是 rootId；
  /// `''` = 未分组。抽屉的「工作区」筛选按它比对（见 drawer_org.drawerSessionVisible）。
  final String key;

  /// 分组标题（工作区名 / 根名 / 「未分组」）。
  final String label;

  /// 组内行（已按时间倒序排好）。
  final List<SessionRow> rows;

  /// 组内会话数（组标题右侧显示）。
  int get count => rows.length;
}

/// 无根无工作区时的兜底标题。
const String ungroupedLabel = '未分组';

/// 工作区键的前缀。
///
/// 为什么要有它：键同时承担「分组身份」和「筛选值」两个角色，而工作区名与人起的
/// 根 id 是两套命名空间 —— 不加前缀时，一个叫 `r1` 的工作区会和 `rootId = r1`
/// 的根撞键，两种来源的会话被并进同一节、标题还变成根名。
const String workspaceKeyPrefix = 'ws:';

/// 分组键：有工作区名就按工作区分（同一根下的多个项目各成一节）；
/// 没有（老桥 / 未绑定工作区的会话 / `workspaceTitle` 为空）退回 `rootId`；
/// 都没有则 `''`（未分组）。
///
/// [rootLabels] 现在不再参与分键，保留参数是为了与 [sessionGroupLabelOf] 同形、
/// 三处调用方（`drawer_org.dart`、`sessions_drawer.dart`、`chat_state.dart`）
/// 传同一份表时不必各自判断。
String sessionGroupKeyOf(DshSession s, Map<String, String> rootLabels) {
  final title = s.workspaceTitle;
  if (title != null && title.isNotEmpty) return '$workspaceKeyPrefix$title';
  final rootId = s.rootId;
  return rootId.isEmpty ? '' : rootId;
}

/// 分组标题：工作区名（去掉前缀）→ 根名 → 「未分组」。
String sessionGroupLabelOf(String key, Map<String, String> rootLabels) {
  if (key.isEmpty) return ungroupedLabel;
  if (key.startsWith(workspaceKeyPrefix)) {
    return key.substring(workspaceKeyPrefix.length);
  }
  final label = rootLabels[key];
  return (label == null || label.isEmpty) ? key : label;
}

/// 组内排序：时间倒序（最新在前），同一时刻按标题升序（二次键）。
int _compareRows(DshSession a, DshSession b) {
  final byTime = b.updatedAt.compareTo(a.updatedAt);
  if (byTime != 0) return byTime;
  return a.displayTitle.compareTo(b.displayTitle);
}

/// 抽屉分组总入口：按工作区聚成一节一节（同一根下的不同项目各占一节），
/// 没有工作区名的会话退回按根名并成一节；组按「组内最新会话」时间倒序，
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
