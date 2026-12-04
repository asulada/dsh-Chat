/// 主聊天页的正文槽装配（从 chat_page.dart 拆出，宪法 §7 单文件 ≤500 行）。
///
/// 只做一件事：把 ChatState 的当前状态接到「加载中 / 空态 / 消息列表」三选一，
/// 并把 HITL 提问审批卡排进正文流（2026-11-28 起不再是一个钉在列表上方、
/// 按比例限高内滚的独立面板）。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../design/tokens.dart';
import 'chat_list.dart';
import 'chat_state.dart';
import 'composer.dart';
import 'empty_greeting.dart';
import 'question_card.dart';

/// 装出正文槽。
///
/// [composerKey] 只给空态的建议词回填用（点建议 → 填进输入框）。
Widget buildChatBody({
  required ChatState state,
  required DsColors colors,
  required GlobalKey<ComposerState> composerKey,
}) {
  if (state.loadingHistory && state.messages.isEmpty) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(strokeWidth: 2),
          SizedBox(height: 12),
          Text('正在加载会话…'),
        ],
      ),
    );
  }
  final panel = _hitlPanel(state, colors);
  // 本轮该会话还有挂起的提问/审批吗：有就一定要渲染，哪怕正文是空态。
  final hasHitl =
      state.hitl.sessionQuestions(state.sessionId).isNotEmpty ||
      state.hitl.sessionApprovals(state.sessionId).isNotEmpty;
  if (state.isEmpty) {
    if (!hasHitl) {
      return EmptyGreeting(
        colors: colors,
        state: state,
        onPickSuggestion: (text) => composerKey.currentState?.fillDraft(text),
      );
    }
    // 正文还没有消息、但已经在等用户作答：卡片直接铺在正文槽里。不进
    // ChatList —— 那边的 anchor 把零线压在屏幕下缘，单张卡会被顶到视野外。
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: DsSpacing.chatListOverlap),
      child: panel,
    );
  }
  return ChatList(
    state: state,
    colors: colors,
    onToggleTurn: (turn) => toggleTurn(state, turn),
    trailing: panel,
  );
}

HitlPanel _hitlPanel(ChatState state, DsColors colors) => HitlPanel(
  state: state.hitlState,
  sessionId: state.sessionId,
  colors: colors,
  onAnswer: state.answerQuestion,
  onDecide: state.decideApproval,
  // 老桥不认对应帧：卡片不出现，别让用户以为能作答/审批。
  questionsEnabled: CapabilityGate.enabled(
    state.gateway,
    DsCapabilities.questions,
  ),
  approvalsEnabled: CapabilityGate.enabled(
    state.gateway,
    DsCapabilities.approvals,
  ),
);
