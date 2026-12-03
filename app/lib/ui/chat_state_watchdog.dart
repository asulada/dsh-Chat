part of 'chat_state.dart';

/// 「生成中」标记的自我校正（2026-12-02 真机：思考中·秒表一直挂在输入条上方）。
///
/// `streaming` 只由三条**变化**事件清：`chat.turn.end`、`chat.turn.failed`、
/// `chat.session.status(running:false)`。手机锁屏、隧道抖动、反压丢帧之后
/// 它们不会再发第二次，本地标记就永久过期 —— 而这一轮不会再有第二次收尾帧，
/// 于是活动条一直挂着，直到退出会话重建内存状态。
///
/// 这里给两条兜底，都不依赖那三条帧：
/// 1. [reconcileStreaming]：重拉历史之后对一次持久化真相 —— 历史尾部的
///    `turn/end` 边界不会过期。
/// 2. [touchStreamWatchdog]：streaming 期间连续静默就主动重拉一次，让 1 收口。
///
/// 两条都只在**真的没帧了**的时候动手（[reconcileSilence]）：帧还在流时，
/// 历史里必然是 `turn/start` 起头、还没收尾，此时按上一轮的 turn/end 判死会
/// 误杀掉正在跑的轮（比如另一台客户端发起的轮，本端只是看着）。

/// 静默多久判定「收尾帧已经丢了」。正常一轮里工具行、正文、提交帧密到秒级，
/// 15 s 没有任何帧只可能是没在跑了（长工具执行期间桥仍会推工具状态帧）。
const Duration _streamSilence = Duration(seconds: 15);

/// 重拉历史之后多久之内不认「静默」：历史应答本身要几百毫秒到几秒，
/// 期间到达的帧不该被判成分家在即。
const Duration _reconcileSilence = Duration(seconds: 3);

/// 看门狗检查节拍。
const Duration _watchdogTick = Duration(seconds: 5);

/// 看门狗重拉的最长间隔（长工具期间连续落空后退避到这里）。
const Duration _watchdogRetryCap = Duration(minutes: 2);

/// 每来一帧调一次：记心跳；没在生成就把表停掉，在生成就按需起表。
void touchStreamWatchdog(ChatState state) {
  state._lastFrameAt = DateTime.now();
  state._watchdogRetryGap = _streamSilence; // 有帧 = 这条路走通了，下次还按最短间隔试
  if (!state.streaming) {
    state._streamWatchdog?.cancel();
    state._streamWatchdog = null;
    return;
  }
  state._streamWatchdog ??= Timer.periodic(_watchdogTick, (_) {
    if (!state.streaming) {
      state._streamWatchdog?.cancel();
      state._streamWatchdog = null;
      return;
    }
    final now = DateTime.now();
    if (now.difference(state._lastFrameAt) < _streamSilence) return;
    // 重拉本身要几秒，别让下一拍再叠一次（心跳不动，静默判据才继续成立）。
    if (now.difference(state._watchdogLastTryAt) < state._watchdogRetryGap) {
      return;
    }
    state._watchdogLastTryAt = now;
    // 真在跑长工具时桥可能长时间不推帧，重拉会一次次落空：退避到 2 分钟封顶，
    // 免得一个 5 分钟的构建把历史重拉刷成每 15 s 一次。
    final next = state._watchdogRetryGap * 2;
    state._watchdogRetryGap = next > _watchdogRetryCap
        ? _watchdogRetryCap
        : next;
    DshLog.w('ui stream watchdog silent sid=${state.sessionId}');
    unawaited(state.reloadHistory());
  });
}

/// 历史重拉之后按服务端持久化真相校正「生成中」。
///
/// 判据全在 [tailTurnEnded] / [hasPendingLocalMessage] 里（work_steps.dart，
/// 有单测）；这里只负责「什么时候信它」和落状态：
/// - 帧还在流（`_reconcileSilence` 内有心跳）→ 不判，避免误杀正在跑的轮；
/// - 有本端刚发出、还没落库的轮（seq<0 乐观气泡）→ 不判，那一瞬历史尾部还是
///   **上一轮**的 turn/end，据此判死会连同已收到的流式正文一起清掉。
void reconcileStreaming(ChatState state) {
  if (!state.streaming) return;
  if (DateTime.now().difference(state._lastFrameAt) < _reconcileSilence) return;
  if (hasPendingLocalMessage(state.messages)) return;
  if (!tailTurnEnded(state.rawEvents)) return;
  DshLog.w('ui streaming reconciled by history sid=${state.sessionId}');
  state.streaming = false;
  state._turnClosed = true;
  state._clearStream();
}
