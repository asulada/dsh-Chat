/// 团队面板：`agent-team` 独立帧的展示层（成员 / 共享任务 / 三态空态）。
/// 与「智能团队」投影不同，这里能表达 `migration-required` / `unavailable`
/// ——两者没有投影正文，绝不能渲染成「空团队」，必须各给一句人话 + 重试。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../bridge/team_frames.dart';
import '../design/tokens.dart';
import 'window_class.dart';

/// 团队面板整页（顶栏菜单 / 二级页 push 用）。
class TeamViewPage extends StatelessWidget {
  const TeamViewPage({
    super.key,
    required this.gateway,
    required this.sessionId,
    required this.colors,
  });

  final GatewayClient gateway;
  final String sessionId;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgLayer1,
        foregroundColor: c.labelPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text('智能团队',
            style: DsTypography.pageTitle.copyWith(color: c.labelPrimary)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
            ),
            child: TeamViewBody(
              gateway: gateway,
              sessionId: sessionId,
              colors: c,
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开团队面板（独立二级页）。
Future<void> showTeamView(
  BuildContext context, {
  required GatewayClient gateway,
  required String sessionId,
  required DsColors colors,
}) {
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => TeamViewPage(
      gateway: gateway,
      sessionId: sessionId,
      colors: colors,
    ),
  ));
}

/// 可嵌入的团队面板主体：自己拉 `agent-team` 帧，管加载 / 错误 / 三态。
class TeamViewBody extends StatefulWidget {
  const TeamViewBody({
    super.key,
    required this.gateway,
    required this.sessionId,
    required this.colors,
  });

  final GatewayClient gateway;
  final String sessionId;
  final DsColors colors;

  @override
  State<TeamViewBody> createState() => _TeamViewBodyState();
}

class _TeamViewBodyState extends State<TeamViewBody> {
  AgentTeamView? _view;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final view = await widget.gateway.agentTeam(widget.sessionId);
      if (!mounted) return;
      setState(() {
        _view = view;
        _loading = false;
      });
    } on RequestException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '读取团队投影失败：$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final error = _error;
    if (error != null) {
      return ListView(
        padding: const EdgeInsets.all(DsSpacing.blockGap),
        children: [
          _EmptyPanel(
            colors: c,
            icon: Icons.error_outline,
            title: '团队投影读取失败',
            note: error,
            onRetry: _load,
          ),
        ],
      );
    }
    final view = _view;
    if (view == null) {
      return ListView(
        padding: const EdgeInsets.all(DsSpacing.blockGap),
        children: [
          _EmptyPanel(
            colors: c,
            icon: Icons.groups_outlined,
            title: '团队投影状态未知',
            note: '没有拿到团队投影应答，请重试。',
            onRetry: _load,
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(DsSpacing.screenPad,
          DsSpacing.blockGap, DsSpacing.screenPad, DsSpacing.blockGap),
      children: [
        _stateNote(c, view),
        const SizedBox(height: DsSpacing.blockGap),
        if (!view.isReady)
          _emptyForState(c, view)
        else if (view.members.isEmpty && view.tasks.isEmpty)
          _EmptyPanel(
            colors: c,
            icon: Icons.groups_outlined,
            title: '这个会话还没有团队',
            note: '团队组建后，成员和共享任务会显示在这里。',
            onRetry: _load,
          )
        else
          ..._content(c, view),
      ],
    );
  }

  /// 顶部状态说明：`teamProjectionNote` 的空串表示可用，换成正面提示。
  Widget _stateNote(DsColors c, AgentTeamView view) {
    final ready = view.isReady;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.activityStripPadV,
      ),
      decoration: BoxDecoration(
        color: ready ? c.settingsSurface : c.settingsWarnBg,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(children: [
        Icon(
          ready ? Icons.groups_outlined : Icons.info_outline,
          size: DsSpacing.actionIconSize,
          color: ready ? c.brand : c.chatStatusWarn,
        ),
        const SizedBox(width: DsSpacing.actionIconGap),
        Expanded(
          child: Text(
            ready ? '团队投影已就绪' : view.stateNote,
            style: DsTypography.small.copyWith(
              color: ready ? c.labelSecondary : c.settingsWarnFg,
            ),
          ),
        ),
      ]),
    );
  }
  /// 三种「不能当空团队」的状态：各自标题 + 说明 + 重试。
  Widget _emptyForState(DsColors c, AgentTeamView view) {
    final (title, hint) = switch (view.state) {
      TeamProjectionState.migrationRequired => (
          '该会话尚未迁移到团队投影',
          '升级内核后重开这个会话，团队投影会重新生成。',
        ),
      TeamProjectionState.unavailable => (
          '团队投影暂不可用',
          '桥暂时给不出这个会话的团队数据，稍后重试。',
        ),
      TeamProjectionState.ready => (
          '团队投影暂不可用',
          '状态为可用但正文缺席，请重试。',
        ),
      TeamProjectionState.unknown => (
          '团队投影状态未知',
          '请升级桥或内核后重试。',
        ),
    };
    return _EmptyPanel(
      colors: c,
      icon: Icons.groups_outlined,
      title: title,
      note: hint,
      onRetry: _load,
    );
  }
  List<Widget> _content(DsColors c, AgentTeamView view) {
    final titles = <String, String>{
      for (final task in view.tasks)
        task.id: task.subject.isEmpty ? task.id : task.subject,
    };
    final failure = view.failure;
    return [
      if (failure != null && failure.isNotEmpty) ...[
        Text(failure, style: DsTypography.small.copyWith(color: c.danger)),
        const SizedBox(height: DsSpacing.liGap),
      ],
      _sectionTitle(c, '成员（${view.members.length}）'),
      if (view.members.isEmpty)
        _muted(c, '暂无成员')
      else
        for (final member in view.members) _memberRow(c, member),
      const SizedBox(height: DsSpacing.blockGap),
      _sectionTitle(
        c,
        '任务（${view.completedTaskCount}/${view.tasks.length} 完成）',
      ),
      if (view.tasks.isEmpty)
        _muted(c, '暂无任务')
      else
        for (final task in view.tasks) _taskCard(c, task, titles),
    ];
  }
  Widget _sectionTitle(DsColors c, String text) => Padding(
        padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
        child: Text(text,
            style: DsTypography.smallStrong.copyWith(color: c.labelPrimary)),
      );
  Widget _muted(DsColors c, String text) => Padding(
        padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
        child: Text(text,
            style: DsTypography.caption.copyWith(color: c.labelTertiary)),
      );
  Widget _memberRow(DsColors c, AgentTeamMember member) {
    final name = member.name.isEmpty ? member.id : member.name;
    final error = member.error ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: DsSpacing.liGap),
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsCardPadH,
        vertical: DsSpacing.cellPadV,
      ),
      decoration: BoxDecoration(
        color: c.settingsField,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: DsSpacing.nestedListGap),
          child: Container(
            width: DsSpacing.drawerStatusDot,
            height: DsSpacing.drawerStatusDot,
            decoration: BoxDecoration(
              color: member.isFailed ? c.danger : c.chatStatusOk,
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: DsSpacing.actionIconGap),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DsTypography.smallStrong.copyWith(color: c.labelPrimary)),
            Text(
              '${teamRoleLabel(member.role)} · ${teamPhaseLabel(member.phase)}',
              style: DsTypography.caption.copyWith(color: c.labelSecondary),
            ),
            if (error.isNotEmpty)
              Text(
                error,
                style: DsTypography.caption.copyWith(color: c.labelTertiary),
              ),
          ]),
        ),
      ]),
    );
  }
  Widget _taskCard(
    DsColors c,
    AgentTeamTask task,
    Map<String, String> titles,
  ) {
    final subject = task.subject.isEmpty ? task.id : task.subject;
    final blocked = <String>[
      for (final id in task.blockedBy) titles[id] ?? id,
    ].where((title) => title.isNotEmpty).toList();
    final owner = task.ownerName ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: DsSpacing.liGap),
      padding: const EdgeInsets.all(DsSpacing.settingsCardPadH),
      decoration: BoxDecoration(
        color: c.settingsSurface,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(subject,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: DsTypography.smallStrong.copyWith(color: c.labelPrimary)),
          ),
          const SizedBox(width: DsSpacing.liGap),
          _statusChip(c, task.status),
        ]),
        if (task.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.nestedListGap),
            child: Text(task.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: DsTypography.caption.copyWith(color: c.labelSecondary)),
          ),
        if (owner.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.nestedListGap),
            child: Text('负责人：$owner',
                style: DsTypography.caption.copyWith(color: c.labelSecondary)),
          ),
        if (blocked.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.nestedListGap),
            child: Text('被阻塞：${blocked.join('、')}',
                style: DsTypography.caption.copyWith(color: c.labelSecondary)),
          ),
        if (task.writeScopes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.liGap),
            child: Wrap(
              spacing: DsSpacing.settingsChipGap,
              runSpacing: DsSpacing.settingsChipGap,
              children: [
                for (final scope in task.writeScopes) _scopeChip(c, scope),
              ],
            ),
          ),
      ]),
    );
  }

  Widget _statusChip(DsColors c, String status) {
    final color = _taskStatusColor(c, status);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.settingsChipPadH,
        vertical: DsSpacing.nestedListGap,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: DsSpacing.statusTintAlpha),
        borderRadius: BorderRadius.circular(DsSpacing.settingsChipRadius),
      ),
      child: Text(teamTaskStatusLabel(status),
          style: DsTypography.caption.copyWith(color: color)),
    );
  }
  Widget _scopeChip(DsColors c, String scope) => Container(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.settingsChipPadH,
          vertical: DsSpacing.nestedListGap,
        ),
        decoration: BoxDecoration(
          color: c.settingsField,
          borderRadius: BorderRadius.circular(DsSpacing.settingsChipRadius),
        ),
        child: Text(scope,
            style: DsTypography.caption.copyWith(color: c.labelSecondary)),
      );
}

/// 成员的 role 线值 → 中文（未知值原样保留）。
String teamRoleLabel(String raw) => switch (raw) {
      'lead' => '负责人',
      'teammate' => '成员',
      _ => raw.isEmpty ? '成员' : raw,
    };

/// 成员的 phase 线值 → 中文（未知值原样保留）。
String teamPhaseLabel(String raw) => switch (raw) {
      'active' => '活跃',
      'failed' => '失败',
      'idle' => '空闲',
      'completed' => '完成',
      'pending' => '待命',
      _ => raw.isEmpty ? '未知' : raw,
    };

/// 任务 status 线值 → 中文（未知值原样保留）。
String teamTaskStatusLabel(String raw) => switch (raw) {
      'pending' => '待处理',
      'in_progress' => '进行中',
      'completed' => '已完成',
      'blocked' => '已阻塞',
      'failed' => '失败',
      _ => raw.isEmpty ? '未知' : raw,
    };

Color _taskStatusColor(DsColors c, String status) => switch (status) {
      'completed' => c.chatStatusOk,
      'failed' => c.danger,
      'blocked' => c.danger,
      'in_progress' => c.brand,
      _ => c.labelTertiary,
    };

/// 三态 / 读取失败共用的空态面板：标题 + 说明 + 可选重试。
class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel({
    required this.colors,
    required this.icon,
    required this.title,
    required this.note,
    this.onRetry,
  });

  final DsColors colors;
  final IconData icon;
  final String title;
  final String note;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final retry = onRetry;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.blockGap),
      child: Column(children: [
        Icon(icon, size: DsSpacing.fabSize, color: c.labelTertiary),
        const SizedBox(height: DsSpacing.liGap),
        Text(title,
            textAlign: TextAlign.center,
            style: DsTypography.smallStrong.copyWith(color: c.labelSecondary)),
        const SizedBox(height: DsSpacing.nestedListGap),
        Text(note,
            textAlign: TextAlign.center,
            style: DsTypography.caption.copyWith(color: c.labelTertiary)),
        if (retry != null) ...[
          const SizedBox(height: DsSpacing.liGap),
          TextButton.icon(
            onPressed: retry,
            icon: const Icon(Icons.refresh, size: DsSpacing.actionIconSize),
            label: const Text('重试'),
          ),
        ],
      ]),
    );
  }
}
