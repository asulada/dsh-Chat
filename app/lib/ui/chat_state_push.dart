// 推送类服务端帧的落状态（从 chat_state.dart 拆出：宪法 §7 单文件 ≤500 行）。
//
// 对应对照表 `dsh-remote-bridge/docs/project/CLIENT-GAP-INVENTORY.md` §1：
// 这三类帧**没有 requestId 回显**，只能按 kind + sessionId 归属：
// - `goal-updated`（ws-pushes.ts:280-320）：目标态整份推送，含 clearedAt；
// - `turn-outline-updated`（ws-pushes.ts）：轮大纲整份推送（asOfSeq 单调）；
// - `approval-resolved`（ws-hitl.ts:51）：**广播**给同设备所有连接，
//   本端审批过的也会再回来一次，必须幂等。
part of 'chat_state.dart';

/// `goal-updated` 的落状态。
///
/// 桥只在投影里有 goal 时才推（`ws-pushes.ts`）——**空数组/缺席不代表没有目标**，
/// 所以这里只做「有 goal 就覆盖、带 clearedAt 就清空」，不做缺席推断。
/// 状态存进 [projections] 而不是另立字段：goal_dock / chat_page 都读
/// `goalOf(state.projections)`，另立字段得改所有读取方，得不偿失。
extension ChatGoalPush on ChatState {
  void applyGoalPush(
    Map<String, dynamic>? goal, {
    String? activation,
    int? clearedAt,
  }) {
    if (activation != null && activation.isNotEmpty) {
      goalActivation = activation;
    }
    if (goal == null) {
      // clearedAt 非空 = 目标被清除（内核 goal clear）。桥也允许不带
      // clearedAt 的空 goal 表示「当前没有目标」，两种都按无目标处理。
      _setProjectionGoal(null);
      return;
    }
    _setProjectionGoal(_normalizeGoalProjection(goal));
  }

  /// 推送里的 `goal` 是**投影值**（`{goal:{id,revision,objective,phase}, roundsStarted}`，
  /// 与 history 的 `projections.values.goal` 同形），不是裸快照。
  ///
  /// 两种形状都收：裸快照（带 `objective`/`phase` 没有内层 `goal`）自动包一层。
  /// 为什么容错：`goalOf` 只认投影形状，桥若哪天改成直接推内核快照，
  /// 客户端会静默变成「目标条永远不显示」——这种降级没有报错，最难查。
  Map<String, dynamic> _normalizeGoalProjection(Map<String, dynamic> goal) {
    final out = Map<String, dynamic>.from(goal);
    final nested = out['goal'];
    if (nested is! Map && out.containsKey('objective')) {
      out['goal'] = Map<String, dynamic>.from(goal);
    }
    return out;
  }

  /// 把 goal 写进 `projections.values.goal`，保留 projections 其它键。
  ///
  /// projections 可能是 null（还没拉过 history）——此时按同一形状新建，
  /// 让 `goalOf` 的 `values` 分支能读到。
  void _setProjectionGoal(Map<String, dynamic>? goal) {
    final base = projections;
    if (base == null) {
      projections = <String, dynamic>{
        'values': <String, dynamic>{'goal': goal},
      };
      return;
    }
    final values = base['values'];
    final nextValues = <String, dynamic>{
      if (values is Map) ...Map<String, dynamic>.from(values),
      'goal': goal,
    };
    projections = <String, dynamic>{...base, 'values': nextValues};
  }
}

/// `turn-outline-updated` 的落状态。
///
/// 大纲是**整份**推送（不是增量）：直接替换，不做合并。`asOfSeq` 用来丢弃
/// 乱序到达的旧版（重连补推与实时推可能交错），比按 turn 比对便宜且不易错。
extension ChatTurnOutlinePush on ChatState {
  void applyTurnOutline(int asOfSeq, List<TurnOutlineEntry> outline) {
    if (turnOutlineAsOfSeq != null && asOfSeq < turnOutlineAsOfSeq!) {
      // 旧于已应用的版本：丢弃（桥保证同一连接内单调，跨连接不保证）。
      return;
    }
    turnOutlineAsOfSeq = asOfSeq;
    turnOutline = List<TurnOutlineEntry>.unmodifiable(outline);
  }
}

/// `timeline-updated` 的落状态。
///
/// 桥推的是整份 wire view（trees/reports/annotations...），在这里用
/// [readTimeline] fail-closed 解析：版本键/坏结构 → null，保留上一份好视图
/// 而不是清空（桥缺席时也不推，null 本身不代表「空时间线」）。
/// `asOfSeq` 单调丢弃乱序版本，与 [ChatTurnOutlinePush.applyTurnOutline] 同构。
extension ChatTimelinePush on ChatState {
  void applyTimeline(int asOfSeq, dynamic rawView) {
    if (timelineAsOfSeq != null && asOfSeq < timelineAsOfSeq!) return;
    timelineAsOfSeq = asOfSeq;
    timeline = readTimeline(rawView);
  }

  /// history 首屏 projections 里带 `values.timeline`（内核 wire view 原样，
  /// 与读帧同形），直接解析，**不用再打一次 timeline 读帧**。
  ///
  /// 缺席（宿主没挂实验插件）**不清空**已有 timeline：桥缺席时也不推帧，
  /// 保留上一份好视图比清空成「没有时间线」更符合语义。
  void adoptTimelineFromProjections(Map<String, dynamic>? projections) {
    if (projections == null) return;
    final values = projections['values'];
    if (values is! Map || !values.containsKey('timeline')) return;
    final rawAsOfSeq = projections['asOfSeq'];
    final asOfSeq = rawAsOfSeq is int
        ? rawAsOfSeq
        : (rawAsOfSeq is num ? rawAsOfSeq.toInt() : 0);
    applyTimeline(asOfSeq, values['timeline']);
  }
}

/// `subscribed` 的订阅确认位。
///
/// 只记「本连接确认订阅过哪个会话」，用于把「订阅未确认」与「历史请求在飞」
/// 区分开；不做重试——桥的订阅是幂等的，缺了确认历史照样能拉到。
extension ChatSubscribedPush on ChatState {
  void markSubscribed(String sessionId) {
    if (sessionId.isEmpty) return;
    lastSubscribedSessionId = sessionId;
  }
}
