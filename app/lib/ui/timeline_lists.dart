/// Timeline Sheet 内的共享小部件：四段进度条、树选择胶囊、讨论分页。
/// 从 timeline_dock.dart 拆出（宪法 §7 单文件 ≤500 行）。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/timeline.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';

/// 状态 → 文案（对齐上游 phase()）。公开给 dock / detail 共用。
String timelinePhase(String? status) => switch (status) {
      'done' => L10n.tr('ui-timeline.status.done'),
      'active' => L10n.tr('ui-timeline.status.active'),
      'blocked' => L10n.tr('ui-timeline.status.blocked'),
      'paused' => L10n.tr('ui-timeline.status.paused'),
      'pending' => L10n.tr('ui-timeline.status.pending'),
      _ => L10n.tr('ui-timeline.unknown'),
    };

/// 四段进度条（done/active/blocked/pending 按 measure 比例着色）。
class TimelineMeter extends StatelessWidget {
  const TimelineMeter({super.key, required this.measure, required this.colors});

  final TimelineMeasure measure;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final palette = <String, Color>{
      'done': c.diffAdd,
      'active': c.brand,
      'blocked': c.chatStatusWarn,
      'pending': c.borderL2,
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(DsSpacing.chipRadius),
      child: SizedBox(
        height: 6,
        child: Row(
          children: [
            for (final key in const ['done', 'active', 'blocked', 'pending'])
              if (measure[key] > 0)
                Expanded(
                  flex: (measure[key] * 100).round().clamp(1, 100),
                  child: Container(color: palette[key]),
                ),
          ],
        ),
      ),
    );
  }
}

/// 树选择胶囊行（多棵树时横向滑动切换）。
class TimelineChoices extends StatelessWidget {
  const TimelineChoices({
    super.key,
    required this.items,
    required this.selected,
    required this.choose,
    required this.colors,
  });

  final List<({String id, String title})> items;
  final String selected;
  final ValueChanged<String> choose;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    if (items.length < 2) return const SizedBox.shrink();
    final c = colors;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: DsSpacing.chipGap),
        itemBuilder: (context, index) {
          final item = items[index];
          final chosen = item.id == selected;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Material(
                color: chosen ? c.bgOverlay : Colors.transparent,
                borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
                child: InkWell(
                  onTap: () => choose(item.id),
                  borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: DsSpacing.settingsCardPadH,
                      vertical: 6,
                    ),
                    child: Center(
                      child: Text(
                        item.title,
                        maxLines: 2,
                        style: DsTypography.small.copyWith(
                          color: c.labelPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 讨论列表：单条问答可达 8000 字，按 8 条一页分页，避免一次铺满。
class TimelineDiscussionSection extends StatefulWidget {
  const TimelineDiscussionSection({
    super.key,
    required this.notes,
    required this.colors,
  });

  final List<TimelineDiscussion> notes;
  final DsColors colors;

  @override
  State<TimelineDiscussionSection> createState() =>
      _TimelineDiscussionSectionState();
}

class _TimelineDiscussionSectionState extends State<TimelineDiscussionSection> {
  static const int _pageSize = 8;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final notes = widget.notes;
    final pages = (notes.length / _pageSize).ceil();
    final start = (_page < pages ? _page : 0) * _pageSize;
    final end = (start + _pageSize).clamp(0, notes.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          L10n.tr('ui-timeline.discussion'),
          style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
        ),
        if (pages > 1) ...[
          const SizedBox(height: DsSpacing.liGap),
          TimelineChoices(
            items: [
              for (var i = 0; i < pages; i++)
                (
                  id: '$i',
                  title: '${i * _pageSize + 1}–${((i + 1) * _pageSize).clamp(0, notes.length)}',
                ),
            ],
            selected: '$_page',
            choose: (id) => setState(() => _page = int.tryParse(id) ?? 0),
            colors: c,
          ),
        ],
        const SizedBox(height: DsSpacing.liGap),
        for (final note in notes.sublist(start, end)) ...[
          Text(
            _stamp(note.at),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
          const SizedBox(height: DsSpacing.sepGap / 2),
          Text(
            note.text,
            style: DsTypography.small.copyWith(color: c.labelPrimary),
          ),
          if (note.reply.isNotEmpty) ...[
            const SizedBox(height: DsSpacing.sepGap / 2),
            Text(
              '${L10n.tr('ui-timeline.reply')} · ${note.reply}',
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
          ],
          const SizedBox(height: DsSpacing.blockGap),
        ],
      ],
    );
  }
}

/// 时间戳：月/日 时:分（与上游 toLocaleString 同口径，固定本地时区）。
String _stamp(num at) {
  final dt = DateTime.fromMillisecondsSinceEpoch(at.toInt());
  return '${dt.month}/${dt.day} ${_two(dt.hour)}:${_two(dt.minute)}';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// 任务树列表：顶部树选择 + 描述 + 整体进度，下面逐级可折叠的任务行。
class TimelineTasksView extends StatefulWidget {
  const TimelineTasksView({
    super.key,
    required this.view,
    required this.tree,
    required this.plan,
    required this.colors,
    required this.onChooseTree,
    required this.onOpenTask,
  });

  final TimelineView view;
  final Tree? tree;
  final TimelineTree? plan;
  final DsColors colors;
  final ValueChanged<String> onChooseTree;
  final ValueChanged<TimelineTask> onOpenTask;

  @override
  State<TimelineTasksView> createState() => _TimelineTasksViewState();
}

class _TimelineTasksViewState extends State<TimelineTasksView> {
  final Set<String> _collapsed = {};

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final tree = widget.tree;
    final plan = widget.plan;
    final view = widget.view;
    final discussion = tree == null
        ? const <TimelineDiscussion>[]
        : readDiscussion(
            List<dynamic>.from(view.annotations ?? const []),
            TargetTree(tree.id),
          );
    final rows = plan == null
        ? const <TimelineTask>[]
        : visibleTasks(plan.roots, _collapsed);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: rows.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TimelineChoices(
                items: [
                  for (final t in view.trees) (id: t.id, title: t.title),
                ],
                selected: tree?.id ?? '',
                choose: widget.onChooseTree,
                colors: c,
              ),
              const SizedBox(height: DsSpacing.liGap),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tree?.title ?? L10n.tr('ui-timeline.title'),
                      style:
                          DsTypography.smallStrong.copyWith(color: c.labelPrimary),
                    ),
                  ),
                  if (plan?.measure != null)
                    Text(
                      percent(plan!.measure!.done),
                      style:
                          DsTypography.smallStrong.copyWith(color: c.labelPrimary),
                    ),
                ],
              ),
              if (plan?.measure != null) ...[
                const SizedBox(height: DsSpacing.liGap),
                TimelineMeter(measure: plan!.measure!, colors: c),
              ],
              if (tree?.description.isNotEmpty == true) ...[
                const SizedBox(height: DsSpacing.liGap),
                Text(
                  tree!.description,
                  style: DsTypography.small.copyWith(color: c.labelSecondary),
                ),
              ],
              const SizedBox(height: DsSpacing.liGap),
            ],
          );
        }
        if (index == rows.length + 1) {
          return discussion.isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: DsSpacing.blockGap),
                  child: TimelineDiscussionSection(
                    notes: discussion,
                    colors: c,
                  ),
                );
        }
        // index 0 是 header，index rows.length+1 是讨论 footer；
        // 任务行占 index 1..rows.length，故取 rows[index-1]。
        return _taskRow(rows[index - 1], c);
      },
    );
  }

  Widget _taskRow(TimelineTask task, DsColors c) {
    final expanded = !_collapsed.contains(task.id);
    final status = <String>[
      if (task.priority.isNotEmpty) task.priority,
      timelinePhase(task.status),
      if (task.measure != null) percent(task.measure!.done),
    ].join(' · ');
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: c.borderL1, width: 1),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: (task.depth.clamp(0, 5) * DsSpacing.processIndent * 4).toDouble(),
            child: task.children.isNotEmpty
                ? IconButton(
                    onPressed: () => setState(() {
                      if (_collapsed.contains(task.id)) {
                        _collapsed.remove(task.id);
                      } else {
                        _collapsed.add(task.id);
                      }
                    }),
                    icon: Icon(
                      expanded ? Icons.expand_more : Icons.chevron_right,
                      size: DsSpacing.menuIconSize,
                      color: c.labelTertiary,
                    ),
                  )
                : null,
          ),
          Expanded(
            child: InkWell(
              onTap: () => widget.onOpenTask(task),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: DsSpacing.settingsCardPadV,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      style: DsTypography.smallStrong.copyWith(
                        color: c.labelPrimary,
                      ),
                    ),
                    Text(
                      status,
                      style: DsTypography.caption.copyWith(
                        color: task.status == 'blocked'
                            ? c.chatStatusWarn
                            : c.labelTertiary,
                      ),
                    ),
                    if (task.note.isNotEmpty)
                      Text(
                        task.note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: DsTypography.small.copyWith(
                          color: c.labelSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

