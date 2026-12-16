/// DS Bot 房间工作台（2026-12-16 群聊协作深化）：从 `state()` 投影里取
/// 本房间的目标与待办（带 id），支持目标草稿、待办完成、任务备注/取消。
/// 写操作走既有幂等端点 goal-draft / room-todo / task-note / task-cancel；
/// 只读态只看不写。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../bridge/gateway_events.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'ds_bot_widgets.dart';
import 'window_class.dart';

/// 打开房间工作台 Sheet（从群聊聊天页 AppBar 入口调用）。
Future<void> showDsBotRoomWork(
  BuildContext context, {
  required DsColors colors,
  required DsBotClient client,
  required String roomId,
  required bool writable,
  required Future<void> Function() onChanged,
}) => showModalBottomSheet<void>(
      context: context,
      constraints: modalSheetConstraints(context),
      backgroundColor: colors.bgLayer1,
      isScrollControlled: true,
      builder: (_) => DsBotRoomWorkSheet(
        colors: colors,
        client: client,
        roomId: roomId,
        writable: writable,
        onChanged: onChanged,
      ),
    );

class DsBotRoomWorkSheet extends StatefulWidget {
  const DsBotRoomWorkSheet({
    super.key,
    required this.colors,
    required this.client,
    required this.roomId,
    required this.writable,
    required this.onChanged,
  });

  final DsColors colors;
  final DsBotClient client;
  final String roomId;
  final bool writable;
  final Future<void> Function() onChanged;

  @override
  State<DsBotRoomWorkSheet> createState() => _DsBotRoomWorkSheetState();
}

class _DsBotRoomWorkSheetState extends State<DsBotRoomWorkSheet> {
  DsBotGoal? _goal;
  List<DsBotTodo> _todos = const [];
  bool _loading = true;
  String? _error;
  final _draft = TextEditingController();

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final state = await widget.client.state();
      final snap = state.workSnapshot;
      if (!mounted) return;
      setState(() {
        // goal/todo 的 roomId 已在解析时写入；按本房间过滤。
        final roomGoals = snap.goals
            .where((g) => g.roomId.isEmpty || g.roomId == widget.roomId)
            .toList();
        _goal = roomGoals.isEmpty ? null : roomGoals.first;
        _todos = snap.todos
            .where((t) => t.roomId.isEmpty || t.roomId == widget.roomId)
            .toList(growable: false);
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _write(Future<void> Function() call) async {
    try {
      await call();
      await widget.onChanged();
      await _load();
    } on RequestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${L10n.tr('ds-bot.s23')}: ${e.message}')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.76,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      L10n.tr('ds-bot.s81'),
                      style: DsTypography.h4.copyWith(color: c.labelPrimary),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, size: 20, color: c.labelTertiary),
                    tooltip: L10n.tr('common.close'),
                  ),
                ],
              ),
            ),
            Expanded(child: _body(c)),
          ],
        ),
      ),
    );
  }

  Widget _body(DsColors c) {
    if (_loading) return DsBotSkeleton(colors: c);
    if (_error != null) {
      return DsBotEmptyView(
        colors: c,
        icon: Icons.error_outline,
        title: _error!,
        action: OutlinedButton(
          onPressed: _load,
          child: Text(L10n.tr('common.retry')),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _goalSection(c),
        const SizedBox(height: DsSpacing.settingsSectionGap),
        _todosSection(c),
      ],
    );
  }

  Widget _goalSection(DsColors c) {
    final goal = _goal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          L10n.tr('ds-bot.s85'),
          style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
        ),
        const SizedBox(height: DsSpacing.liGap),
        if (goal != null)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.dsBotCardPadH,
              vertical: DsSpacing.settingsCardPadV,
            ),
            decoration: BoxDecoration(
              color: c.bgLayer1,
              borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
              border: Border.all(color: c.borderL2),
            ),
            child: Row(
              children: [
                Icon(
                  goal.isActive ? Icons.flag : Icons.flag_outlined,
                  size: DsSpacing.chipIconSize,
                  color: goal.isActive ? c.brand : c.labelTertiary,
                ),
                const SizedBox(width: DsSpacing.chipIconGap),
                Expanded(
                  child: Text(
                    goal.title,
                    style: DsTypography.small.copyWith(color: c.labelPrimary),
                  ),
                ),
                Text(
                  goal.isActive
                      ? L10n.tr('ds-bot.s115')
                      : goal.status,
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                ),
              ],
            ),
          )
        else
          Text(
            L10n.tr('ds-bot.s75'),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
        if (widget.writable) ...[
          const SizedBox(height: DsSpacing.liGap),
          TextField(
            controller: _draft,
            style: DsTypography.small.copyWith(color: c.labelPrimary),
            decoration: InputDecoration(
              hintText: L10n.tr('ds-bot.s103'),
              isDense: true,
              filled: true,
              fillColor: c.bgLayer2,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
                borderSide: BorderSide(color: c.borderL2),
              ),
            ),
          ),
          const SizedBox(height: DsSpacing.liGap),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _draft.text.trim().isEmpty
                  ? null
                  : () => _write(
                      () => widget.client.goalDraft(
                        widget.roomId,
                        _draft.text.trim(),
                      ),
                    ),
              child: Text(L10n.tr('ds-bot.s81')),
            ),
          ),
        ],
      ],
    );
  }

  Widget _todosSection(DsColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          L10n.tr('ds-bot.s87'),
          style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
        ),
        const SizedBox(height: DsSpacing.liGap),
        if (_todos.isEmpty)
          Text(
            L10n.tr('ds-bot.s75'),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
        for (final todo in _todos)
          Container(
            padding: const EdgeInsets.symmetric(
              vertical: DsSpacing.settingsCardPadV,
            ),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.borderL1)),
            ),
            child: Row(
              children: [
                Checkbox(
                  value: todo.done,
                  onChanged: widget.writable && !todo.done && todo.id.isNotEmpty
                      ? (_) => _write(
                          () => widget.client.roomTodo(
                            widget.roomId,
                            id: todo.id,
                            done: true,
                          ),
                        )
                      : null,
                ),
                Expanded(
                  child: Text(
                    todo.text,
                    style: DsTypography.small.copyWith(
                      color: todo.done ? c.labelTertiary : c.labelPrimary,
                      decoration:
                          todo.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                if (widget.writable && todo.id.isNotEmpty)
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_horiz,
                        size: DsSpacing.chipIconSize, color: c.labelTertiary),
                    onSelected: (action) {
                      if (action == 'note') {
                        _showNoteDialog(c, todo);
                      } else if (action == 'cancel') {
                        _write(
                          () => widget.client.taskCancel(
                            widget.roomId,
                            todo.id,
                          ),
                        );
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem<String>(
                        value: 'note',
                        child: Text(L10n.tr('ds-bot.s105')),
                      ),
                      PopupMenuItem<String>(
                        value: 'cancel',
                        child: Text(L10n.tr('ds-bot.s27')),
                      ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _showNoteDialog(DsColors c, DsBotTodo todo) async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: c.settingsSurface,
        title: Text(L10n.tr('ds-bot.s105')),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          style: DsTypography.small.copyWith(color: c.labelPrimary),
          decoration: InputDecoration(
            hintText: L10n.tr('ds-bot.s106'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(L10n.tr('ds-bot.s17')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(L10n.tr('ds-bot.s107')),
          ),
        ],
      ),
    );
    if (ok == true && controller.text.trim().isNotEmpty) {
      await _write(
        () => widget.client.taskNote(
          widget.roomId,
          todo.id,
          controller.text.trim(),
        ),
      );
    }
    controller.dispose();
  }
}
