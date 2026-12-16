/// DS Bot 新建 Bot / 新建群聊对话框。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';

Future<Map<String, dynamic>?> showCreateBotDialog(
  BuildContext context,
  DsColors colors,
) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _CreateBotDialog(colors: colors),
  );
}

Future<Map<String, dynamic>?> showCreateRoomDialog(
  BuildContext context,
  DsColors colors,
  List<DsBotInfo> bots,
) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _CreateRoomDialog(colors: colors, bots: bots),
  );
}

/// 编辑群聊（A7）：名称 / 公告 / 模式 / 成员。回 update-room 的 payload 字段。
Future<Map<String, dynamic>?> showUpdateRoomDialog(
  BuildContext context,
  DsColors colors,
  DsBotRoomInfo room,
  List<DsBotInfo> bots,
) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _UpdateRoomDialog(colors: colors, room: room, bots: bots),
  );
}

/// 群聊新增成员（A6）：勾选要加入的 Bot。返回待加入的 Bot id 列表，
/// 由调用方走 update-room 的 add 字段提交（不是 group-new-part）。
Future<List<String>?> showAddMembersDialog(
  BuildContext context,
  DsColors colors,
  List<DsBotInfo> candidates,
) async {
  final result = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _CreateRoomDialog(
      colors: colors,
      bots: candidates,
      titleKey: 'ds-bot.s77',
      minSelected: 1,
      showName: false,
    ),
  );
  if (result == null) return null;
  final ids = result['members'];
  return ids is List ? ids.whereType<String>().toList() : null;
}

class _CreateBotDialog extends StatefulWidget {
  const _CreateBotDialog({required this.colors});
  final DsColors colors;

  @override
  State<_CreateBotDialog> createState() => _CreateBotDialogState();
}

class _CreateBotDialogState extends State<_CreateBotDialog> {
  final _name = TextEditingController();
  final _role = TextEditingController();
  final _instructions = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _role.dispose();
    _instructions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AlertDialog(
      backgroundColor: c.settingsSurface,
      title: Text(L10n.tr('ds-bot.s6'),
          style: DsTypography.h4.copyWith(color: c.labelPrimary)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _field(_name, L10n.tr('ds-bot.s13'), c),
            const SizedBox(height: 10),
            _field(_role, L10n.tr('ds-bot.s14'), c),
            const SizedBox(height: 10),
            _field(_instructions, L10n.tr('ds-bot.s15'), c, maxLines: 4),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(_error!, style: DsTypography.small.copyWith(color: c.danger)),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(L10n.tr('ds-bot.s17')),
        ),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) {
              setState(() => _error = L10n.tr('ds-bot.s52'));
              return;
            }
            Navigator.of(context).pop(<String, dynamic>{
              'name': name,
              if (_role.text.trim().isNotEmpty) 'role': _role.text.trim(),
              if (_instructions.text.trim().isNotEmpty)
                'instructions': _instructions.text.trim(),
            });
          },
          child: Text(L10n.tr('ds-bot.s16')),
        ),
      ],
    );
  }
}

class _CreateRoomDialog extends StatefulWidget {
  const _CreateRoomDialog({
    required this.colors,
    required this.bots,
    this.titleKey = 'ds-bot.s7',
    this.minSelected = 2,
    this.showName = true,
  });
  final DsColors colors;
  final List<DsBotInfo> bots;
  final String titleKey;
  final int minSelected;
  final bool showName;

  @override
  State<_CreateRoomDialog> createState() => _CreateRoomDialogState();
}

class _CreateRoomDialogState extends State<_CreateRoomDialog> {
  final _name = TextEditingController();
  final Set<String> _selected = <String>{};
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AlertDialog(
      backgroundColor: c.settingsSurface,
        title: Text(L10n.tr(widget.titleKey),
            style: DsTypography.h4.copyWith(color: c.labelPrimary)),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (widget.showName) ...<Widget>[
                _field(_name, L10n.tr('ds-bot.s50'), c),
                const SizedBox(height: 12),
              ],
              Text(L10n.tr('ds-bot.s18'),
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelSecondary,
                  )),
              for (final bot in widget.bots)
                CheckboxListTile(
                  dense: true,
                  value: _selected.contains(bot.id),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    bot.name,
                    style: DsTypography.small.copyWith(color: c.labelPrimary),
                  ),
                  subtitle: bot.role.isEmpty
                      ? null
                      : Text(
                          bot.role,
                          style: DsTypography.small
                              .copyWith(color: c.labelSecondary),
                        ),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _selected.add(bot.id);
                    } else {
                      _selected.remove(bot.id);
                    }
                  }),
                ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(_error!,
                    style: DsTypography.small.copyWith(color: c.danger)),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(L10n.tr('ds-bot.s17')),
        ),
        FilledButton(
          onPressed: _selected.length < widget.minSelected
              ? null
              : () {
                  final name = _name.text.trim();
                  Navigator.of(context).pop(<String, dynamic>{
                    'members': _selected.toList(),
                    if (name.isNotEmpty) 'name': name,
                    'greet': false,
                  });
                },
          child: Text(L10n.tr('ds-bot.s16')),
        ),
      ],
    );
  }
}

class _UpdateRoomDialog extends StatefulWidget {
  const _UpdateRoomDialog({
    required this.colors,
    required this.room,
    required this.bots,
  });
  final DsColors colors;
  final DsBotRoomInfo room;
  final List<DsBotInfo> bots;

  @override
  State<_UpdateRoomDialog> createState() => _UpdateRoomDialogState();
}

class _UpdateRoomDialogState extends State<_UpdateRoomDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.room.name);
  late final TextEditingController _notice =
      TextEditingController(text: widget.room.notice);
  late String _mode = widget.room.mode.isEmpty ? 'admin' : widget.room.mode;
  late final Set<String> _selected = widget.room.members.toSet();

  @override
  void dispose() {
    _name.dispose();
    _notice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AlertDialog(
      backgroundColor: c.settingsSurface,
      title: Text(L10n.tr('ds-bot.s78'),
          style: DsTypography.h4.copyWith(color: c.labelPrimary)),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _field(_name, L10n.tr('ds-bot.s50'), c),
              const SizedBox(height: 10),
              _field(_notice, L10n.tr('ds-bot.s79'), c, maxLines: 3),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _mode,
                decoration: InputDecoration(
                  labelText: L10n.tr('ds-bot.s80'),
                  isDense: true,
                ),
                items: <String>['admin', 'everyone'].map((mode) {
                  return DropdownMenuItem<String>(
                    value: mode,
                    child: Text(mode),
                  );
                }).toList(),
                onChanged: (value) => setState(() => _mode = value ?? 'admin'),
              ),
              const SizedBox(height: 12),
              Text(L10n.tr('ds-bot.s18'),
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelSecondary,
                  )),
              for (final bot in widget.bots)
                CheckboxListTile(
                  dense: true,
                  value: _selected.contains(bot.id),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  title: Text(bot.name,
                      style: DsTypography.small.copyWith(color: c.labelPrimary)),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _selected.add(bot.id);
                    } else {
                      _selected.remove(bot.id);
                    }
                  }),
                ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(L10n.tr('ds-bot.s17')),
        ),
        FilledButton(
          onPressed: _selected.length < 2
              ? null
              : () => Navigator.of(context).pop(<String, dynamic>{
                    'id': widget.room.id,
                    'name': _name.text.trim(),
                    'notice': _notice.text.trim(),
                    'mode': _mode,
                    'members': _selected.toList(),
                  }),
          child: Text(L10n.tr('ds-bot.s16')),
        ),
      ],
    );
  }
}

Widget _field(
  TextEditingController controller,
  String label,
  DsColors c, {
  int maxLines = 1,
}) {
  return TextField(
    controller: controller,
    maxLines: maxLines,
    style: DsTypography.small.copyWith(color: c.labelPrimary),
    decoration: InputDecoration(
      labelText: label,
      labelStyle: DsTypography.small.copyWith(color: c.labelSecondary),
      isDense: true,
    ),
  );
}
