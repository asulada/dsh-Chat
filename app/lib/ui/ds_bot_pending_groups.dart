/// DS Bot 待处理页的语义分组（2026-12-16）：对齐官方 DS-Bot 收件箱的
/// 三组语义 —— 等你决定(decide) / 需要修复(fix) / Bot 建议(suggest)。
///
/// 纯函数 + 纯数据模型，零 Flutter 依赖，便于单测。只读 [DsBotState]
/// 已有字段，不动桥协议/wire/端点：
/// - decide：approval / question / view 卡片（桥已暴露）
/// - fix：暂停的派活（workSnapshot.paused）与暂停的群聊（room.paused），
///   对应官方 fix 组的「派活暂停 / 群聊接力暂停」
/// - suggest：Bot 的学习提议 —— 桥当前未暴露 learning 提案列表，故空组；
///   保留分组入口，将来桥暴露后可填，不臆造数据。
library;

import '../bridge/ds_bot.dart';

/// 三组语义，顺序即官方处理顺序（decide → fix → suggest）。
enum DsBotPendingGroup { decide, fix, suggest }

/// 一个分组条目：要么是一张可作答卡，要么是一条暂停项（点去工作面板）。
class DsBotPendingEntry {
  const DsBotPendingEntry({
    required this.key,
    required this.title,
    required this.detail,
    required this.card,
    required this.work,
  });

  /// 稳定去重键（卡片 id / 暂停工作 id）。
  final String key;
  final String title;
  final String detail;

  /// 非 null = 可作答卡（decide 组）。
  final DsBotPendingCard? card;

  /// 非 null = 暂停的派活（fix 组，点击跳工作面板）。
  final DsBotWork? work;

  bool get isCard => card != null;
  bool get isWork => work != null;
}

/// 一个分组（标题 key 交给 UI 层走 l10n，这里只给语义）。
class DsBotPendingSection {
  const DsBotPendingSection({
    required this.group,
    required this.entries,
  });

  final DsBotPendingGroup group;
  final List<DsBotPendingEntry> entries;
}

/// 把当前 state 的待处理内容按官方三组语义分组。
///
/// 组内顺序：`state.pending`（approvals→questions→views）与
/// `workSnapshot.paused` 的既有顺序，不臆造时间戳。空组保留在结果里
/// （UI 按官方做法跳过渲染），便于测试断言"三组齐全"。
List<DsBotPendingSection> groupDsBotPending(DsBotState state) {
  final decide = <DsBotPendingEntry>[
    for (final card in state.pending)
      DsBotPendingEntry(
        key: '${card.kind}:${card.id}',
        title: card.title,
        detail: card.detail,
        card: card,
        work: null,
      ),
  ];

  final fix = <DsBotPendingEntry>[];
  final seen = <String>{};
  for (final work in state.workSnapshot.paused) {
    if (work.id.isEmpty || seen.contains(work.id)) continue;
    seen.add(work.id);
    fix.add(DsBotPendingEntry(
      key: 'work:${work.id}',
      title: work.summary.isNotEmpty ? work.summary : '暂停的派活',
      detail: work.to.isNotEmpty ? '指派给 ${work.to}' : '',
      card: null,
      work: work,
    ));
  }
  for (final room in state.rooms) {
    if (!room.paused) continue;
    final key = 'room:${room.id}';
    if (seen.contains(key)) continue;
    seen.add(key);
    fix.add(DsBotPendingEntry(
      key: key,
      title: room.name,
      detail: '群聊接力已暂停',
      card: null,
      work: null,
    ));
  }

  // suggest：桥未暴露 learning 提案，保留空组（不臆造条目）。
  const suggest = <DsBotPendingEntry>[];

  return <DsBotPendingSection>[
    DsBotPendingSection(group: DsBotPendingGroup.decide, entries: decide),
    DsBotPendingSection(group: DsBotPendingGroup.fix, entries: fix),
    DsBotPendingSection(group: DsBotPendingGroup.suggest, entries: suggest),
  ];
}
