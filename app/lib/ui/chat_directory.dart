/// 正文目录（2026-12-01 用户要求）：点正文右侧边条，弹出按轮次列出的目录，
/// 点一条直接滚到那一条。
///
/// 只列「用户提问」——一轮的起点。助手正文、过程组、轮尾行都跟着这一轮走，
/// 全列出来会把面板变成消息流水账，反而更不好找。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/models.dart';
import '../design/tokens.dart';
import 'chat_rows.dart';
import 'window_class.dart';

/// 目录里的一条：一轮提问在行序列里的位置。
class ChatDirectoryEntry {
  const ChatDirectoryEntry({
    required this.rowIndex,
    required this.turn,
    required this.preview,
    this.at,
  });

  /// 该轮首行在行序列里的下标（跳转锚点，见 `ChatList` 里的行跳转）。
  final int rowIndex;

  /// 第几轮，从 1 起。
  final int turn;

  /// 提问的摘要（空白已折叠、超长截断）。
  final String preview;

  /// 提问时间（epoch ms）；流式中的临时消息没有时间，为 null。
  final int? at;
}

/// 从行序列抽目录条目（纯函数，便于单测）。
///
/// 只认 [UserRow]：它是一轮的唯一稳定起点，其余行都由它派生。
List<ChatDirectoryEntry> chatDirectoryEntries(List<ChatRow> rows) {
  final out = <ChatDirectoryEntry>[];
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row is! UserRow) continue;
    out.add(
      ChatDirectoryEntry(
        rowIndex: i,
        turn: out.length + 1,
        preview: chatDirectoryPreview(row.message),
        at: row.message.startedAt,
      ),
    );
  }
  return out;
}

/// 一条消息在目录里的摘要：有正文取首段，只有图时写图数。
String chatDirectoryPreview(ChatMessage message, {int max = 42}) {
  final text = message.text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty) {
    final count = message.images.length;
    return count > 0 ? '［图片 ×$count］' : '（空消息）';
  }
  return text.length <= max ? text : '${text.substring(0, max)}…';
}

/// 目录里的时间：当天只写时:分，跨天补上月-日。
String chatDirectoryClock(int? epochMs, {DateTime? now}) {
  if (epochMs == null) return '';
  final at = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final ref = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final clock = '${two(at.hour)}:${two(at.minute)}';
  final sameDay =
      at.year == ref.year && at.month == ref.month && at.day == ref.day;
  return sameDay ? clock : '${two(at.month)}-${two(at.day)} $clock';
}

/// 打开正文目录。返回被点中的那条的行下标，取消为 null。
Future<int?> showChatDirectory(
  BuildContext context, {
  required DsColors colors,
  required List<ChatDirectoryEntry> entries,
}) {
  return showModalBottomSheet<int>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: colors.bgLayer1,
    isScrollControlled: true,
    builder: (_) => ChatDirectorySheet(colors: colors, entries: entries),
  );
}

/// 目录面板本体：标题行 + 可滚的轮次列表。
class ChatDirectorySheet extends StatelessWidget {
  const ChatDirectorySheet({
    super.key,
    required this.colors,
    required this.entries,
  });

  final DsColors colors;
  final List<ChatDirectoryEntry> entries;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    // 高度取屏幕的 0.62：够看七八轮，又不至于把正文全盖住——
    // 关掉面板后还能看见刚才那条消息落在哪儿。
    final height = MediaQuery.sizeOf(context).height * 0.62;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpacing.screenPad,
                DsSpacing.blockGap,
                DsSpacing.screenPad,
                DsSpacing.composerKeyGap,
              ),
              child: Row(
                children: [
                  Text(
                    '正文目录',
                    style: DsTypography.h4.copyWith(color: c.labelPrimary),
                  ),
                  const Spacer(),
                  Text(
                    '共 ${entries.length} 轮',
                    style: DsTypography.caption.copyWith(
                      color: c.labelTertiary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(
                  DsSpacing.screenPad,
                  0,
                  DsSpacing.screenPad,
                  DsSpacing.screenPad,
                ),
                itemCount: entries.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: DsSpacing.composerKeyGap),
                itemBuilder: (context, i) => _DirectoryTile(
                  entry: entries[i],
                  colors: c,
                  onTap: () => Navigator.of(context).pop(entries[i].rowIndex),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 目录里的一行：轮次序号 + 提问摘要 + 时间。
class _DirectoryTile extends StatelessWidget {
  const _DirectoryTile({
    required this.entry,
    required this.colors,
    required this.onTap,
  });

  final ChatDirectoryEntry entry;
  final DsColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final clock = chatDirectoryClock(entry.at);
    return Material(
      color: c.bgOverlay,
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpacing.composerKeyGap,
            DsSpacing.composerKeyGap,
            DsSpacing.composerKeyGap,
            DsSpacing.composerKeyGap,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: DsSpacing.chatDirectoryTurnWidth,
                child: Text(
                  '${entry.turn}',
                  textAlign: TextAlign.center,
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelTertiary,
                  ),
                ),
              ),
              const SizedBox(width: DsSpacing.composerKeyGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.small.copyWith(
                        color: c.labelPrimary,
                      ),
                    ),
                    if (clock.isNotEmpty)
                      Text(
                        clock,
                        style: DsTypography.caption.copyWith(
                          color: c.labelTertiary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
