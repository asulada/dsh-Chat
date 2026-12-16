/// DS Bot 通知中心（2026-12-16 能力补齐）：把桥侧已有但没露出入口的
/// `notices` 读端点接成 Bottom Sheet。宽容解析内核通知条目（shape 未冻结），
/// 缺字段不抛；只读，不改状态。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../bridge/gateway_events.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'ds_bot_widgets.dart';

/// 一条通知的宽容投影。
class DsBotNotice {
  const DsBotNotice({
    required this.id,
    required this.title,
    required this.body,
    required this.kind,
    required this.time,
  });

  final String id;
  final String title;
  final String body;
  final String kind;
  final int? time;

  /// 从 notices 应答里的单个 entry 解析（字段逐级回退，绝不抛）。
  static DsBotNotice fromJson(Map<String, dynamic> json) {
    String pick(List<String> keys) {
      for (final key in keys) {
        final value = json[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return '';
    }

    final rawTime = json['time'] ?? json['at'] ?? json['createdAt'];
    return DsBotNotice(
      id: pick(const ['id']) ,
      title: pick(const ['title', 'name', 'summary', 'kind']),
      body: pick(const ['text', 'body', 'message', 'detail', 'note']),
      kind: pick(const ['type', 'kind', 'event']),
      time: rawTime is num ? rawTime.toInt() : null,
    );
  }
}

/// 从 notices 应答解析通知列表（纯函数，单测直接断言）。
List<DsBotNotice> parseDsBotNotices(Map<String, dynamic> response) {
  final raw = response['notices'];
  if (raw is! List) return const <DsBotNotice>[];
  final out = <DsBotNotice>[];
  final ids = <String>{};
  for (final entry in raw) {
    if (entry is! Map) continue;
    final notice = DsBotNotice.fromJson(Map<String, dynamic>.from(entry));
    // 用内容或序号做去重键（内核 id 可能缺席）。
    final key = notice.id.isNotEmpty
        ? notice.id
        : '${notice.title}|${notice.body}|${out.length}';
    if (ids.contains(key)) continue;
    ids.add(key);
    out.add(notice);
  }
  return out;
}

/// 打开通知中心 Sheet。
Future<void> showDsBotNotices(
  BuildContext context, {
  required DsBotClient client,
  required DsColors colors,
}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.bgLayer1,
      builder: (_) => DsBotNoticesSheet(client: client, colors: colors),
    );

class DsBotNoticesSheet extends StatefulWidget {
  const DsBotNoticesSheet({
    super.key,
    required this.client,
    required this.colors,
  });

  final DsBotClient client;
  final DsColors colors;

  @override
  State<DsBotNoticesSheet> createState() => _DsBotNoticesSheetState();
}

class _DsBotNoticesSheetState extends State<DsBotNoticesSheet> {
  List<DsBotNotice> _notices = const [];
  bool _loading = true;
  String? _error;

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
      final response = await widget.client.notices(boot: true);
      if (!mounted) return;
      setState(() {
        _notices = parseDsBotNotices(response);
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
  Widget build(BuildContext context) {
    final c = widget.colors;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      L10n.tr('ds-bot.s101'),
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
    if (_notices.isEmpty) {
      return DsBotEmptyView(
        colors: c,
        icon: Icons.notifications_none,
        title: L10n.tr('ds-bot.s102'),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.liGap),
      itemCount: _notices.length,
      separatorBuilder: (_, _) =>
          Divider(height: 1, color: c.borderL1, indent: 16, endIndent: 16),
      itemBuilder: (context, index) {
        final notice = _notices[index];
        final meta = <String>[
          if (notice.kind.isNotEmpty) notice.kind,
          if (notice.time != null) _stamp(notice.time!),
        ].join(' · ');
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.screenPad,
            vertical: DsSpacing.settingsCardPadV,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (meta.isNotEmpty)
                Text(
                  meta,
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                ),
              if (notice.title.isNotEmpty) ...[
                const SizedBox(height: DsSpacing.liGap / 2),
                Text(
                  notice.title,
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelPrimary,
                  ),
                ),
              ],
              if (notice.body.isNotEmpty) ...[
                const SizedBox(height: DsSpacing.liGap / 2),
                Text(
                  notice.body,
                  style: DsTypography.small.copyWith(color: c.labelSecondary),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  String _stamp(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${dt.month}/${dt.day} ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  String _two(int n) => n.toString().padLeft(2, '0');
}
