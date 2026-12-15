/// DS Bot 群聊行的「更多」菜单：停止/恢复/编辑/加人/删除（A6/A7）。
///
/// 所有写操作都经 [onWrite] 回调落到 DsBotClient.write（幂等 callId）。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'ds_bot_dialogs.dart';

class DsBotRoomMenu extends StatelessWidget {
  const DsBotRoomMenu({
    super.key,
    required this.colors,
    required this.client,
    required this.room,
    required this.bots,
    required this.writable,
    required this.onWrite,
    required this.onRefresh,
    required this.confirm,
  });

  final DsColors colors;
  final DsBotClient client;
  final DsBotRoomInfo room;
  final List<DsBotInfo> bots;
  final bool writable;
  final void Function(String endpoint, Map<String, dynamic> payload) onWrite;
  final Future<void> Function() onRefresh;
  final Future<bool> Function(String message) confirm;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_horiz, color: c.labelSecondary),
      onSelected: (value) => _onSelected(context, value),
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        if (room.paused)
          PopupMenuItem<String>(
            value: 'resume',
            child: Text(L10n.tr('ds-bot.s58')),
          ),
        PopupMenuItem<String>(
          value: 'edit',
          child: Text(L10n.tr('ds-bot.s78')),
        ),
        PopupMenuItem<String>(
          value: 'add-members',
          child: Text(L10n.tr('ds-bot.s77')),
        ),
        PopupMenuItem<String>(
          value: 'stop',
          child: Text(L10n.tr('ds-bot.s27')),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          child: Text(L10n.tr('ds-bot.s26')),
        ),
      ],
    );
  }

  Future<void> _onSelected(BuildContext context, String value) async {
    if (value == 'stop') {
      onWrite('stop-room-work', <String, dynamic>{'roomId': room.id});
    } else if (value == 'resume') {
      onWrite('resume-room-pause', <String, dynamic>{'roomId': room.id});
    } else if (value == 'edit') {
      final payload = await showUpdateRoomDialog(context, colors, room, bots);
      if (payload != null) onWrite('update-room', payload);
    } else if (value == 'add-members') {
      final inRoom = room.members.toSet();
      final candidates =
          bots.where((bot) => !inRoom.contains(bot.id)).toList();
      if (candidates.isEmpty) return;
      final ids = await showAddMembersDialog(context, colors, candidates);
      if (ids != null && ids.isNotEmpty) {
        // A6 加成员必须走 update-room 的 add 字段：内核 group-new-part 是
        // 「手动换发言段」（/new-part），不是加人，对非成员调用会被 bot/invalid
        // 拒绝（桥映射成 ds-bot/refused）。真机 2026-12-15 实测确认。
        onWrite('update-room', <String, dynamic>{
          'id': room.id,
          'add': ids,
        });
      }
    } else if (value == 'delete') {
      final ok = await confirm(L10n.tr('ds-bot.s38'));
      if (ok) onWrite('delete-room', <String, dynamic>{'id': room.id});
    }
  }
}
