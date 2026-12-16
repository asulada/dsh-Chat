/// DS Bot / 群聊 单会话页：消息流、分页加载、文本发送与模式切换。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../bridge/gateway_events.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'ds_bot_bubble.dart';
import 'ds_bot_group_panel.dart';
import 'ds_bot_mention.dart';
import 'ds_bot_room_work.dart';
import 'window_class.dart';

enum DsBotChatKind { bot, room }

class DsBotChatPage extends StatefulWidget {
  const DsBotChatPage({
    super.key,
    required this.colors,
    required this.client,
    required this.kind,
    required this.id,
    required this.title,
    required this.sessionId,
    required this.readOnly,
    this.members = const <String>[],
    this.bots = const <DsBotInfo>[],
  });

  final DsColors colors;
  final DsBotClient client;
  final DsBotChatKind kind;
  final String id;
  final String title;
  final String? sessionId;
  final bool readOnly;
  /// 群聊成员 bot id（仅 room 分支使用，供「停止成员工作」菜单）。
  final List<String> members;
  /// 团队全部 bot（供 `@` 提及候选；私聊列其他 bot、群聊列成员）。
  final List<DsBotInfo> bots;

  @override
  State<DsBotChatPage> createState() => _DsBotChatPageState();
}

class _DsBotChatPageState extends State<DsBotChatPage> {
  final _scroll = ScrollController();
  final _input = TextEditingController();
  final _items = <DsBotChatItem>[];
  Map<String, dynamic>? _cursor;
  String? _sessionId;
  String? _error;
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  String _mode = 'queue';
  /// 当前 `@` 提及查询（null=不在提及态）。
  DsMentionQuery? _mention;
  Timer? _debounce;
  StreamSubscription<Map<String, dynamic>>? _feedSub;

  @override
  void initState() {
    super.initState();
    _sessionId = widget.sessionId;
    _feedSub = widget.client.gateway.dsBotFrames.listen(_onFeed);
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _feedSub?.cancel();
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  void _onFeed(Map<String, dynamic> frame) {
    final feed = DsBotFeedFrame.fromData(frame);
    if (!feed.shouldRefreshChat(
      sessionId: _sessionId ?? '',
      roomId: widget.kind == DsBotChatKind.room ? widget.id : null,
    )) {
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) _load(silent: true);
    });
  }

  Future<DsBotChatSlice> _fetch({Map<String, dynamic>? cursor}) {
    return widget.kind == DsBotChatKind.bot
        ? widget.client.chat(widget.id, cursor: cursor)
        : widget.client.roomChat(widget.id, cursor: cursor);
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final page = await _fetch();
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _cursor = page.cursor;
        if (page.sessionId.isNotEmpty) _sessionId = page.sessionId;
        _loading = false;
        _error = null;
      });
      _scrollToBottom();
    } on RequestException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _cursor;
    if (cursor == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _fetch(cursor: cursor);
      if (!mounted) return;
      setState(() {
        _items.insertAll(0, page.items);
        _cursor = page.cursor;
        _loadingMore = false;
      });
    } on RequestException catch (error) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      _toast('${L10n.tr('ds-bot.s21')}: ${error.message}');
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _stopMember(String botId) async {
    try {
      await widget.client.stopMemberWork(widget.id, botId);
      if (mounted) _toast(L10n.tr('ds-bot.s68'));
    } on RequestException catch (error) {
      if (mounted) _toast('${L10n.tr('ds-bot.s23')}: ${error.message}');
    }
  }

  /// 输入框变化：只在光标位于 `@query` 尾部时打开提及菜单。
  void _onInputChanged() {
    final query = detectMentionQuery(_input.text, _input.selection.baseOffset);
    if (mounted && query != _mention) setState(() => _mention = query);
  }

  /// 当前提及候选（私聊列其他 bot、群聊列成员 + 所有人，按 `@query` 过滤）。
  List<DsMentionCandidate> get _mentionCandidates => dsMentionCandidates(
        bots: widget.bots,
        isRoom: widget.kind == DsBotChatKind.room,
        members: widget.members,
        query: _mention?.query ?? '',
        everyoneLabel: L10n.tr('ds-bot.s123'),
        selfId: widget.kind == DsBotChatKind.bot ? widget.id : null,
      );

  /// 选中候选：把 `@query` 替换为 `@Name ` 并把光标放到插入串末尾。
  void _pickMention(DsMentionCandidate item) {
    final mention = _mention;
    if (mention == null) return;
    final next = applyMention(_input.text, mention, item.insert);
    final cursor = (mention.start + item.insert.length).clamp(0, next.length);
    _input.value = _input.value.copyWith(
      text: next,
      selection: TextSelection.collapsed(offset: cursor),
    );
    setState(() => _mention = null);
  }

  Future<void> _send() async {
    if (_sending) return;
    final text = _input.text.trim();
    // DS Bot 的 send 目标是 bot.id / room.id（即 widget.id），不是 chat 响应里的
    // 会话 id（_sessionId）。传后者会被桥的 ds-bot-write 归属校验判为 not-found。
    final targetId = widget.id;
    if (text.isEmpty || targetId.isEmpty) return;
    setState(() => _sending = true);
    try {
      await widget.client.send(
        targetId,
        text,
        mode: widget.kind == DsBotChatKind.bot ? _mode : 'queue',
      );
      _input.clear();
      if (!mounted) return;
      setState(() => _sending = false);
      await _load(silent: true);
    } on RequestException catch (error) {
      if (!mounted) return;
      setState(() => _sending = false);
      _toast('${L10n.tr('ds-bot.s22')}: ${error.message}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgLayer1,
        foregroundColor: c.labelPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          widget.title,
          overflow: TextOverflow.ellipsis,
          style: DsTypography.h4.copyWith(color: c.labelPrimary),
        ),
        actions: <Widget>[
          if (widget.kind == DsBotChatKind.bot && !widget.readOnly)
            TextButton(
              onPressed: () => setState(() {
                _mode = _mode == 'queue' ? 'steer' : 'queue';
              }),
              child: Text(
                L10n.tr(
                  _mode == 'queue' ? 'ds-bot.s33' : 'ds-bot.s34',
                ),
                style: DsTypography.small.copyWith(color: c.brand),
              ),
            ),
          if (widget.kind == DsBotChatKind.room &&
              !widget.readOnly &&
              widget.members.isNotEmpty)
            PopupMenuButton<String>(
              icon: Icon(Icons.group_off, color: c.labelSecondary),
              tooltip: L10n.tr('ds-bot.s66'),
              onSelected: (botId) => _stopMember(botId),
              itemBuilder: (_) => <PopupMenuEntry<String>>[
                for (final botId in widget.members)
                  PopupMenuItem<String>(
                    value: botId,
                    child: Text('${L10n.tr('ds-bot.s67')} $botId'),
                  ),
              ],
            ),
          if (widget.kind == DsBotChatKind.room)
            IconButton(
              icon: Icon(Icons.flag_outlined, color: c.labelSecondary),
              tooltip: L10n.tr('ds-bot.s81'),
              onPressed: () => showDsBotRoomWork(
                context,
                colors: c,
                client: widget.client,
                roomId: widget.id,
                writable: !widget.readOnly,
                onChanged: () => _load(silent: true),
              ),
            ),
          if (widget.kind == DsBotChatKind.room && !widget.readOnly)
            IconButton(
              icon: Icon(Icons.dashboard, color: c.labelSecondary),
              tooltip: L10n.tr('ds-bot.s73'),
              onPressed: () => showDsBotGroupPanel(
                context,
                colors: c,
                client: widget.client,
                roomId: widget.id,
                sessionId: _sessionId,
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
            ),
            child: Column(
              children: <Widget>[
                if (widget.readOnly)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    color: c.bgOverlay,
                    child: Text(
                      L10n.tr('ds-bot.s40'),
                      style: DsTypography.small
                          .copyWith(color: c.labelSecondary),
                    ),
                  ),
                Expanded(child: _messageList(c)),
                if (!widget.readOnly) _composer(c),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _messageList(DsColors c) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: c.brand));
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(_error!, style: DsTypography.small.copyWith(color: c.danger)),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => _load(),
              child: Text(L10n.tr('ds-bot.s9')),
            ),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Text(
          L10n.tr('ds-bot.s49'),
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
      );
    }
    final extra = _cursor != null ? 1 : 0;
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        itemCount: _items.length + extra,
        itemBuilder: (context, index) {
          if (extra == 1 && index == 0) {
            return Center(
              child: TextButton(
                onPressed: _loadingMore ? null : _loadMore,
                child: Text(
                  _loadingMore
                      ? L10n.tr('ds-bot.s8')
                      : L10n.tr('ds-bot.s39'),
                ),
              ),
            );
          }
          return dsBotBubble(
            context,
            c,
            _items[index - extra],
            title: widget.title,
            client: widget.client,
          );
        },
      ),
    );
  }

  Widget _composer(DsColors c) {
    final enabled =
        _sessionId != null && _sessionId!.isNotEmpty && !_sending;
    final mentioning = _mention != null;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: c.bgLayer1,
        border: Border(top: BorderSide(color: c.borderL1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (mentioning)
            DsMentionMenu(
              colors: c,
              client: widget.client,
              candidates: _mentionCandidates,
              onPick: _pickMention,
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _input,
                  onChanged: (_) => _onInputChanged(),
                  minLines: 1,
                  maxLines: 5,
                  style: DsTypography.base.copyWith(color: c.labelPrimary),
                  decoration: InputDecoration(
                    hintText: L10n.tr('ds-bot.s20'),
                    hintStyle:
                        DsTypography.base.copyWith(color: c.inputHintText),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: c.inputBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: c.inputBorder),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: L10n.tr('ds-bot.s19'),
                onPressed: enabled ? _send : null,
                icon: _sending
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.brand,
                        ),
                      )
                    : Icon(Icons.send, color: c.brand),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
