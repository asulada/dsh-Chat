/// 「收起后显示的回复」过滤纯函数（对照官方 App 通用设置 · C 项）。
///
/// 轮（turn）= 每条 user 消息到下一条 user 消息之前；首条 user 之前的消息
/// 属于「轮次之间」，始终可见。过滤规则：
/// - `FoldedReplies.all` 或流式进行中：全部可见（流式中永不过滤）；
/// - 轮运行中（轮内有未 committed 的 seq<0，或它是末轮且正在流式）：全部可见；
/// - `FoldedReplies.finalOnly` 且轮完成：只保留该轮最后一条「有正文且无
///   工具调用」的助手消息；user / files / error / command 卡与 process 组
///   （折叠行）始终可见，process 组的收起由展开态逻辑负责；轮内无合格
///   助手消息则该轮助手消息全部显示（不猜）。
library;

import '../bridge/history_page.dart';
import '../design/app_settings.dart';

/// 一个轮次在消息列表里的下标区间：[start, end)，end 为 exclusive。
class TurnRange {
  const TurnRange(this.start, this.end);

  /// 轮内首条（user 消息）下标，包含。
  final int start;

  /// 轮尾下标（exclusive）：下一条 user 消息的下标，或列表末尾。
  final int end;

  bool contains(int index) => index >= start && index < end;
}

/// 划分轮次：每条 user 消息开启一轮，到下一条 user 消息前结束。
/// 首条 user 之前的前导段不构成轮（返回区间不覆盖它）。
List<TurnRange> turnsOf(List<ChatMessage> messages) {
  final turns = <TurnRange>[];
  var start = -1;
  for (var i = 0; i < messages.length; i++) {
    if (messages[i].role != 'user') continue;
    if (start >= 0) turns.add(TurnRange(start, i));
    start = i;
  }
  if (start >= 0) turns.add(TurnRange(start, messages.length));
  return turns;
}

/// 最后一轮（最后一条 user 到列表末尾）；没有任何 user 消息时返回 null。
TurnRange? lastTurnOf(List<ChatMessage> messages) {
  for (var i = messages.length - 1; i >= 0; i--) {
    if (messages[i].role == 'user') return TurnRange(i, messages.length);
  }
  return null;
}

/// 轮是否仍在运行：轮内有未 committed（seq<0）的消息，或它是末轮且正在流式。
bool turnIsRunning(List<ChatMessage> messages, TurnRange turn, bool streaming) {
  for (var i = turn.start; i < turn.end; i++) {
    if (messages[i].seq < 0) return true;
  }
  return streaming && turn.end >= messages.length;
}

/// 轮内应保留的「最终回答」助手消息下标：最后一条正文非空且无工具调用的；
/// 没有合格消息时返回 null（调用方回退为该轮助手消息全显示）。
int? finalReplyIndexOf(List<ChatMessage> messages, TurnRange turn) {
  int? keep;
  for (var i = turn.start; i < turn.end; i++) {
    final m = messages[i];
    if (m.role == 'assistant' && m.text.trim().isNotEmpty && m.toolCalls.isEmpty) {
      keep = i;
    }
  }
  return keep;
}

/// 历史归一化事件（`{type, seq, time, data}`）的末尾轮边界是不是「轮结束」。
///
/// 从末尾往前找到第一条轮边界：`turn/end` → 这一轮在服务端眼里已经收尾；
/// `turn/start` → 还在跑（或新的一轮已经起头）。两条都没有 → 这个会话还没
/// 走过一轮，当作未收尾。
///
/// 为什么需要它：`streaming` 只由**变化**事件清（turn.end / turn.failed /
/// session.status(running:false)），手机锁屏、隧道抖动、反压丢帧之后它们不会
/// 再来第二次，本地标记就永久过期了；而持久化历史里那一对边界一直都在
/// （桥 `src/host/chat/access.ts` 把 turn/start、turn/end 原样转出）。
bool tailTurnEnded(List<Map<String, dynamic>> events) {
  for (var i = events.length - 1; i >= 0; i--) {
    final type = events[i]['type'];
    if (type == 'turn/end') return true;
    if (type == 'turn/start') return false;
  }
  return false;
}

/// 有没有还在路上的本地消息（乐观上屏，`seq < 0`）。
///
/// 命令卡（role == 'command'）不在服务端历史里，天生 seq = -1，不算「在路上」。
bool hasPendingLocalMessage(List<ChatMessage> messages) =>
    messages.any((m) => m.seq < 0 && m.role != 'command');

/// 历史是否已经把末轮收尾：末条**服务端消息**带 `turnFinishedAt`（装配层只在
/// 对上 `turn/end` 时填），且没有待落库的本地消息。
///
/// 命令卡（role == 'command'）拼在列表尾部但不在服务端历史里，跳过它们往后看。
/// 渲染层的兜底判据：即便 `streaming` 标记过期，也不该继续显示「生成中」。
bool lastTurnClosedInHistory(List<ChatMessage> messages) {
  if (messages.isEmpty) return false;
  if (hasPendingLocalMessage(messages)) return false;
  for (var i = messages.length - 1; i >= 0; i--) {
    final m = messages[i];
    if (m.role == 'command') continue;
    return m.turnFinishedAt != null;
  }
  return false;
}

/// 「收起后显示的回复」过滤入口：返回可见消息（保序）。
/// 返回的元素与入参是同一批对象，列表装配层用它做 contains 判断。
List<ChatMessage> visibleMessagesOf(
  List<ChatMessage> messages,
  FoldedReplies folded,
  bool streaming,
) {
  if (folded == FoldedReplies.all || streaming) return messages;
  final turns = turnsOf(messages);
  // (轮是否运行中, 应保留的最终回答下标)；运行中的轮二者都为「全可见」语义。
  final modeByTurn = <int, (bool, int?)>{};
  for (var t = 0; t < turns.length; t++) {
    final turn = turns[t];
    modeByTurn[t] = turnIsRunning(messages, turn, streaming)
        ? (true, null)
        : (false, finalReplyIndexOf(messages, turn));
  }
  var t = 0;
  final visible = <ChatMessage>[];
  for (var i = 0; i < messages.length; i++) {
    if (t >= turns.length || !turns[t].contains(i)) {
      visible.add(messages[i]); // 轮次之间：始终可见
      continue;
    }
    final m = messages[i];
    final (running, keep) = modeByTurn[t]!;
    final show = switch (m.role) {
      // 运行中或轮内无合格消息 → 助手消息全显示（不猜哪条是最终回答）。
      'assistant' => running || keep == null || keep == i,
      // process 组不在列表里隐藏：折叠行始终可见，「收起」是展开态
      // （GroupExpandState 收起时机）的事，列表过滤只管助手正文。
      'process' => true,
      _ => true, // user / files / error / command 卡始终可见
    };
    if (show) visible.add(m);
    if (i == turns[t].end - 1) t++;
  }
  return visible;
}
