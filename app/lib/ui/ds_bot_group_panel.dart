/// DS Bot 群聊协作面板：进度 / 行 / 搜索 / 旁聊回复（A4，桥 11 读端点之一）。
///
/// 数据来自 `ds-bot-call` 的 `room-progress` / `group-rows` / `group-search` /
/// `group-relay-replies`，全部已由桥按设备可见性过滤。这里只做只读展示，
/// 不解释模型返回的蓝图/HTML（安全，见报告表 B8）。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../bridge/gateway_events.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'window_class.dart';

/// 打开群聊协作面板（从群聊页 AppBar 入口调用）。
Future<void> showDsBotGroupPanel(
  BuildContext context, {
  required DsColors colors,
  required DsBotClient client,
  required String roomId,
  required String? sessionId,
}) {
  final c = colors;
  return showModalBottomSheet<void>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: c.bgLayer1,
    isScrollControlled: true,
    builder: (_) => DsBotGroupPanelBody(
      colors: c,
      client: client,
      roomId: roomId,
      sessionId: sessionId,
    ),
  );
}

class DsBotGroupPanelBody extends StatefulWidget {
  const DsBotGroupPanelBody({
    super.key,
    required this.colors,
    required this.client,
    required this.roomId,
    required this.sessionId,
  });

  final DsColors colors;
  final DsBotClient client;
  final String roomId;
  final String? sessionId;

  @override
  State<DsBotGroupPanelBody> createState() => _DsBotGroupPanelBodyState();
}

class _DsBotGroupPanelBodyState extends State<DsBotGroupPanelBody> {
  int _tab = 0;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const <Map<String, dynamic>>[];
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 把只读端点的返回归一成可渲染的行列表（shape 不冻结，宽容解析）。
  List<Map<String, dynamic>> _maps(Object? value) {
    if (value is List) {
      return value
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    }
    if (value is Map) {
      // group-rows 常回 {rows:[...]}；room-progress 常回 [ {replies:[...]} ]。
      final rows = value['rows'];
      if (rows is List) return _maps(rows);
      final replies = value['replies'];
      if (replies is List) return _maps(replies);
      return <Map<String, dynamic>>[Map<String, dynamic>.from(value)];
    }
    return const <Map<String, dynamic>>[];
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> value;
      if (_tab == 0) {
        value = await widget.client.roomProgress(widget.roomId);
      } else if (_tab == 1) {
        value = await widget.client.groupRows(widget.roomId);
      } else if (_tab == 2) {
        final q = _query.text.trim();
        value = await widget.client.groupSearch(widget.roomId, q);
      } else {
        final sid = widget.sessionId ?? '';
        if (sid.isEmpty) {
          setState(() {
            _loading = false;
            _rows = const <Map<String, dynamic>>[];
          });
          return;
        }
        value = await widget.client.groupRelayReplies(sid, preview: true);
      }
      if (!mounted) return;
      setState(() {
        _rows = _maps(value['value'] ?? value);
        // room-progress 的每层里 replies 是嵌套数组，摊平一层。
        if (_tab == 0) {
          _rows = _rows
              .expand((row) => _maps(row['replies']).isEmpty
                  ? <Map<String, dynamic>>[row]
                  : _maps(row['replies']))
              .toList();
        }
        _loading = false;
      });
    } on RequestException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  static const _tabs = <String>['ds-bot.s69', 'ds-bot.s70', 'ds-bot.s71', 'ds-bot.s72'];

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: <Widget>[
                Text(
                  L10n.tr('ds-bot.s73'),
                  style: DsTypography.h4.copyWith(color: c.labelPrimary),
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(Icons.refresh, color: c.labelSecondary),
                  onPressed: _load,
                ),
              ],
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _tabs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) => ChoiceChip(
                label: Text(L10n.tr(_tabs[i])),
                selected: i == _tab,
                onSelected: (_) => setState(() {
                  _tab = i;
                  _load();
                }),
              ),
            ),
          ),
          if (_tab == 2)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _query,
                      style: DsTypography.base.copyWith(color: c.labelPrimary),
                      decoration: InputDecoration(
                        hintText: L10n.tr('ds-bot.s74'),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: _load,
                    child: Text(L10n.tr('ds-bot.s17')),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Expanded(child: _body(c)),
        ],
      ),
    );
  }

  Widget _body(DsColors c) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: c.brand));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: DsTypography.small.copyWith(color: c.danger),
          ),
        ),
      );
    }
    if (_rows.isEmpty) {
      return Center(
        child: Text(
          L10n.tr('ds-bot.s75'),
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      itemCount: _rows.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: c.borderL1),
      itemBuilder: (_, i) {
        final row = _rows[i];
        final label = <String>[
          for (final key in <String>['name', 'botId', 'roomId', 'text', 'label'])
            if (row[key] is String && (row[key] as String).isNotEmpty)
              row[key] as String,
        ].join(' · ');
        final detail = <String>[
          for (final key in <String>['text', 'summary', 'detail', 'status'])
            if (row[key] is String && (row[key] as String).isNotEmpty &&
                !label.contains(row[key]))
              row[key] as String,
        ].join('\n');
        return ListTile(
          dense: true,
          title: Text(
            label.isEmpty ? L10n.tr('ds-bot.s76') : label,
            style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
          ),
          subtitle: detail.isEmpty
              ? null
              : Text(
                  detail,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.small.copyWith(color: c.labelSecondary),
                ),
        );
      },
    );
  }
}
