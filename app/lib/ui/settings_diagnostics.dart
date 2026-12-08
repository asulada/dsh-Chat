/// 设置页「诊断日志」分区（`part of settings_page.dart`）。
///
/// 2026-12-08 从 settings_sections.dart 拆出守宪法 §7：记录开关、读取（复制）、
/// 分享、清空（二次确认）、正文图片缓存开关与清理。
part of 'settings_page.dart';

class _DiagnosticsSection extends StatefulWidget {
  const _DiagnosticsSection({required this.colors});

  final DsColors colors;

  @override
  State<_DiagnosticsSection> createState() => _DiagnosticsSectionState();
}

class _DiagnosticsSectionState extends State<_DiagnosticsSection> {
  /// 缓存占用在「清理」后要重算，所以按 State 里的计数触发重建。
  int _cacheTick = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final cache = AssetCache.instance;
    final usage = cache == null ? '当前平台未启用磁盘缓存' : cache.usageLabel();
    // ignore: unused_local_variable
    final _ = _cacheTick;
    return _Section(
      colors: c,
      title: '诊断',
      children: [
        _SwitchRow(
          colors: c,
          title: '记录诊断日志',
          description: '写入应用私有目录 dsh.log，关闭后不再追加。',
          value: appSettings.diagLog,
          onChanged: appSettings.setDiagLog,
        ),
        _ActionRow(
          colors: c,
          icon: Icons.description_outlined,
          title: '读取诊断日志',
          subtitle: '复制尾部 200 KB 到剪贴板（${DshLog.sizeLabel()}）',
          onTap: () => _copyLog(context),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.ios_share,
          title: '分享诊断日志',
          subtitle: '把尾部 200 KB 交给系统分享（邮件/聊天等）',
          onTap: () => _shareLog(context),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.cleaning_services_outlined,
          title: '清空诊断日志',
          subtitle: '删除当前 dsh.log 内容',
          onTap: () => _clearLog(context),
        ),
        _SwitchRow(
          colors: c,
          title: '缓存正文图片',
          description: '图片写入应用私有目录，10 分钟内重复查看不再请求桥；上限 48 MB',
          value: appSettings.imageCache,
          onChanged: appSettings.setImageCache,
        ),
        _ActionRow(
          colors: c,
          icon: Icons.photo_library_outlined,
          title: '清理图片缓存',
          subtitle: usage,
          onTap: () => _clearImageCache(context),
        ),
      ],
    );
  }

  Future<void> _copyLog(BuildContext context) async {
    // 只取尾部：整份 2 MB 进剪贴板会被截断（参考实现实测 2 MB 截）。
    final text = DshLog.tailText();
    final messenger = ScaffoldMessenger.of(context);
    if (text.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: Text('暂无诊断日志', style: DsTypography.small)),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    // 回读对账：Android 上读取剪贴板可能因后台限制失败，读不到不报错，
    // 只把「已写入」改成「已复制（未校验）」。
    var verified = true;
    try {
      final back = await Clipboard.getData(Clipboard.kTextPlain);
      verified = back?.text == text;
    } catch (_) {
      verified = false;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          verified ? '诊断日志尾部已复制' : '已写入剪贴板（未校验）',
          style: DsTypography.small,
        ),
      ),
    );
  }

  Future<void> _shareLog(BuildContext context) async {
    final text = DshLog.tailText();
    final messenger = ScaffoldMessenger.of(context);
    if (text.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: Text('暂无诊断日志', style: DsTypography.small)),
      );
      return;
    }
    final ok = await DshPlatform.share(text);
    if (!ok && mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text('当前平台不支持系统分享', style: DsTypography.small)),
      );
    }
  }

  Future<void> _clearLog(BuildContext context) async {
    final c = widget.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(
          '清空诊断日志？',
          style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          '将删除 dsh.log 中的全部内容。若正在排查问题，建议先「分享诊断日志」留存。',
          style: DsTypography.small.copyWith(
            color: c.labelSecondary,
            height: 1.6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              '取消',
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('清空', style: DsTypography.small),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final removed = DshLog.clear();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          removed < 0 ? '清空失败' : '诊断日志已清空（${formatBytes(removed)}）',
          style: DsTypography.small,
        ),
      ),
    );
  }

  Future<void> _clearImageCache(BuildContext context) async {
    final c = widget.colors;
    final cache = AssetCache.instance;
    if (cache == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('当前平台未启用磁盘缓存', style: DsTypography.small)),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(
          '清理图片缓存？',
          style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          '将删除 ${cache.usageLabel()} 的正文图片缓存。删除后再次查看需要重新从桥取图。',
          style: DsTypography.small.copyWith(
            color: c.labelSecondary,
            height: 1.6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              '取消',
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('清理', style: DsTypography.small),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final removed = await cache.clear();
    clearImageMemoryCache();
    if (!context.mounted) return;
    setState(() => _cacheTick++);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          removed == 0 ? '没有需要清理的图片缓存' : '已清理 ${formatBytes(removed)}',
          style: DsTypography.small,
        ),
      ),
    );
  }
}

// ---------- 关于 ----------

