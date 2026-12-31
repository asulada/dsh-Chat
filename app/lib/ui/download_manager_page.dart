/// 下载管理页（2026-12-31）：查看大文件下载任务（运行中/已暂停/已中断/已完成/失败），
/// 可暂停、继续、重试、打开、分享、删除或清除已完成。
///
/// 状态与持久化在 `bridge/download_center.dart`；入口在「设置 → 通用 → 下载管理」。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/download_center.dart';
import '../bridge/gateway.dart';
import '../design/app_settings.dart';
import '../design/tokens.dart';
import 'file_ops_actions.dart' show formatFileBytes;
import 'window_class.dart';

class DownloadManagerPage extends StatefulWidget {
  const DownloadManagerPage({
    super.key,
    required this.colors,
    required this.gateway,
    this.center,
  });

  final DsColors colors;
  final GatewayClient? gateway;

  /// 测试可传独立实例；默认全局单例。
  final DownloadCenter? center;

  @override
  State<DownloadManagerPage> createState() => _DownloadManagerPageState();
}

class _DownloadManagerPageState extends State<DownloadManagerPage> {
  DownloadCenter get _center => widget.center ?? DownloadCenter.instance;

  @override
  void initState() {
    super.initState();
    if (!_center.loaded) unawaited(_center.ensureLoaded());
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgBase,
        elevation: 0,
        title: Text(
          '下载管理',
          style: DsTypography.pageTitle.copyWith(color: c.labelPrimary),
        ),
        actions: [
          ListenableBuilder(
            listenable: _center,
            builder: (context, _) {
              final hasDone = _center.jobs.any(
                (j) => j.status == DownloadStatus.done,
              );
              if (!hasDone) return const SizedBox.shrink();
              return TextButton(
                onPressed: () => unawaited(_center.clearDone()),
                child: Text(
                  '清除已完成',
                  style: DsTypography.small.copyWith(color: c.brand),
                ),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
            ),
            child: ListenableBuilder(
              listenable: _center,
              builder: (context, _) => _body(c),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(DsColors c) {
    final jobs = _center.jobs;
    if (jobs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(DsSpacing.settingsPadH),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.download_outlined,
                size: 40,
                color: c.labelTertiary,
              ),
              const SizedBox(height: DsSpacing.screenPad),
              Text(
                '还没有大文件下载任务',
                style: DsTypography.base.copyWith(color: c.labelPrimary),
              ),
              const SizedBox(height: DsSpacing.mediaGap),
              Text(
                '大于 ${appSettings.largeFileThresholdMb} MB 的附件会走大文件通道，'
                '下载记录出现在这里，可暂停、继续或删除。',
                textAlign: TextAlign.center,
                style: DsTypography.small.copyWith(color: c.labelTertiary),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsPadH,
        vertical: DsSpacing.settingsPadV,
      ),
      itemCount: jobs.length,
      separatorBuilder: (_, _) => const SizedBox(height: DsSpacing.mediaGap),
      itemBuilder: (context, index) => _row(c, jobs[index]),
    );
  }

  Widget _row(DsColors c, DownloadJob job) {
    final frac = job.fraction;
    final showBar =
        job.status == DownloadStatus.running ||
        job.status == DownloadStatus.paused ||
        job.status == DownloadStatus.interrupted;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.settingsCardPadV + 4,
      ),
      decoration: BoxDecoration(
        color: c.settingsSurface,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(_iconFor(job), size: 22, color: c.brand),
          const SizedBox(width: DsSpacing.mediaGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  job.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.base.copyWith(color: c.labelPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  _statusLine(job),
                  style: DsTypography.small.copyWith(
                    color: job.status == DownloadStatus.failed
                        ? c.danger
                        : c.labelTertiary,
                  ),
                ),
                if (showBar && frac != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: LinearProgressIndicator(
                      value: frac,
                      minHeight: 3,
                      backgroundColor: c.borderL1,
                      valueColor: AlwaysStoppedAnimation<Color>(c.brand),
                    ),
                  ),
                if (job.error != null && job.error!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      job.error!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.caption.copyWith(color: c.danger),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: DsSpacing.mediaGap),
          _actions(c, job),
        ],
      ),
    );
  }

  Widget _actions(DsColors c, DownloadJob job) {
    final switchable =
        job.status == DownloadStatus.paused ||
        job.status == DownloadStatus.interrupted ||
        job.status == DownloadStatus.failed;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (job.status == DownloadStatus.running)
          _iconButton(
            c,
            icon: Icons.pause,
            tip: '暂停',
            onTap: () => unawaited(_center.pause(job.id)),
          ),
        if (switchable)
          _iconButton(
            c,
            icon: Icons.play_arrow,
            tip: job.status == DownloadStatus.failed ? '重试' : '继续',
            onTap: () => unawaited(_resume(job)),
          ),
        if (job.status == DownloadStatus.done) ...[
          _iconButton(
            c,
            icon: Icons.open_in_new,
            tip: '打开',
            onTap: () => unawaited(_open(job)),
          ),
          _iconButton(
            c,
            icon: Icons.share_outlined,
            tip: '分享',
            onTap: () => unawaited(_share(job)),
          ),
        ],
        _iconButton(
          c,
          icon: Icons.delete_outline,
          tip: '删除',
          onTap: () => unawaited(_confirmDelete(job)),
        ),
      ],
    );
  }

  Widget _iconButton(
    DsColors c, {
    required IconData icon,
    required String tip,
    required VoidCallback onTap,
  }) => IconButton(
    tooltip: tip,
    onPressed: onTap,
    icon: Icon(icon, size: 20, color: c.labelSecondary),
    padding: const EdgeInsets.all(4),
    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
    visualDensity: VisualDensity.compact,
  );

  IconData _iconFor(DownloadJob job) {
    final mime = job.mime.toLowerCase();
    if (mime.startsWith('video/')) return Icons.movie_outlined;
    if (mime.startsWith('audio/')) return Icons.audiotrack;
    if (mime.startsWith('image/')) return Icons.image_outlined;
    return Icons.insert_drive_file_outlined;
  }

  String _statusLine(DownloadJob job) {
    final got = formatFileBytes(job.receivedBytes);
    final total = job.totalBytes ?? job.expectedBytes;
    final of = total != null && total > 0 ? ' / ${formatFileBytes(total)}' : '';
    switch (job.status) {
      case DownloadStatus.running:
        final frac = job.fraction;
        final pct = frac == null ? '' : '（${(frac * 100).floor()}%）';
        return '下载中 $got$of$pct';
      case DownloadStatus.paused:
        return '已暂停 · 已下载 $got$of';
      case DownloadStatus.interrupted:
        return '已中断 · 已下载 $got$of，点继续接着下';
      case DownloadStatus.done:
        return '已完成 · ${formatFileBytes(job.receivedBytes)}';
      case DownloadStatus.failed:
        return '下载失败';
    }
  }

  Future<void> _resume(DownloadJob job) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _center.resume(job.id, gateway: widget.gateway);
    } on StateError catch (e) {
      if (!messenger.mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _open(DownloadJob job) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await _center.open(job.id);
    if (!ok && messenger.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('没有可打开它的应用，或文件已被清理')),
      );
    }
  }

  Future<void> _share(DownloadJob job) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await _center.share(job.id);
    if (!ok && messenger.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('没有可分享它的应用，或文件已被清理')),
      );
    }
  }

  Future<void> _confirmDelete(DownloadJob job) async {
    final c = widget.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(
          '删除下载',
          style: DsTypography.h4.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          '删除「${job.name}」？本地已下载的文件/断点会一起删掉。',
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(
              '取消',
              style: DsTypography.small.copyWith(color: c.labelPrimary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(
              '删除',
              style: DsTypography.smallStrong.copyWith(color: c.danger),
            ),
          ),
        ],
      ),
    );
    if (ok == true) await _center.remove(job.id);
  }
}
