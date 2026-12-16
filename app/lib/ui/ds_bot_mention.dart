/// DS Bot 私聊/群聊输入框的 `@` 提及菜单（与官方 web/mobile 语义一致）。
///
/// 触发：输入 `@` 后弹出成员卡片；私聊列其他 bot，群聊列成员 + 「所有人」，
/// 选中插入 `@Name `（所有人按当前语言插 `@所有人 ` / `@everyone `）。
/// 纯 UI + 文本编辑，不碰桥协议（服务端按文本里的 `@Name` 识别路由）。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'ds_bot_avatar.dart';

/// 提及候选项：一个 bot 或「所有人」。
class DsMentionCandidate {
  const DsMentionCandidate({
    required this.insert,
    required this.label,
    required this.subtitle,
    this.botId,
    this.color = '',
    this.everyone = false,
  });

  /// 插入到输入框的文本（含尾部空格），如 `@王的替身 `。
  final String insert;
  /// 卡片主标题。
  final String label;
  /// 卡片副标题（bot 的 role / 「N 位成员」）。
  final String subtitle;
  /// bot id（「所有人」为 null）；头像按需加载时要用。
  final String? botId;
  /// 身份色 ink id / #rrggbb（可能为空）。
  final String color;
  /// 是否为「所有人」项。
  final bool everyone;
}

/// 构造候选列表。
///
/// - [bots]：团队全部 bot（`DsBotState.bots`）。
/// - [kind]：私聊列出除自己外的 bot；群聊按 [members] 顺序列出成员 + 「所有人」。
/// - [query]：`@` 之后的过滤串（大小写不敏感，命中名字/角色）。
/// - [everyoneLabel]：当前语言的「所有人」文案（由调用方传，保证 i18n）。
List<DsMentionCandidate> dsMentionCandidates({
  required List<DsBotInfo> bots,
  required bool isRoom,
  required List<String> members,
  required String query,
  required String everyoneLabel,
  String? selfId,
}) {
  final needle = query.trim().toLowerCase();
  final source = isRoom
      ? <DsBotInfo>[
          for (final id in members)
            for (final b in bots)
              if (b.id == id) b,
        ]
      : <DsBotInfo>[
          for (final b in bots)
            if (b.id != selfId) b,
        ];

  final out = <DsMentionCandidate>[];
  for (final b in source) {
    if (needle.isNotEmpty &&
        !b.name.toLowerCase().contains(needle) &&
        !b.role.toLowerCase().contains(needle)) {
      continue;
    }
    out.add(DsMentionCandidate(
      insert: '@${b.name} ',
      label: b.name,
      subtitle: b.role,
      botId: b.id,
      color: b.color,
    ));
  }

  // 「所有人」只在群聊、成员 ≥ 2、且查询命中时给出（对齐官方 at-menu.js）。
  final everyoneWords = <String>[
    everyoneLabel,
    'all',
    'everyone',
    '所有人',
    '全体',
  ];
  final everyoneHit = needle.isEmpty ||
      everyoneWords.any((w) => w.toLowerCase().startsWith(needle));
  if (isRoom && source.length > 1 && everyoneHit) {
    // 官方约定：语言词被 mention 识别时用本地化词，否则回退 canonical `everyone`。
    final canonical = ['all', 'everyone', '所有人', '全体'];
    final all = everyoneLabel.trim().isEmpty
        ? 'everyone'
        : (canonical.contains(everyoneLabel.toLowerCase())
            ? everyoneLabel
            : 'everyone');
    out.add(DsMentionCandidate(
      insert: '@$all ',
      label: everyoneLabel,
      subtitle: L10n.tr('ds-bot.s121', {'count': '${source.length}'}),
      everyone: true,
    ));
  }
  return out;
}

/// 找出文本框里当前光标处的 `@query`：光标前最近一个 `@`（行首或空白后）到光标。
///
/// 返回 `null` 表示不在提及输入态。匹配英文/中文均可，遇空白即停。
DsMentionQuery? detectMentionQuery(String text, int cursor) {
  final end = cursor.clamp(0, text.length);
  var i = end - 1;
  while (i >= 0 && !_isBreak(text.codeUnitAt(i))) {
    i--;
  }
  // i 指向断点；其后的一个字符必须是 '@' 才触发。
  if (i + 1 >= end || text.codeUnitAt(i + 1) != 64) return null; // '@'=64
  final query = text.substring(i + 2, end);
  // query 里不允许再有空白（提及名字不含空格）。
  if (query.contains(RegExp(r'\s'))) return null;
  return DsMentionQuery(start: i + 1, query: query);
}

bool _isBreak(int unit) =>
    unit == 32 || // space
    unit == 10 || // \n
    unit == 9; // \t

class DsMentionQuery {
  const DsMentionQuery({required this.start, required this.query});

  /// `@` 在文本里的下标。
  final int start;
  /// `@` 之后已输入的过滤串。
  final String query;
}

/// 把 [query] 命中的候选项应用回输入框：替换 `@query` 为 `candidate.insert`。
String applyMention(String text, DsMentionQuery query, String insert) {
  final end = query.start + 1 + query.query.length;
  return text.substring(0, query.start) + insert + text.substring(end);
}

/// 提及菜单卡片（浮在输入框上方）。
class DsMentionMenu extends StatelessWidget {
  const DsMentionMenu({
    super.key,
    required this.colors,
    required this.client,
    required this.candidates,
    required this.onPick,
  });

  final DsColors colors;
  final DsBotClient? client;
  final List<DsMentionCandidate> candidates;
  final ValueChanged<DsMentionCandidate> onPick;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    if (candidates.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: c.bgLayer1,
        borderRadius: BorderRadius.circular(DsSpacing.settingsCardRadius),
        boxShadow: [
          BoxShadow(
            color: c.bgBase.withValues(alpha: 0.18),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Text(
              L10n.tr('ds-bot.s122'),
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ),
          for (final item in candidates)
            InkWell(
              onTap: () => onPick(item),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Row(
                  children: [
                    item.everyone
                        ? Icon(Icons.groups_outlined,
                            size: 20, color: c.labelSecondary)
                        : DsBotAvatar(
                            colors: c,
                            name: item.label,
                            avatar: null,
                            client: client,
                            botId: item.botId,
                            color: item.color,
                            radius: 12,
                          ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.label,
                              style: DsTypography.base
                                  .copyWith(color: c.labelPrimary)),
                          if (item.subtitle.isNotEmpty)
                            Text(item.subtitle,
                                style: DsTypography.caption
                                    .copyWith(color: c.labelTertiary)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}
