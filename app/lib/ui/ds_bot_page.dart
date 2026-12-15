/// DS Bot 团队页：Bot 列表 / 群聊列表 / 待处理卡片。
///
/// 能力位 `ds-bot-v1`；写操作另需 `ds-bot-write-v1`。数据来自桥的
/// `ds-bot-call`（已按设备授权过滤）与 `ds-bot-feed` 推送。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/ds_bot.dart';
import '../bridge/gateway_events.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'chat_state.dart';
import 'ds_bot_chat_page.dart';
import 'ds_bot_dialogs.dart';
import 'ds_bot_pending.dart';
import 'ds_bot_avatar.dart';
import 'ds_bot_room_menu.dart';
import 'ds_bot_work_panel.dart';
import 'window_class.dart';

Future<void> showDsBotPage(
  BuildContext context, {
  required DsColors colors,
  required ChatState state,
}) {
  final client = DsBotClient(state.gateway);
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DsBotPage(colors: colors, client: client),
    ),
  );
}

class DsBotPage extends StatefulWidget {
  const DsBotPage({super.key, required this.colors, required this.client});
  final DsColors colors;
  final DsBotClient client;

  @override
  State<DsBotPage> createState() => _DsBotPageState();
}

class _DsBotPageState extends State<DsBotPage> {
  DsBotState? _state;
  String? _error;
  bool _loading = true;
  Timer? _debounce;
  StreamSubscription<Map<String, dynamic>>? _feedSub;

  bool get _writable => CapabilityGate.enabled(
        widget.client.gateway,
        DsCapabilities.dsBotWrite,
      ) &&
      _state?.readOnly != true;

  @override
  void initState() {
    super.initState();
    _feedSub = widget.client.gateway.dsBotFrames.listen(_onFeed);
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _feedSub?.cancel();
    super.dispose();
  }

  void _onFeed(Map<String, dynamic> frame) {
    final feed = DsBotFeedFrame.fromData(frame);
    // 只有会改变团队列表的事件才触发 state() 重拉；聊天级事件交给聊天页自己处理。
    if (!feed.shouldRefreshTeam()) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final next = await widget.client.state();
      if (!mounted) return;
      setState(() {
        _state = next;
        _loading = false;
        _error = null;
      });
    } on RequestException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _write(String endpoint, Map<String, dynamic> payload) async {
    try {
      await widget.client.write(endpoint, payload);
      await _load(silent: true);
    } on RequestException catch (error) {
      _toast('${L10n.tr('ds-bot.s23')}: ${error.message}');
    }
  }

  Future<void> _createBot() async {
    final payload = await showCreateBotDialog(context, widget.colors);
    if (payload == null) return;
    await _write('create-bot', payload);
  }

  Future<void> _createRoom() async {
    final bots = _state?.bots ?? const <DsBotInfo>[];
    if (bots.length < 2) return;
    final payload = await showCreateRoomDialog(context, widget.colors, bots);
    if (payload == null) return;
    await _write('create-room', payload);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final state = _state;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: c.bgBase,
        appBar: AppBar(
          backgroundColor: c.bgLayer1,
          foregroundColor: c.labelPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            L10n.tr('ds-bot.s1'),
            style: DsTypography.pageTitle.copyWith(color: c.labelPrimary),
          ),
          actions: <Widget>[
            IconButton(
              tooltip: L10n.tr('ds-bot.s5'),
              onPressed: () => _load(),
              icon: Icon(Icons.refresh, color: c.labelSecondary),
            ),
            if (state != null && _writable)
              PopupMenuButton<String>(
                icon: Icon(Icons.add, color: c.labelSecondary),
                onSelected: (value) {
                  if (value == 'bot') _createBot();
                  if (value == 'room') _createRoom();
                  if (value == 'work') {
                    showDsBotWorkPanel(
                      context,
                      colors: c,
                      state: state,
                      client: widget.client,
                      onWrite: _write,
                      onRefresh: () => _load(silent: true),
                    );
                  }
                },
                itemBuilder: (_) => <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'work',
                    child: Text(L10n.tr('ds-bot.s81')),
                  ),
                  PopupMenuItem<String>(
                    value: 'bot',
                    child: Text(L10n.tr('ds-bot.s6')),
                  ),
                  if (state.bots.length >= 2)
                    PopupMenuItem<String>(
                      value: 'room',
                      child: Text(L10n.tr('ds-bot.s7')),
                    ),
                ],
              ),
          ],
          bottom: TabBar(
            labelColor: c.labelPrimary,
            unselectedLabelColor: c.labelSecondary,
            indicatorColor: c.brand,
            tabs: <Widget>[
              Tab(text: L10n.tr('ds-bot.s2')),
              Tab(text: L10n.tr('ds-bot.s3')),
              Tab(
                text: state == null || state.pending.isEmpty
                    ? L10n.tr('ds-bot.s4')
                    : '${L10n.tr('ds-bot.s4')} (${state.pending.length})',
              ),
            ],
          ),
        ),
        body: _loading && state == null
            ? Center(child: CircularProgressIndicator(color: c.brand))
            : _error != null && state == null
                ? _errorView(c)
                : _content(c, state!),
      ),
    );
  }

  Widget _errorView(DsColors c) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(_error ?? '',
              style: DsTypography.small.copyWith(color: c.danger)),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => _load(),
            child: Text(L10n.tr('ds-bot.s9')),
          ),
        ],
      ),
    );
  }

  Widget _content(DsColors c, DsBotState state) {
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
          ),
          child: TabBarView(
            children: <Widget>[
              _botList(c, state),
              _roomList(c, state),
              DsBotPendingList(
                colors: c,
                state: state,
                writable: _writable,
                onWrite: _write,
                onRefresh: () => _load(silent: true),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _botList(DsColors c, DsBotState state) {
    if (state.bots.isEmpty) {
      return Center(
        child: Text(L10n.tr('ds-bot.s10'),
            style: DsTypography.small.copyWith(color: c.labelSecondary)),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: state.bots.length,
        separatorBuilder: (_, _) =>
            Divider(height: 1, color: c.borderL1, indent: 16, endIndent: 16),
        itemBuilder: (_, index) {
          final bot = state.bots[index];
          return ListTile(
            leading: DsBotAvatar(
              colors: c,
              name: bot.name,
              avatar: bot.raw['avatar'],
              client: widget.client,
              botId: bot.id,
              main: bot.id == state.mainBotId,
            ),
            title: Row(
              children: <Widget>[
                Flexible(
                  child: Text(
                    bot.name,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.baseStrong
                        .copyWith(color: c.labelPrimary),
                  ),
                ),
                if (bot.id == state.mainBotId) ...<Widget>[
                  const SizedBox(width: 6),
                  Icon(Icons.star, size: 15, color: c.brand),
                ],
              ],
            ),
            subtitle: Text(
              <String>[
                if (bot.role.isNotEmpty) bot.role,
                if (bot.model.isNotEmpty) bot.model,
                if (bot.waiting.isNotEmpty) bot.waiting,
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
            trailing: _writable ? _botMenu(c, state, bot) : null,
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DsBotChatPage(
                    colors: c,
                    client: widget.client,
                    kind: DsBotChatKind.bot,
                    id: bot.id,
                    title: bot.name,
                    sessionId: bot.sessionId,
                    readOnly: !_writable,
                  ),
                ),
              );
              if (mounted) _load(silent: true);
            },
          );
        },
      ),
    );
  }

  Widget _botMenu(DsColors c, DsBotState state, DsBotInfo bot) {
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_horiz, color: c.labelSecondary),
      onSelected: (value) async {
        if (value == 'stop') {
          await _write('stop-chat', <String, dynamic>{'botId': bot.id});
          _toast(L10n.tr('ds-bot.s24'));
        } else if (value == 'set-main') {
          await widget.client.setMain(bot.id, main: true);
          await _load(silent: true);
          _toast(L10n.tr('ds-bot.s64'));
        } else if (value == 'duplicate') {
          await widget.client.duplicateBot(bot.id);
          await _load(silent: true);
          _toast(L10n.tr('ds-bot.s65'));
        } else if (value == 'pin') {
          final pinned = bot.raw['pinned'] == true;
          await widget.client.setFlags(bot.id, pinned: !pinned);
          await _load(silent: true);
          _toast(L10n.tr(pinned ? 'ds-bot.s63' : 'ds-bot.s62'));
        } else if (value == 'delete') {
          final ok = await _confirm(
            L10n.tr('ds-bot.s37'),
          );
          if (ok) {
            await _write('delete-bot', <String, dynamic>{'id': bot.id});
            _toast(L10n.tr('ds-bot.s25'));
          }
        }
      },
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        if (bot.id != state.mainBotId)
          PopupMenuItem<String>(
            value: 'set-main',
            child: Text(L10n.tr('ds-bot.s60')),
          ),
        PopupMenuItem<String>(
          value: 'duplicate',
          child: Text(L10n.tr('ds-bot.s61')),
        ),
        PopupMenuItem<String>(
          value: 'pin',
          child: Text(L10n.tr(
            bot.raw['pinned'] == true ? 'ds-bot.s63' : 'ds-bot.s62',
          )),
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

  Widget _roomList(DsColors c, DsBotState state) {
    if (state.rooms.isEmpty) {
      return Center(
        child: Text(L10n.tr('ds-bot.s11'),
            style: DsTypography.small.copyWith(color: c.labelSecondary)),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: state.rooms.length,
        separatorBuilder: (_, _) =>
            Divider(height: 1, color: c.borderL1, indent: 16, endIndent: 16),
        itemBuilder: (_, index) {
          final room = state.rooms[index];
          final memberNames = <String>[
            for (final id in room.members)
              if (state.botById(id) != null) state.botById(id)!.name else id,
          ];
          return ListTile(
            leading: DsBotAvatar(
              colors: c,
              name: room.name,
              avatar: room.raw['avatar'],
              client: widget.client,
              roomId: room.id,
            ),
            title: Text(
              room.name,
              overflow: TextOverflow.ellipsis,
              style: DsTypography.baseStrong.copyWith(color: c.labelPrimary),
            ),
            subtitle: Text(
              <String>[
                memberNames.join('、'),
                if (room.mode.isNotEmpty) room.mode,
                if (room.paused) '⏸',
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
            trailing: _writable
                ? DsBotRoomMenu(
                    colors: c,
                    client: widget.client,
                    room: room,
                    bots: state.bots,
                    writable: true,
                    onWrite: _write,
                    onRefresh: () => _load(silent: true),
                    confirm: _confirm,
                  )
                : null,
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DsBotChatPage(
                    colors: c,
                    client: widget.client,
                    kind: DsBotChatKind.room,
                    id: room.id,
                    title: room.name,
                    sessionId: room.sessionId,
                    readOnly: !_writable,
                    members: room.members,
                  ),
                ),
              );
              if (mounted) _load(silent: true);
            },
          );
        },
      ),
    );
  }

  Future<bool> _confirm(String message) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: widget.colors.settingsSurface,
        content: Text(message),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(L10n.tr('ds-bot.s17')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(L10n.tr('ds-bot.s26')),
          ),
        ],
      ),
    );
    return result == true;
  }

}
