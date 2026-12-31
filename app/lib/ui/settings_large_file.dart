/// 设置页「通用」分区：大文件下载阈值（2026-12-31）。
///
/// 大于阈值的文件在 Android 上走 `bridge/large_file_download.dart` 的
/// HTTP Range 分块落盘 + 断点续传通道；其它平台暂未接原生按路径打开，仍读字节。
part of 'settings_page.dart';

/// 「设置 → 通用」里的下载管理入口（2026-12-31）：跳到 `ui/download_manager_page.dart`。
class _DownloadManagerRow extends StatelessWidget {
  const _DownloadManagerRow({required this.colors, required this.gateway});

  final DsColors colors;
  final GatewayClient? gateway;

  @override
  Widget build(BuildContext context) {
    return _ActionRow(
      colors: colors,
      icon: Icons.download_for_offline_outlined,
      title: '下载管理',
      subtitle: '查看下载中、已暂停、已中断和已完成的大文件，可继续、打开或删除',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              DownloadManagerPage(colors: colors, gateway: gateway),
        ),
      ),
    );
  }
}

class _LargeFileThresholdRow extends StatelessWidget {
  const _LargeFileThresholdRow({required this.colors});

  final DsColors colors;

  Future<void> _edit(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final controller = TextEditingController(
      text: '${appSettings.largeFileThresholdMb}',
    );
    final picked = await showDialog<int>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          '大文件下载阈值',
          style: DsTypography.h4.copyWith(color: colors.labelPrimary),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '大于这个大小的文件改走大文件下载通道：分块落盘、断了可续传，'
              '不再整份读进内存。单位 MB（1–2048，默认 50，仅 Android 生效）。',
              style: DsTypography.caption.copyWith(
                color: colors.labelTertiary,
              ),
            ),
            const SizedBox(height: DsSpacing.composerKeyGap),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                suffixText: 'MB',
                hintText: '50',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: Text(
              '取消',
              style: DsTypography.small.copyWith(color: colors.labelPrimary),
            ),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialog).pop(int.tryParse(controller.text.trim())),
            child: Text(
              '保存',
              style: DsTypography.smallStrong.copyWith(color: colors.brand),
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    final n = clampLargeFileThresholdMb(picked);
    appSettings.setLargeFileThresholdMb(n);
    if (n != picked) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('已调整为 $n MB（允许 1–2048）', style: DsTypography.small),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mb = appSettings.largeFileThresholdMb;
    return _ActionRow(
      colors: colors,
      icon: Icons.download_outlined,
      title: '大文件下载阈值',
      subtitle: '当前 $mb MB，更大的文件分块下载、断点续传（Android）',
      onTap: () => _edit(context),
    );
  }
}
