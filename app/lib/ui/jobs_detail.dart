part of 'jobs_sheet.dart';

// 从 jobs_sheet.dart 拆出（宪法 §7 控行数）：详情面板与任务行渲染。
// 用 extension 而不是散在库顶层的函数——同库内仍是 `_JobsSheetState` 的成员，
// 私有字段与 `_c`/`_ctrl` 照旧可见（照 composer_build.dart 的既有写法）。
extension _JobsDetail on _JobsSheetState {
  Widget _detailBody(JobInfo job) {
    final meta = <String>[
      '${job.kind} · 开始于 ${formatJobTime(job.startedAt)}',
      if (job.owner?.isNotEmpty ?? false) '发起者：${job.owner}',
      if (job.detail?.isNotEmpty ?? false) '结束原因：${job.detail}',
    ].join('\n');
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpacing.screenPad,
            0,
            DsSpacing.screenPad,
            DsSpacing.liGap,
          ),
          child: Text(
            meta,
            style: DsTypography.caption.copyWith(color: _c.labelTertiary),
          ),
        ),
        Expanded(child: _outputBody(job)),
      ],
    );
  }

  Widget _outputBody(JobInfo job) {
    final c = _c;
    if (_outputLoading) return _loading();
    final error = _outputError;
    if (error != null) {
      return _message(error, retry: () => unawaited(_loadOutput(job.id)));
    }
    final output = _output;
    if (output == null || output.isEmpty) {
      return _message('这个任务还没有产生输出');
    }
    final warn = output.truncated;
    return Column(
      children: [
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
            padding: const EdgeInsets.all(DsSpacing.codeBlockPad),
            decoration: BoxDecoration(
              color: c.mdCodeBlockBg,
              borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                output.output,
                style: DsTypography.codeBlock.copyWith(
                  fontFamily: DsTypography.codeFamily,
                  color: c.mdCodeBlockText,
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(DsSpacing.liGap),
          child: Row(
            children: [
              Icon(
                warn ? Icons.info_outline : Icons.notes,
                size: DsSpacing.chipIconSize,
                color: warn ? c.settingsWarnFg : c.labelTertiary,
              ),
              const SizedBox(width: DsSpacing.chipIconGap),
              Expanded(
                child: Text(
                  warn
                      ? '输出较长，较早的部分已被桥端裁剪，无法再取回'
                      : '输出 ${output.output.length} 字符',
                  style: DsTypography.caption.copyWith(
                    color: warn ? c.settingsWarnFg : c.labelTertiary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle(String title, int count) {
    return Padding(
      padding: const EdgeInsets.only(
        top: DsSpacing.blockGap,
        bottom: DsSpacing.liGap,
      ),
      child: Text(
        '$title · $count',
        style: DsTypography.caption.copyWith(color: _c.labelTertiary),
      ),
    );
  }

  Widget _loading() => Center(
    child: SizedBox(
      width: 20,
      height: 20,
      child: CircularProgressIndicator(strokeWidth: 2, color: _c.brand),
    ),
  );

  Widget _message(String text, {VoidCallback? retry}) {
    final c = _c;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: DsTypography.small.copyWith(
                color: retry == null ? c.labelTertiary : c.settingsWarnFg,
              ),
            ),
            if (retry != null)
              TextButton(onPressed: retry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }

  Widget _emptyBox() {
    final c = _c;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt_outlined, size: 36, color: c.labelTertiary),
            const SizedBox(height: 8),
            Text(
              '这个会话没有后台任务',
              style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
            ),
            const SizedBox(height: 4),
            Text(
              '任务由工具在后台启动，运行中的任务会显示在这里。',
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(JobInfo job, {VoidCallback? onStop}) {
    final c = _c;
    // 老桥缺 job-kill 位时不给按钮（点了只会永挂等应答）。
    final stop = CapabilityGate.enabled(_ctrl.gateway, DsCapabilities.jobKill)
        ? onStop
        : null;
    final progress = job.progressLine;
    final start = formatJobTime(job.startedAt);
    final end = job.finishedAt;
    return Material(
      color: c.none,
      child: InkWell(
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
        onTap: _outputEnabled ? () => unawaited(_open(job)) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _jobIcon(job.kind),
                size: DsSpacing.menuIconSize,
                color: job.isLive ? c.brand : c.labelTertiary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            job.label.isEmpty ? job.id : job.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DsTypography.smallStrong.copyWith(
                              color: c.labelPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _statusChip(job),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      end == null ? start : '$start — ${formatJobTime(end)}',
                      style: DsTypography.caption.copyWith(
                        color: c.labelTertiary,
                      ),
                    ),
                    if (progress.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        progress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DsTypography.caption.copyWith(
                          color: c.labelSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (stop != null) ...[
                const SizedBox(width: 4),
                TextButton(
                  key: ValueKey('job-stop-${job.id}'),
                  onPressed: _busy ? null : stop,
                  child: Text('停止', style: TextStyle(color: c.danger)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusChip(JobInfo job) {
    final c = _c;
    final (Color bg, Color fg) = switch (job.phase) {
      JobPhase.running => (c.chipSelectedBg, c.chipSelectedFg),
      JobPhase.failed => (c.settingsWarnBg, c.danger),
      JobPhase.finished => (c.bgOverlay, c.labelTertiary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.chipPadH,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(DsSpacing.chipRadius),
      ),
      child: Text(
        job.status.label,
        style: DsTypography.caption.copyWith(color: fg),
      ),
    );
  }

  IconData _jobIcon(String kind) => switch (kind) {
    'subagent' => Icons.smart_toy_outlined,
    'bash' || 'shell' || 'command' => Icons.terminal,
    _ => Icons.bolt,
  };
}
