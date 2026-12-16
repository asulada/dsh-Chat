/// Timeline 条目详情页（任务或报告）：正文 + 四段进度 + 变更历史 + 讨论。
/// 从 timeline_dock.dart 拆出（宪法 §7 单文件 ≤500 行）。
/// 全程只读 —— 不提交讨论、不改任务状态。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/timeline.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'timeline_lists.dart';

class TimelineDetailPage extends StatelessWidget {
  const TimelineDetailPage({
    super.key,
    required this.view,
    required this.colors,
    this.task,
    this.report,
    this.treeId = '',
  });

  final TimelineView view;
  final DsColors colors;
  final TimelineTask? task;
  final TimelineReport? report;
  final String treeId;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final task = this.task;
    final report = this.report;
    final target = task != null
        ? TargetTask(treeId, task.id)
        : report != null
        ? TargetReport(report.id)
        : null;
    final history = task == null
        ? const <TimelineHistoryEntry>[]
        : readHistory(List<dynamic>.from(task.history ?? const []));
    final discussion = target == null
        ? const <TimelineDiscussion>[]
        : readDiscussion(
            List<dynamic>.from(view.annotations ?? const []),
            target,
          );
    final title = task?.title ??
        (report != null ? L10n.tr('ui-timeline.reports') : L10n.tr('ui-timeline.title'));
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgBase,
        surfaceTintColor: Colors.transparent,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DsTypography.h4.copyWith(color: c.labelPrimary),
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: c.labelPrimary),
          onPressed: () => Navigator.of(context).pop(),
          tooltip: L10n.tr('common.close'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (task != null) _taskHeader(task, c),
          if (report != null) _reportHeader(report, c),
          if (discussion.isNotEmpty) ...[
            const SizedBox(height: DsSpacing.blockGap),
            TimelineDiscussionSection(notes: discussion, colors: c),
          ],
          if (history.isNotEmpty) ...[
            const SizedBox(height: DsSpacing.blockGap),
            Text(
              L10n.tr('ui-timeline.history'),
              style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
            ),
            const SizedBox(height: DsSpacing.liGap),
            for (final entry in history) _historyRow(entry, c),
          ],
        ],
      ),
    );
  }

  Widget _taskHeader(TimelineTask task, DsColors c) {
    final status = <String>[
      if (task.priority.isNotEmpty) task.priority,
      timelinePhase(task.status),
      if (task.measure != null) percent(task.measure!.done),
      if (task.steps != null)
        '${task.steps![0]}/${task.steps![1]}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          task.title,
          style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
        ),
        const SizedBox(height: DsSpacing.liGap),
        Text(status, style: DsTypography.caption.copyWith(color: c.labelTertiary)),
        if (task.measure != null) ...[
          const SizedBox(height: DsSpacing.liGap),
          TimelineMeter(measure: task.measure!, colors: c),
        ],
        for (final line in [task.description, task.note, task.details])
          if (line.isNotEmpty) ...[
            const SizedBox(height: DsSpacing.liGap),
            Text(line, style: DsTypography.small.copyWith(color: c.labelPrimary)),
          ],
      ],
    );
  }

  Widget _reportHeader(TimelineReport report, DsColors c) {
    final start = DateTime.fromMillisecondsSinceEpoch(report.start.toInt());
    final end = DateTime.fromMillisecondsSinceEpoch(report.end.toInt());
    String stamp(DateTime dt) =>
        '${dt.month}/${dt.day} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'L${report.level + 1} · ${stamp(start)} – ${stamp(end)}',
          style: DsTypography.caption.copyWith(color: c.labelTertiary),
        ),
        const SizedBox(height: DsSpacing.liGap),
        for (final group in [
          (title: L10n.tr('ui-timeline.progress'), items: report.progress),
          (
            title: L10n.tr('ui-timeline.uncertainties'),
            items: report.uncertainties ?? const <String>[],
          ),
          (
            title: L10n.tr('ui-timeline.actions'),
            items: report.userActions ?? const <String>[],
          ),
        ])
          if (group.items.isNotEmpty) ...[
            const SizedBox(height: DsSpacing.liGap),
            Text(
              group.title,
              style:
                  DsTypography.smallStrong.copyWith(color: c.labelPrimary),
            ),
            for (final line in group.items)
              Padding(
                padding: const EdgeInsets.only(top: DsSpacing.liGap / 2),
                child: Text(
                  line,
                  style: DsTypography.small.copyWith(color: c.labelPrimary),
                ),
              ),
          ],
      ],
    );
  }

  Widget _historyRow(TimelineHistoryEntry entry, DsColors c) {
    final meta = <String>[
      _stamp(entry.at),
      if (entry.progress != null) entry.progress!,
      if (entry.status != null) timelinePhase(entry.status),
    ].join(' · ');
    final body = <String>[
      entry.title,
      entry.note,
      entry.details,
    ].where((s) => s.isNotEmpty).join(' · ');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.settingsCardPadV),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.borderL1, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(meta, style: DsTypography.caption.copyWith(color: c.labelTertiary)),
          const SizedBox(height: DsSpacing.liGap / 2),
          Text(body, style: DsTypography.small.copyWith(color: c.labelPrimary)),
        ],
      ),
    );
  }

  String _stamp(num at) {
    final dt = DateTime.fromMillisecondsSinceEpoch(at.toInt());
    return '${dt.month}/${dt.day} ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  String _two(int n) => n.toString().padLeft(2, '0');
}
