/// 会话抽屉的组织能力：置顶分组、未读小圆点、多选勾选与批量归档操作条。
///
/// 拆出原因：sessions_drawer.dart 已到宪法 §7 的 500 行上限，且这几块由
/// 「置顶 / 未读 / 多选」三个能力共用。纯逻辑（可见性、置顶排序、归档过滤）
/// 放在文件顶部，单测直接 import；行/标题组件见 drawer_org_widgets.dart，
/// 本文件只留分组编排与筛选口径。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/models.dart';
import '../design/tokens.dart';
import 'chat_state.dart';
import 'drawer_filter_bar.dart';
import 'drawer_org_widgets.dart';
import 'session_groups.dart';

/// 这一行是否落在当前的「分组范围 + 状态筛选」内。
///
/// `pendingIds` = 待回答 ∪ 待审批；`unreadIds` = ChatState 的本地未读记账。
/// `scope` = 抽屉「工作区」筛选项，口径与分组一致（[sessionGroupKeyOf]：
/// 工作区名（带 [workspaceKeyPrefix] 前缀），没有工作区名时退回授权根 rootId，
/// `''`/null = 全部）。
/// 置顶分组、工作区分组、归档区共用这一口径，避免三处各写一份 switch。
bool drawerSessionVisible(
  DshSession session, {
  required DrawerFilter filter,
  required Set<String> pendingIds,
  required Set<String> unreadIds,
  String? scope,
  Map<String, String> rootLabels = const {},
}) {
  if (scope != null && sessionGroupKeyOf(session, rootLabels) != scope) {
    return false;
  }
  return switch (filter) {
    DrawerFilter.all => true,
    DrawerFilter.running => session.running,
    DrawerFilter.pending => pendingIds.contains(session.id),
    DrawerFilter.unread => unreadIds.contains(session.id),
  };
}

/// 置顶会话，按内核 `pinnedSessionIds` 的顺序（最近置顶在前）。
///
/// 清单里的 id 可能已被别的端取消置顶/归档（集合比会话列表旧），
/// 只保留仍在 [sessions] 里的，不伪造条目。
List<DshSession> pinnedSessionsOf(
  List<DshSession> sessions,
  Set<String> pinnedIds,
) {
  if (pinnedIds.isEmpty) return const <DshSession>[];
  final order = <String, int>{};
  var rank = 0;
  for (final id in pinnedIds) {
    order[id] = rank++;
  }
  final out = sessions.where((s) => order.containsKey(s.id)).toList();
  out.sort((a, b) => order[a.id]!.compareTo(order[b.id]!));
  return out;
}

/// 归档区按当前搜索 / 范围 / 筛选在本地过滤（桥一次只给全量归档列表）。
List<DshSession> filterArchivedSessions(
  List<DshSession> archived, {
  required String query,
  required String? scope,
  required DrawerFilter filter,
  required Set<String> pendingIds,
  required Set<String> unreadIds,
  Map<String, String> rootLabels = const {},
}) {
  return archived.where((s) {
    if (query.isNotEmpty && !s.displayTitle.toLowerCase().contains(query)) {
      return false;
    }
    return drawerSessionVisible(
      s,
      filter: filter,
      pendingIds: pendingIds,
      unreadIds: unreadIds,
      scope: scope,
      rootLabels: rootLabels,
    );
  }).toList();
}

/// 多选集合的点击语义：已选则移除，未选则加入（返回新集合，便于 setState 比较）。
Set<String> toggledSelection(Set<String> selected, String sessionId) {
  final next = Set<String>.of(selected);
  if (!next.remove(sessionId)) next.add(sessionId);
  return next;
}

/// 抽屉列表主体：内容搜索结果（leading）→ 置顶分组 → 根路径分组 → 已归档。
///
/// 状态（筛选/范围/未读/多选）由 SessionsDrawerState 持有，这里只读快照、
/// 把动作回传；这样单测可以绕开整棵树，直接测上面的纯函数。
///
/// 2026-12-02：分组默认只露前 [DsSpacing.drawerGroupCollapsedRows] 条，
/// 其余折进「展开其余 N 条」——用户反馈一个项目的会话太多，要把抽屉翻
/// 很久才看得见下一个项目。搜索时全摊开（否则搜到了也看不见），其余
/// 一律按折叠算——组内按 updatedAt 倒序，刚聊过的那条本来就在前三条里。
class DrawerOrgBody extends StatefulWidget {
  const DrawerOrgBody({
    super.key,
    required this.state,
    required this.colors,
    required this.groups,
    required this.query,
    required this.filter,
    required this.scope,
    required this.showArchived,
    required this.archived,
    required this.leading,
    required this.selecting,
    required this.selected,
    required this.onOpen,
    required this.onLongPress,
    required this.onToggleSelected,
  });

  final ChatState state;
  final DsColors colors;
  final List<SessionGroup> groups;
  final String query;
  final DrawerFilter filter;
  final String? scope;
  final bool showArchived;
  final List<DshSession> archived;

  /// 内容搜索（正文命中）块：由 sessions_drawer 生成后插到列表最前。
  final List<Widget> leading;
  final bool selecting;
  final Set<String> selected;
  final ValueChanged<DshSession> onOpen;
  final ValueChanged<DshSession> onLongPress;
  final ValueChanged<String> onToggleSelected;

  @override
  State<DrawerOrgBody> createState() => _DrawerOrgBodyState();
}

/// 折叠口径（纯函数，便于单测）：条数超过 [limit] 才需要收起。
bool groupNeedsCollapse(int rows, {required int limit}) => rows > limit;

/// 组内实际露出的条数：摊开时全给，收起时只给前 [limit] 条。
int visibleGroupRows(int rows, {required bool expanded, required int limit}) {
  if (expanded || rows <= limit) return rows;
  return limit;
}

class _DrawerOrgBodyState extends State<DrawerOrgBody> {
  /// 用户手动展开/收起过的分组（分组 key → 是否摊开）。
  ///
  /// 只记手动那一次；默认口径按 [_groupExpanded] 现算，这样搜索、切会话之后
  /// 不用清理状态。
  final Map<String, bool> _openOverride = {};

  /// 已归档区的折叠键（归档区不是 SessionGroup，借用同一个映射）。
  static const String _archivedKey = '::archived';

  ChatState get state => widget.state;
  DsColors get colors => widget.colors;

  Set<String> get _pendingIds => {
    ...state.hitlState.pendingQuestionSessionIds,
    ...state.hitlState.pendingApprovalSessionIds,
  };

  bool _visible(DshSession s) {
    // 置顶行由顶部「置顶」分组单独渲染，根分组里不再重复。
    if (state.pinnedSessionIds.contains(s.id)) return false;
    if (widget.query.isNotEmpty &&
        !s.displayTitle.toLowerCase().contains(widget.query)) {
      return false;
    }
    return drawerSessionVisible(
      s,
      filter: widget.filter,
      pendingIds: _pendingIds,
      unreadIds: state.unreadSessionIds,
      scope: widget.scope,
      rootLabels: state.rootLabels,
    );
  }

  bool _pinnedVisible(DshSession s) {
    if (widget.query.isNotEmpty &&
        !s.displayTitle.toLowerCase().contains(widget.query)) {
      return false;
    }
    return drawerSessionVisible(
      s,
      filter: widget.filter,
      pendingIds: _pendingIds,
      unreadIds: state.unreadSessionIds,
      scope: widget.scope,
      rootLabels: state.rootLabels,
    );
  }

  /// 只在搜索时全摊开：组内按 updatedAt 倒序、刚聊过的那条就在前三条里，
  /// 不需要为「当前会话」额外展开（2026-12-02 用户质疑后删掉，那会让整组占屏）。
  bool get _searching => widget.query.isNotEmpty;

  bool _expandedFor(String key, {required bool fallback}) =>
      _openOverride[key] ?? fallback;

  @override
  Widget build(BuildContext context) {
    final pinned = pinnedSessionsOf(
      state.sessions,
      state.pinnedSessionIds,
    ).where(_pinnedVisible).toList();
    final visibleArchived = widget.showArchived
        ? filterArchivedSessions(
            widget.archived,
            query: widget.query,
            scope: widget.scope,
            filter: widget.filter,
            pendingIds: _pendingIds,
            unreadIds: state.unreadSessionIds,
            rootLabels: state.rootLabels,
          )
        : const <DshSession>[];
    final extent = _stickyHeaderExtent(context);
    return CustomScrollView(
      slivers: [
        // 正文命中（内容搜索）排在根分组之前：用户敲的是正文里的词时，
        // 最想要的往往是「跳到那个会话」，而不是先看标题过滤结果。
        if (widget.leading.isNotEmpty) _rows(widget.leading),
        if (pinned.isNotEmpty)
          // 置顶组整组常显（不折叠），标题钉顶；钉的范围限于本组，
          // 组滚出视口后标题跟着走（见 [_groupHeader] 的 `SliverMainAxisGroup` 说明）。
          SliverMainAxisGroup(
            slivers: [
              _groupHeader(
                extent,
                DrawerOrgHeader(
                  label: '置顶',
                  count: pinned.length,
                  colors: colors,
                  icon: Icons.push_pin_outlined,
                ),
                pinned: true,
              ),
              _rows([for (final s in pinned) _row(s, selectable: true)]),
            ],
          ),
        for (final g in widget.groups) ..._groupSlivers(extent, g),
        if (widget.showArchived) ..._archivedSlivers(extent, visibleArchived),
      ],
    );
  }

  /// 粘性分组标题的高度：单行标题（[DsTypography.small]，行高 24）加标题内边距。
  ///
  /// 标题在 [DrawerOrgHeader] 里被钉成 `maxLines: 1`，所以高度与组名长短无关；
  /// 系统字号放大时按 [TextScaler] 同比例长高，不会把标题裁掉。
  double _stickyHeaderExtent(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = DsTypography.small;
    final line = scaler.scale(style.fontSize ?? 14) * (style.height ?? 1);
    return DsSpacing.drawerGroupPadV + line + DsSpacing.drawerGroupGap;
  }

  /// 分组标题：`pinned: true` 时滚到该组内就一直停在列表顶端（组里有几十条
  /// 会话也能随手收起，不用翻到底）。
  ///
  /// **钉顶的作用域＝本组**（2026-12-10 第二轮真机反馈）：分组在 [build] /
  /// [_groupSlivers] 里各自包一层 `SliverMainAxisGroup`，`SliverPersistentHeader`
  /// 的钉顶只在本组范围内生效，本组滚出视口时标题跟着走。所以「当前正在看的
  /// 那一组」永远只有一个标题在顶上，不会像原先那样每过一个根目录就往上叠一摞、
  /// 把会话行挤没（原实现把标题直接挂在 `CustomScrollView` 根下，钉顶没有边界）。
  ///
  /// 折叠组不钉顶：它只有 3 行、收起入口本来就在组尾，钉了只是多占一屏高度。
  Widget _groupHeader(double extent, Widget child, {required bool pinned}) =>
      pinned
      ? SliverPersistentHeader(
          pinned: true,
          delegate: _StickyHeaderDelegate(
            extent: extent,
            background: colors.bgLayer1,
            child: child,
          ),
        )
      : SliverToBoxAdapter(child: child);

  Widget _rows(List<Widget> rows) => SliverList(
    delegate: SliverChildBuilderDelegate((_, i) => rows[i], childCount: rows.length),
  );

  /// 一个工作区分组：标题（组名，右侧条数）+ 过滤后的行（默认折叠）。
  /// 标题条数按过滤/置顶后的实际行数算（置顶行已经移到顶部，不重复计）。
  List<Widget> _groupSlivers(double extent, SessionGroup g) {
    final rows = g.rows.where((r) => _visible(r.session)).toList();
    if (rows.isEmpty) return const [];
    final limit = DsSpacing.drawerGroupCollapsedRows;
    final expanded = _expandedFor(g.key, fallback: _searching);
    final shown = visibleGroupRows(rows.length, expanded: expanded, limit: limit);
    final collapsible = groupNeedsCollapse(rows.length, limit: limit);
    return [
      SliverMainAxisGroup(
        slivers: [
          _groupHeader(
            extent,
            DrawerOrgHeader(
              label: g.label,
              count: rows.length,
              colors: colors,
              // 摊开时标题行兼作「收起」入口：钉顶的那一行永远点得到。
              actionLabel: collapsible && expanded ? '收起' : null,
              onAction: collapsible && expanded
                  ? () => setState(() => _openOverride[g.key] = false)
                  : null,
            ),
            // 只在摊开时钉顶：折叠组只有 3 行，钉了只多占高度。
            pinned: collapsible && expanded,
          ),
          _rows([for (final r in rows.take(shown)) _row(r.session, selectable: true)]),
          // 摊开后不再在组尾留「收起」：收起入口已经在钉顶的标题行上，组尾那个
          // 按钮要滚到底才看得见（2026-12-10 用户反馈的原问题）。
          if (collapsible && !expanded)
            SliverToBoxAdapter(
              child: _expandToggle(
                groupKey: g.key,
                hidden: rows.length - limit,
              ),
            ),
        ],
      ),
    ];
  }

  /// 「展开其余 N 条」：折叠态在组尾露出入口（收起态只有 3 行，本来就够近）。
  ///
  /// 2026-12-02 用户反馈：只有文字本身可点，点旁边没反应。整行做成一个
  /// `SizedBox(width: double.infinity)` 包住的 TextButton，命中区和会话条
  /// 一样占满抽屉宽度，文字仍左对齐到 `drawerItemPadH`。
  Widget _expandToggle({required String groupKey, required int hidden}) {
    return SizedBox(
      width: double.infinity,
      child: TextButton(
        style: TextButton.styleFrom(
          alignment: Alignment.centerLeft,
          minimumSize: const Size(0, DsSpacing.drawerItemPadV * 3),
          padding: const EdgeInsets.fromLTRB(
            DsSpacing.drawerItemPadH,
            DsSpacing.drawerItemSubtitleGap,
            DsSpacing.drawerItemPadH,
            DsSpacing.drawerItemPadV,
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () => setState(() => _openOverride[groupKey] = true),
        child: Text(
          '展开其余 $hidden 条',
          style: DsTypography.small.copyWith(color: colors.labelTertiary),
        ),
      ),
    );
  }

  List<Widget> _archivedSlivers(double extent, List<DshSession> visible) {
    final limit = DsSpacing.drawerGroupCollapsedRows;
    final expanded = _expandedFor(_archivedKey, fallback: false);
    final shown = visibleGroupRows(
      visible.length,
      expanded: expanded,
      limit: limit,
    );
    final collapsible = groupNeedsCollapse(visible.length, limit: limit);
    return [
      SliverMainAxisGroup(
        slivers: [
          _groupHeader(
            extent,
            DrawerOrgHeader(
              label: '已归档',
              count: visible.length,
              colors: colors,
              actionLabel: collapsible && expanded ? '收起' : null,
              onAction: collapsible && expanded
                  ? () => setState(() => _openOverride[_archivedKey] = false)
                  : null,
            ),
            pinned: collapsible && expanded,
          ),
          if (state.loadingArchived)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: DsSpacing.drawerItemPadV,
                ),
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.brand,
                    ),
                  ),
                ),
              ),
            )
          else if (visible.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  DsSpacing.drawerItemPadH,
                  DsSpacing.drawerItemPadV,
                  DsSpacing.drawerItemPadH,
                  DsSpacing.drawerItemPadV,
                ),
                child: Text(
                  '暂无已归档会话',
                  style: DsTypography.small.copyWith(color: colors.drawerGroupLabel),
                ),
              ),
            )
          else ...[
            _rows([for (final s in visible.take(shown)) _row(s, selectable: false)]),
            if (collapsible && !expanded)
              SliverToBoxAdapter(
                child: _expandToggle(
                  groupKey: _archivedKey,
                  hidden: visible.length - limit,
                ),
              ),
          ],
        ],
      ),
    ];
  }

  Widget _row(DshSession s, {required bool selectable}) {
    final hitl = state.hitlState;
    // 「待回答/待审批」角标（与电脑端会话列表 status.compact.* 同口径）：
    // 数据来自全连接挂起表（WS replay + REST 合流），按会话 id 派生。
    final badge = hitl.pendingQuestionSessionIds.contains(s.id)
        ? '待回答'
        : (hitl.pendingApprovalSessionIds.contains(s.id) ? '待审批' : null);
    final selectingHere = widget.selecting && selectable;
    return SessionOrgRow(
      session: s,
      selected: s.id == state.sessionId,
      running: s.running,
      badge: badge,
      // 未读圆点优先级最低：有角标或正在运行时行尾已经被占用，不再叠一个点。
      unread: badge == null &&
          !s.running &&
          state.unreadSessionIds.contains(s.id),
      colors: colors,
      selecting: selectingHere,
      checked: selectingHere && widget.selected.contains(s.id),
      onTap: () {
        if (selectingHere) {
          widget.onToggleSelected(s.id);
          return;
        }
        widget.onOpen(s);
      },
      onLongPress: widget.selecting ? null : () => widget.onLongPress(s),
    );
  }
}

/// 钉顶分组标题的 sliver delegate：高度固定（[extent]，由
/// `_DrawerOrgBodyState._stickyHeaderExtent` 按单行标题算出），贴顶时垫一层
/// 抽屉底色 —— 否则会话行会从标题文字下面滑过去，字叠字。
class _StickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  _StickyHeaderDelegate({
    required this.extent,
    required this.background,
    required this.child,
  });

  final double extent;
  final Color background;
  final Widget child;

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      SizedBox(
        height: extent,
        child: ColoredBox(color: background, child: child),
      );

  @override
  bool shouldRebuild(covariant _StickyHeaderDelegate old) =>
      old.extent != extent || old.background != background || old.child != child;
}
