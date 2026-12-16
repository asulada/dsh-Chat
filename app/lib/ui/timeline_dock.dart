/// 输入条上方的 Timeline 只读时间线条（上游 ds-harness-remote PR #940 的
/// `timeline-dock.tsx` 移植）：显示代理的任务树进度，点开进 Sheet 看任务树、
/// 报告、详情、变更历史与讨论。全程只读 —— 不改状态/不提交讨论/不改优先级。
///
/// 数据源是 [TimelineView]（`ChatState.timeline`，桥 `timeline` 读帧 /
/// `timeline-updated` 推送帧），能力位 `mobile-timeline-v1`。桥缺席（宿主没挂
/// 实验插件）时 [TimelineView] 为 null → 入口整块不出现，不置灰、不弹错。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/timeline.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'timeline_detail.dart';
import 'timeline_lists.dart';
import 'window_class.dart';

/// 入口条：`🗓 时间线 · 81.25% · 受阻   [meter]`；点开弹 Sheet。
class TimelineDockBar extends StatelessWidget {
  const TimelineDockBar({
    super.key,
    required this.view,
    required this.colors,
    required this.onTap,
    this.topGap = DsSpacing.dockStackGap,
  });

  final TimelineView view;
  final DsColors colors;
  final VoidCallback onTap;
  final double topGap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final plan = readTree(view.active);
    final summary = <String>[
      if (plan?.measure != null) percent(plan!.measure!.done),
      if (plan?.blocked == true) L10n.tr('ui-timeline.blocked'),
      if (view.error) L10n.tr('ui-timeline.failed'),
    ].join(' · ');
    final unavailable = plan == null &&
        view.trees.length == 1 &&
        view.active != null &&
        (view.reports?.isEmpty ?? true) &&
        !view.error;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        DsSpacing.composerMargin,
        topGap,
        DsSpacing.composerMargin,
        0,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
          onTap: unavailable ? null : onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
            decoration: BoxDecoration(
              color: c.bgLayer1,
              borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
              border: Border.all(color: c.borderL2, width: 1),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.account_tree_outlined,
                      size: DsSpacing.chipIconSize,
                      color: c.labelTertiary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        view.active?.title ?? L10n.tr('ui-timeline.title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DsTypography.caption.copyWith(
                          color: c.labelPrimary,
                        ),
                      ),
                    ),
                    if (summary.isNotEmpty)
                      Text(
                        summary,
                        style: DsTypography.caption.copyWith(
                          color: plan?.blocked == true
                              ? c.chatStatusWarn
                              : c.labelSecondary,
                        ),
                      ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right,
                      size: DsSpacing.chipIconSize,
                      color: c.labelTertiary,
                    ),
                  ],
                ),
                if (plan?.measure != null) ...[
                  const SizedBox(height: 6),
                  TimelineMeter(measure: plan!.measure!, colors: c),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 点入口条：弹只读时间线 Sheet。
Future<void> runTimelineSheet(
  BuildContext context,
  TimelineView view,
  DsColors colors,
) => showModalBottomSheet(
      context: context,
      constraints: modalSheetConstraints(context),
      backgroundColor: colors.bgLayer1,
      isScrollControlled: true,
      builder: (_) => TimelineSheet(view: view, colors: colors),
    );

/// Sheet 主体：两 tab（任务树 / 报告）、树切换、详情返回。
class TimelineSheet extends StatefulWidget {
  const TimelineSheet({
    super.key,
    required this.view,
    required this.colors,
  });

  final TimelineView view;
  final DsColors colors;

  @override
  State<TimelineSheet> createState() => _TimelineSheetState();
}

class _TimelineSheetState extends State<TimelineSheet> {
  late bool _reportsTab = widget.view.trees.isEmpty;
  String? _treeId;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final view = widget.view;
    final selectedTreeId = _treeId ??
        view.active?.id ??
        (view.trees.isEmpty ? null : view.trees.first.id);
    final tree = _findTree(view, selectedTreeId);
    final plan = readTree(tree);
    final reports = _reportsTab && view.reports != null
        ? readReports(List<dynamic>.from(view.reports!))
        : const <TimelineReport>[];
    final heading = tree?.title ?? L10n.tr('ui-timeline.title');
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.82,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      heading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.h4.copyWith(color: c.labelPrimary),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close,
                      size: 20,
                      color: c.labelTertiary,
                    ),
                    tooltip: L10n.tr('common.close'),
                  ),
                ],
              ),
            ),
            _TabBar(
              reportsTab: _reportsTab,
              colors: c,
              onChanged: (reports) => setState(() => _reportsTab = reports),
            ),
            Expanded(
              child: _reportsTab
                  ? _ReportsView(
                      view: view,
                      reports: reports,
                      colors: c,
                      onOpen: (report) => _openDetail(
                        context,
                        report: report,
                      ),
                    )
                  : TimelineTasksView(
                      view: view,
                      tree: tree,
                      plan: plan,
                      colors: c,
                      onChooseTree: (id) => setState(() => _treeId = id),
                      onOpenTask: (task) => _openDetail(
                        context,
                        task: task,
                        treeId: tree?.id ?? '',
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Tree? _findTree(TimelineView view, String? id) {
    for (final t in view.trees) {
      if (t.id == id) return t;
    }
    return view.active ?? (view.trees.isEmpty ? null : view.trees.first);
  }

  Future<void> _openDetail(
    BuildContext context, {
    TimelineTask? task,
    TimelineReport? report,
    String treeId = '',
  }) {
    if (task == null && report == null) return Future.value();
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TimelineDetailPage(
          view: widget.view,
          task: task,
          report: report,
          treeId: treeId,
          colors: widget.colors,
        ),
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.reportsTab,
    required this.colors,
    required this.onChanged,
  });

  final bool reportsTab;
  final DsColors colors;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (final (index, label, selected) in [
            (0, L10n.tr('ui-timeline.tasks'), !reportsTab),
            (1, L10n.tr('ui-timeline.reports'), reportsTab),
          ])
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(index == 1),
                child: Container(
                  height: 40,
                  decoration: BoxDecoration(
                    color: selected ? c.bgOverlay : Colors.transparent,
                    borderRadius:
                        BorderRadius.circular(DsSpacing.settingsCardRadius),
                  ),
                  child: Center(
                    child: Text(
                      label,
                      style: DsTypography.smallStrong.copyWith(
                        color: selected ? c.labelPrimary : c.labelTertiary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 报告列表：按 level 过滤（L1..L5），点开进详情。
class _ReportsView extends StatefulWidget {
  const _ReportsView({
    required this.view,
    required this.reports,
    required this.colors,
    required this.onOpen,
  });

  final TimelineView view;
  final List<TimelineReport> reports;
  final DsColors colors;
  final ValueChanged<TimelineReport> onOpen;

  @override
  State<_ReportsView> createState() => _ReportsViewState();
}

class _ReportsViewState extends State<_ReportsView> {
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final view = widget.view;
    final levels = <int>{for (final r in widget.reports) r.level}.toList()
      ..sort();
    final filtered = _filter == 'all'
        ? widget.reports
        : widget.reports
            .where((r) => '${r.level}' == _filter)
            .toList();
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: filtered.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (view.error)
                Text(
                  L10n.tr('ui-timeline.failed'),
                  style: DsTypography.small.copyWith(color: c.chatStatusWarn),
                ),
              if (levels.length > 1)
                TimelineChoices(
                  items: [
                    (id: 'all', title: L10n.tr('ui-timeline.all')),
                    for (final level in levels)
                      (id: '$level', title: 'L${level + 1}'),
                  ],
                  selected: _filter,
                  choose: (id) => setState(() => _filter = id),
                  colors: c,
                ),
              const SizedBox(height: DsSpacing.liGap),
            ],
          );
        }
        final report = filtered[index - 1];
        return Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.borderL1, width: 1)),
          ),
          child: InkWell(
            onTap: () => widget.onOpen(report),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: DsSpacing.settingsCardPadV,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'L${report.level + 1} · ${_period(report)}',
                          style: DsTypography.caption.copyWith(
                            color: c.labelTertiary,
                          ),
                        ),
                        Text(
                          report.progress.join(' '),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: DsTypography.smallStrong.copyWith(
                            color: c.labelPrimary,
                          ),
                        ),
                        if (report.userActions?.isNotEmpty == true)
                          Text(
                            L10n.tr('ui-timeline.actions'),
                            style: DsTypography.caption.copyWith(
                              color: c.chatStatusWarn,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: DsSpacing.chipIconSize,
                    color: c.labelTertiary,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _period(TimelineReport r) {
    final start = DateTime.fromMillisecondsSinceEpoch(r.start.toInt());
    final end = DateTime.fromMillisecondsSinceEpoch(r.end.toInt());
    String stamp(DateTime dt) =>
        '${dt.month}/${dt.day} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return '${stamp(start)} – ${stamp(end)}';
  }
}
