/// DS Bot 团队页的 Bot / 群聊列表（2026-12-16 观感重做）。
/// 从 ds_bot_page.dart 拆出守 §7 单文件 ≤500 行：列表用卡片 + 徽章 +
/// 搜索/排序 + 骨架/空态，交互（菜单、进会话）通过回调交回页面。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'ds_bot_avatar.dart';
import 'ds_bot_widgets.dart';

/// Bot 列表：卡片化 + 徽章（主 Bot/置顶/等待）+ 搜索 + 排序 + 骨架/空态。
class DsBotList extends StatefulWidget {
  const DsBotList({
    super.key,
    required this.colors,
    required this.state,
    required this.client,
    required this.loading,
    required this.onRefresh,
    required this.onOpenBot,
    required this.botMenu,
  });

  final DsColors colors;
  final DsBotState state;
  final DsBotClient client;
  final bool loading;
  final Future<void> Function() onRefresh;
  final ValueChanged<DsBotInfo> onOpenBot;
  final Widget Function(DsBotInfo bot) botMenu;

  @override
  State<DsBotList> createState() => _DsBotListState();
}

class _DsBotListState extends State<DsBotList> {
  final _search = TextEditingController();
  DsBotSort _sort = DsBotSort.defaultOrder;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    if (widget.loading) return DsBotSkeleton(colors: c);
    final bots = widget.state.bots;
    if (bots.isEmpty) {
      return DsBotEmptyView(
        colors: c,
        icon: Icons.smart_toy_outlined,
        title: L10n.tr('ds-bot.s10'),
        hint: L10n.tr('ds-bot.s100'),
      );
    }
    final filtered = sortBots(
      filterBots(bots, _search.text),
      _sort,
      mainBotId: widget.state.mainBotId,
    );
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: DsSpacing.screenPad),
        itemCount: filtered.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              children: [
                DsBotSearchBar(
                  colors: c,
                  controller: _search,
                  hint: L10n.tr('ds-bot.s93'),
                  onChanged: (_) => setState(() {}),
                ),
                _SortBar(
                  colors: c,
                  sort: _sort,
                  onChanged: (value) => setState(() => _sort = value),
                ),
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: DsSpacing.blockGap * 2),
                    child: DsBotEmptyView(
                      colors: c,
                      icon: Icons.search_off,
                      title: L10n.tr('ds-bot.s98'),
                      hint: L10n.tr('ds-bot.s100'),
                    ),
                  ),
              ],
            );
          }
          final bot = filtered[index - 1];
          final badges = <DsBotBadgeKind>[
            if (bot.id == widget.state.mainBotId) DsBotBadgeKind.main,
            if (bot.raw['pinned'] == true) DsBotBadgeKind.pinned,
            if (bot.waiting.isNotEmpty) DsBotBadgeKind.waiting,
          ];
          return Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.screenPad,
              vertical: DsSpacing.dsBotCardGap / 2,
            ),
            child: DsBotListCard(
              colors: c,
              avatar: DsBotAvatar(
                colors: c,
                name: bot.name,
                avatar: bot.raw['avatar'],
                client: widget.client,
                botId: bot.id,
                main: bot.id == widget.state.mainBotId,
              ),
              title: bot.name,
              badges: badges,
              subtitle: <String>[
                if (bot.role.isNotEmpty) bot.role,
                if (bot.model.isNotEmpty) bot.model,
              ].join(' · '),
              trailing: widget.botMenu(bot),
              onTap: () => widget.onOpenBot(bot),
            ),
          );
        },
      ),
    );
  }
}

/// 群聊列表：卡片化 + 徽章（暂停/只读）+ 搜索 + 骨架/空态。
class DsBotRoomList extends StatefulWidget {
  const DsBotRoomList({
    super.key,
    required this.colors,
    required this.state,
    required this.client,
    required this.loading,
    required this.onRefresh,
    required this.onOpenRoom,
    required this.roomMenu,
  });

  final DsColors colors;
  final DsBotState state;
  final DsBotClient client;
  final bool loading;
  final Future<void> Function() onRefresh;
  final ValueChanged<DsBotRoomInfo> onOpenRoom;
  final Widget Function(DsBotRoomInfo room) roomMenu;

  @override
  State<DsBotRoomList> createState() => _DsBotRoomListState();
}

class _DsBotRoomListState extends State<DsBotRoomList> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    if (widget.loading) return DsBotSkeleton(colors: c);
    final rooms = widget.state.rooms;
    if (rooms.isEmpty) {
      return DsBotEmptyView(
        colors: c,
        icon: Icons.forum_outlined,
        title: L10n.tr('ds-bot.s11'),
        hint: L10n.tr('ds-bot.s100'),
      );
    }
    final botNames = <String, String>{
      for (final bot in widget.state.bots) bot.id: bot.name,
    };
    final filtered = filterRooms(rooms, _search.text, botNames: botNames);
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: DsSpacing.screenPad),
        itemCount: filtered.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              children: [
                DsBotSearchBar(
                  colors: c,
                  controller: _search,
                  hint: L10n.tr('ds-bot.s93'),
                  onChanged: (_) => setState(() {}),
                ),
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: DsSpacing.blockGap * 2),
                    child: DsBotEmptyView(
                      colors: c,
                      icon: Icons.search_off,
                      title: L10n.tr('ds-bot.s99'),
                      hint: L10n.tr('ds-bot.s100'),
                    ),
                  ),
              ],
            );
          }
          final room = filtered[index - 1];
          final memberNames = <String>[
            for (final id in room.members) botNames[id] ?? id,
          ];
          final badges = <DsBotBadgeKind>[
            if (room.paused) DsBotBadgeKind.paused,
            if (widget.state.readOnly) DsBotBadgeKind.readOnly,
          ];
          return Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.screenPad,
              vertical: DsSpacing.dsBotCardGap / 2,
            ),
            child: DsBotListCard(
              colors: c,
              avatar: DsBotAvatar(
                colors: c,
                name: room.name,
                avatar: room.raw['avatar'],
                client: widget.client,
                roomId: room.id,
              ),
              title: room.name,
              badges: badges,
              subtitle: <String>[
                memberNames.join('、'),
                if (room.mode.isNotEmpty) room.mode,
              ].join(' · '),
              trailing: widget.roomMenu(room),
              onTap: () => widget.onOpenRoom(room),
            ),
          );
        },
      ),
    );
  }
}

/// 排序方式选择条：默认 / 名称 / 最近。
class _SortBar extends StatelessWidget {
  const _SortBar({
    required this.colors,
    required this.sort,
    required this.onChanged,
  });

  final DsColors colors;
  final DsBotSort sort;
  final ValueChanged<DsBotSort> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final options = <(DsBotSort, String)>[
      (DsBotSort.defaultOrder, L10n.tr('ds-bot.s95')),
      (DsBotSort.name, L10n.tr('ds-bot.s96')),
      (DsBotSort.recent, L10n.tr('ds-bot.s97')),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.screenPad,
        vertical: DsSpacing.liGap,
      ),
      child: Row(
        children: [
          Icon(Icons.sort, size: DsSpacing.menuIconSize, color: c.labelTertiary),
          const SizedBox(width: DsSpacing.chipIconGap),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (value, label) in options) ...[
                    ChoiceChip(
                      label: Text(
                        label,
                        style: DsTypography.caption.copyWith(
                          color: sort == value
                              ? c.chipSelectedFg
                              : c.labelSecondary,
                        ),
                      ),
                      selected: sort == value,
                      selectedColor: c.chipSelectedBg,
                      backgroundColor: c.bgLayer1,
                      side: BorderSide(color: c.borderL2),
                      onSelected: (_) => onChanged(value),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: DsSpacing.chipGap / 2),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
