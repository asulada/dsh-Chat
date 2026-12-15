/// DS Bot 工作 / 目标 / 待办面板（A9/A10）：暂停工作恢复/取消、目标暂停/继续、待办完成。
///
/// 写端点 resume-work / abandon-work / cancel-work / goal-control / task-note /
/// task-cancel / room-todo 的契约见 bridge `ds-bot-write.ts:245-324`。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'window_class.dart';

/// 打开工作面面板（团队页入口）。
Future<void> showDsBotWorkPanel(
  BuildContext context, {
  required DsColors colors,
  required DsBotState state,
  required DsBotClient client,
  required void Function(String endpoint, Map<String, dynamic> payload) onWrite,
  required Future<void> Function() onRefresh,
}) {
  final c = colors;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: c.bgLayer1,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
    ),
    builder: (_) => DsBotWorkPanelBody(
      colors: c,
      state: state,
      onWrite: onWrite,
      onRefresh: onRefresh,
    ),
  );
}

class DsBotWorkPanelBody extends StatelessWidget {
  const DsBotWorkPanelBody({
    super.key,
    required this.colors,
    required this.state,
    required this.onWrite,
    required this.onRefresh,
  });

  final DsColors colors;
  final DsBotState state;
  final void Function(String endpoint, Map<String, dynamic> payload) onWrite;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final snap = state.workSnapshot;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  L10n.tr('ds-bot.s81'),
                  style: DsTypography.h4.copyWith(color: c.labelPrimary),
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(Icons.refresh, color: c.labelSecondary),
                  onPressed: onRefresh,
                ),
              ],
            ),
            if (snap.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: Text(
                    L10n.tr('ds-bot.s75'),
                    style: DsTypography.small.copyWith(color: c.labelSecondary),
                  ),
                ),
              ),
            if (snap.paused.isNotEmpty) ...<Widget>[
              _sectionTitle(c, 'ds-bot.s82', snap.paused.length),
              for (final work in snap.paused)
                Card(
                  color: c.bgLayer2,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          work.summary.isEmpty
                              ? '${L10n.tr('ds-bot.s82')} ${work.id}'
                              : work.summary,
                          style: DsTypography.base.copyWith(color: c.labelPrimary),
                        ),
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, children: <Widget>[
                          OutlinedButton(
                            onPressed: () => onWrite('cancel-work', <String, dynamic>{
                              'id': work.id,
                            }),
                            child: Text(L10n.tr('ds-bot.s83')),
                          ),
                          FilledButton(
                            onPressed: () => onWrite('resume-work', <String, dynamic>{
                              'id': work.id,
                            }),
                            child: Text(L10n.tr('ds-bot.s84')),
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
            ],
            if (snap.goals.isNotEmpty) ...<Widget>[
              _sectionTitle(c, 'ds-bot.s85', snap.goals.length),
              for (final goal in snap.goals)
                ListTile(
                  dense: true,
                  title: Text(
                    goal.title.isEmpty ? goal.id : goal.title,
                    style: DsTypography.base.copyWith(color: c.labelPrimary),
                  ),
                  subtitle: Text(
                    goal.status,
                    style: DsTypography.small.copyWith(color: c.labelSecondary),
                  ),
                  trailing: goal.isActive
                      ? TextButton(
                          onPressed: () => onWrite('goal-control', <String, dynamic>{
                            'roomId': goal.roomId,
                            'goalId': goal.id,
                            'action': 'pause',
                          }),
                          child: Text(L10n.tr('ds-bot.s86')),
                        )
                      : TextButton(
                          onPressed: () => onWrite('goal-control', <String, dynamic>{
                            'roomId': goal.roomId,
                            'goalId': goal.id,
                            'action': 'resume',
                          }),
                          child: Text(L10n.tr('ds-bot.s84')),
                        ),
                ),
            ],
            if (snap.todos.isNotEmpty) ...<Widget>[
              _sectionTitle(c, 'ds-bot.s87', snap.todos.length),
              for (final todo in snap.todos)
                CheckboxListTile(
                  dense: true,
                  value: todo.done,
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    todo.text.isEmpty ? todo.id : todo.text,
                    style: DsTypography.small.copyWith(color: c.labelPrimary),
                  ),
                  onChanged: todo.done
                      ? null
                      : (_) => onWrite('room-todo', <String, dynamic>{
                            'roomId': todo.roomId,
                            'action': 'done',
                            'id': todo.id,
                            'done': true,
                          }),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(DsColors c, String key, int count) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 16, 0, 4),
        child: Text(
          '${L10n.tr(key)} ($count)',
          style: DsTypography.smallStrong.copyWith(color: c.labelSecondary),
        ),
      );
}
