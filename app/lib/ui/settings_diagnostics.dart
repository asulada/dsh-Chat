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
  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s80'),
      children: [
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s81'),
          description: L10n.tr('settings.s82'),
          value: appSettings.diagLog,
          onChanged: appSettings.setDiagLog,
        ),
        _ActionRow(
          colors: c,
          icon: Icons.description_outlined,
          title: L10n.tr('settings.s83'),
          subtitle: L10n.tr('settings.s84', {'size': DshLog.sizeLabel()}),
          onTap: () => _copyLog(context),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.ios_share,
          title: L10n.tr('settings.s85'),
          subtitle: L10n.tr('settings.s86'),
          onTap: () => _shareLog(context),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.cleaning_services_outlined,
          title: '清理诊断日志',
          subtitle: '清空 dsh.log（当前 ${DshLog.sizeLabel()}），清空后不可恢复',
          onTap: () => _clearLog(context),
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
        SnackBar(
          content: Text(L10n.tr('settings.s92'), style: DsTypography.small),
        ),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    // 写完立刻读回来对账：各家 ROM 的剪贴板上限差别很大（ColorOS 实测几十行），
    // 悄悄截断比失败更害人。
    String got = '';
    try {
      got = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } catch (_) {
      // 读不回来（部分平台只写不读）就当没截断，别把正常复制说成失败。
    }
    final kept = got.isNotEmpty && got.length < text.length ? got : text;
    final lines = '\n'.allMatches(kept).length + 1;
    final truncated = got.isNotEmpty && got.length < text.length;
    if (truncated) DshLog.w('diag copy truncated kept=$lines lines');
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          truncated
              ? '这台设备只收下前 $lines 行（剪贴板限制），整份 ${DshLog.sizeLabel()} 请用「分享日志文件」'
              : '已复制最近一段（整份 ${DshLog.sizeLabel()}），要全文请用「分享日志文件」',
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
        SnackBar(
          content: Text(L10n.tr('settings.s92'), style: DsTypography.small),
        ),
      );
      return;
    }
    final ok = await DshPlatform.share(text);
    if (!ok && mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(L10n.tr('settings.s95'), style: DsTypography.small),
        ),
      );
    }
  }

  Future<void> _clearLog(BuildContext context) async {
    final c = widget.colors;
    final messenger = ScaffoldMessenger.of(context);
    final before = DshLog.sizeLabel();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(
          '清理诊断日志？',
          style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          '当前 $before，清空后无法恢复。建议先用「分享日志文件」留一份。',
          style: DsTypography.small.copyWith(
            color: c.labelSecondary,
            height: 1.6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              L10n.tr('settings.s76'),
              style: DsTypography.small.copyWith(color: c.labelTertiary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(L10n.tr('settings.s98'), style: DsTypography.small),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final done = DshLog.clear();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          done
              ? '诊断日志已清空（$before → ${DshLog.sizeLabel()}）'
              : '清空失败：日志文件不可写',
          style: DsTypography.small,
        ),
      ),
    );
  }

}

// ---------- 关于 ----------
