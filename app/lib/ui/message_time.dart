// ---------- 消息时间戳（2026-12-12 用户反馈「对话里每条消息都没有时间戳」） ----------
//
// 数据早就有了：history 装配时每条 user/assistant 消息都带 `startedAt`
// （`bridge/history_page.dart` 的 `startedAt: event.time`，事件 epoch ms），
// 缺的只是渲染这一行。所以这里只做「格式化 + 一行小字」，不动协议与模型。
//
// 文案口径：同一天只给 `HH:mm`；昨天给 `昨天 HH:mm`；同年给 `M月d日 HH:mm`；
// 跨年才补年份。消息列表里绝大多数是当天往来，逐条写全日期会把每一行都撑长。

library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';

/// 一条消息的时间文案（[now] 仅供测试注入固定「今天」）。
String messageTimeLabel(int epochMs, {DateTime? now}) {
  final at = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final ref = now ?? DateTime.now();
  final hm = '${_two(at.hour)}:${_two(at.minute)}';
  final day = DateTime(at.year, at.month, at.day);
  final today = DateTime(ref.year, ref.month, ref.day);
  // 未来时间（桥与本机时钟有偏差）按「今天」走，不显示「明天」。
  final diff = today.difference(day).inDays;
  if (diff <= 0) return hm;
  if (diff == 1) return '昨天 $hm';
  if (at.year == ref.year) return '${at.month}月${at.day}日 $hm';
  return '${at.year}年${at.month}月${at.day}日 $hm';
}

String _two(int n) => n < 10 ? '0$n' : '$n';

/// 消息下方的一行时间戳。
///
/// 对齐跟气泡走：用户消息右对齐（贴着气泡右缘），助手消息左对齐（贴着正文左缘）。
/// 字号用 [DsTypography.caption] + `labelTertiary`，不抢正文；上边距
/// [DsSpacing.messageTimeGap]（4dp，与气泡内 8dp 竖内边距错开，不与正文粘连）。
class MessageTimeLabel extends StatelessWidget {
  const MessageTimeLabel({
    super.key,
    required this.at,
    required this.colors,
    required this.alignEnd,
  });

  final int at;
  final DsColors colors;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: DsSpacing.messageTimeGap),
        child: Text(
          messageTimeLabel(at),
          style: DsTypography.caption.copyWith(color: colors.labelTertiary),
        ),
      ),
    );
  }
}
