/// 会话队列动作（从 chat_state.dart 拆出，宪法 §7 ≤500 行）：
/// bridge `mobile-queue-v1` 的读快照、撤回 / 改插话 / 改写。
/// 协议事实见 `bridge/queue.dart` 文件头（IKX2AE）。
library;

import '../design/l10n.dart';
import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/queue.dart';
import 'chat_history_actions.dart';
import 'chat_state.dart';

/// 拉队列快照（`session-queues`）：未协商能力位时不发帧（老桥回
/// UNKNOWN_TYPE，整块 UI 也隐藏）。
Future<void> loadChatQueue(ChatState state) async {
  final id = state.sessionId;
  if (id == null || !state.queueSupported) return;
  try {
    applyChatQueue(state, await state.gateway.fetchQueue(id));
  } on RequestException catch (e) {
    DshLog.w('ui queue fetch failed sid=$id ${e.code}');
  }
}

/// 用服务端快照替换队列，并摘掉文本相同的本地乐观气泡——
/// 队列项由「排队」管理面板统一展示，避免同一条文字出现两份。
void applyChatQueue(ChatState state, List<QueueEntry> next) {
  state.queue = next;
  // 服务端队列项可能带 `[client-brief]` 首行，本地乐观气泡没有 —— 比之前先剥掉
  // （同 mergeRefreshedHistory 的口径，2026-12-13）。
  final texts = {for (final e in next) withoutClientBrief(e.text)}..remove('');
  if (texts.isNotEmpty) {
    state.messages = [
      for (final m in state.messages)
        if (!(m.role == 'user' &&
            m.seq < 0 &&
            texts.contains(withoutClientBrief(m.text))))
          m,
    ];
  }
  state.notifyUi();
}

/// 撤回一条排队输入（queue-update action=remove）。
Future<void> removeQueued(ChatState state, String inboxId) =>
    _queueWrite(state, inboxId, 'remove');

/// 把排队项改成下一步插话（action=steer）。
Future<void> steerQueued(ChatState state, String inboxId) =>
    _queueWrite(state, inboxId, 'steer');

/// 改写排队项文本（action=edit；带图项 resendable=false，UI 不给入口）。
Future<void> editQueued(ChatState state, String inboxId, String text) =>
    _queueWrite(state, inboxId, 'edit', text: text);

Future<void> _queueWrite(
  ChatState state,
  String inboxId,
  String action, {
  String? text,
  bool retried = false,
}) async {
  final id = state.sessionId;
  if (id == null) return;
  state.lastError = null;
  final before = _entryById(state, inboxId);
  try {
    final next = await state.gateway.updateQueue(
      id,
      inboxId,
      action,
      text: text,
    );
    // queue=null 表示写成功但重读失败：再发一次读帧拿快照。
    if (next != null) {
      applyChatQueue(state, next);
    } else {
      await loadChatQueue(state);
    }
  } on RequestException catch (e) {
    // 队列项失配（内核已经把它消费掉，或重新 splice 过、换了 id）：先把
    // 服务端快照拉回来对齐——否则条上那条永远挂着，怎么点都「取消不了」
    // （2026-12-05 真机：条目还在条上，提示 queued item is no longer pending）。
    if (!retried && _isStaleQueueError(e)) {
      await loadChatQueue(state);
      final again = _sameTextEntry(state, before);
      if (again != null && again.inboxId != inboxId) {
        await _queueWrite(
          state,
          again.inboxId,
          action,
          text: text,
          retried: true,
        );
        return;
      }
      state.reportError(
        '队列操作失败',
        RequestException(
          e.code,
          _staleText(e),
          statusCode: e.statusCode,
          details: e.details,
        ),
      );
      state.notifyUi();
      return;
    }
    // 其它错误原样透传（桥 IKX2AE：QUEUE_TOO_LATE / TURN_ENDED 由内核产生）。
    state.reportError(
      L10n.tr('chatui.s90'),
      e,
      retry: () => _queueWrite(state, inboxId, action, text: text),
    );
    state.notifyUi();
  }
}

/// 队列项在本地快照里的那一份（按 id）；找不到返回 null。
QueueEntry? _entryById(ChatState state, String inboxId) {
  for (final e in state.queue) {
    if (e.inboxId == inboxId) return e;
  }
  return null;
}

/// 刷新后的快照里，与 [old] 是「同一条排队输入」的那一项（换了 id 也能认出来）。
QueueEntry? _sameTextEntry(ChatState state, QueueEntry? old) {
  if (old == null) return null;
  for (final e in state.queue) {
    if (e.text == old.text && e.slot == old.slot && e.mode == old.mode) {
      return e;
    }
  }
  return null;
}

/// 是不是「这一项已经不在队列里了」这类失配错误。
bool _isStaleQueueError(RequestException e) =>
    e.code == 'QUEUE_TOO_LATE' ||
    e.code == 'TURN_ENDED' ||
    e.message.contains('no longer pending');

/// 失配错误给用户看的一句话（内核原话是英文，"queued item is no longer
/// pending" 直接显示出来没人看得懂）。
String _staleText(RequestException e) =>
    e.code == 'TURN_ENDED' ? '这一轮已经结束，队列已清空' : '这条排队输入已经发出去，来不及撤回了';
