part of 'settings_page.dart';

// ---------- 帮助与合规 ----------
//
// 上架要求：应用内必须能到达隐私政策与举报入口（鸿蒙 50104 §7.5、§12.17）。
// 举报走公开仓库 Issue（legal_docs.dart 的 kIssuesUrl），应用不运营服务器，
// 因此页内同时说明「无法直接删除第三方服务端内容」。
//
// 2026-11-30：新增「撤回同意并清除本地数据」入口（隐私政策第六节承诺）。


class _LegalSection extends StatelessWidget {
  const _LegalSection({required this.colors});

  final DsColors colors;

  void _open(BuildContext context, LegalDocKind kind) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LegalPage(kind: kind, colors: colors),
      ),
    );
  }

  /// 撤回同意并清除本地数据（隐私政策第六节承诺的入口）。
  ///
  /// 删的是本机上的 shared_preferences 与诊断日志；应用不运营服务器，
  /// 所以不存在「云端数据删除」这一步。撤回后同意标记被删除，重启应用会
  /// 重新出现同意页。
  Future<void> _wipeLocalData(BuildContext context) async {
    final c = colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgLayer1,
        title: Text(
          '撤回同意并清除本地数据？',
          style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          '将删除本机上的连接凭证、主机记录、本地偏好、通知偏好与诊断日志，'
          '并撤回此前的同意；重启应用后需要重新同意。'
          '你自备服务端中的数据不受影响。',
          style: DsTypography.small.copyWith(color: c.labelSecondary, height: 1.6),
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
            style: FilledButton.styleFrom(backgroundColor: c.brand),
            child: Text(
              '清除并撤回',
              style: DsTypography.smallStrong.copyWith(color: c.onBrand),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final done = await LocalDataWipe.wipeAll();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          done
              ? '本地数据已清除，请重启应用重新同意隐私政策。'
              : '清除未完全成功，请重启应用后重试。',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return _Section(
      colors: c,
      title: '帮助与合规',
      children: [
        _LinkRow(
          colors: c,
          icon: Icons.privacy_tip_outlined,
          title: '隐私政策',
          subtitle: '不收集个人信息；数据只在你与自备服务端之间流动',
          onTap: () => _open(context, LegalDocKind.privacy),
        ),
        _LinkRow(
          colors: c,
          icon: Icons.description_outlined,
          title: '用户协议',
          subtitle: '使用规范、AI 生成内容的标识与责任划分',
          onTap: () => _open(context, LegalDocKind.agreement),
        ),
        _LinkRow(
          colors: c,
          icon: Icons.flag_outlined,
          title: '投诉与举报',
          subtitle: '提交违法违规内容线索，$kReportSlaDays 个工作日内答复',
          onTap: () => _open(context, LegalDocKind.report),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.delete_outline,
          title: '撤回同意并清除本地数据',
          subtitle: '删除本机凭证、偏好与日志，并重新弹出同意页',
          onTap: () => _wipeLocalData(context),
        ),
      ],
    );
  }
}
