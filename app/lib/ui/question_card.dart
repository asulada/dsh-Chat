/// HITL 交互卡：DSH 向用户提问（userQuestions）与工具审批（approval）。
/// 从 chat_page 拆出的独立 widget（宪法 §7 控行数）。
///
/// 提问卡：每题列选项点选（multiSelect 多选），支持「自定义回答」文本；
/// 提交走 question-answer 帧。审批卡：允许一次 / 拒绝两键（协议无「始终允许」）。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/questions.dart';
import '../design/tokens.dart';
import 'hitl_state.dart';
import 'window_class.dart';

/// 卡片列的 key：宽度测试要量它（`readableColumnWidth` 之后的那一层）。
const hitlColumnKey = ValueKey<String>('hitl-column');

/// 挂起提问/审批卡（排在正文流末尾；无挂起项时不占空间）。
///
/// 2026-11-28 起不再是一个挂在消息列表上方的独立面板：卡片直接排进正文流
///（`ChatList.trailing`），跟消息一起滚，高度由内容决定。老实现把它钉在列表
/// 上方、限高「正文槽实高 × 0.5」，键盘弹起时正文槽被挤矮而卡片仍占半屏，
/// 消息列表被压到 0 高，用户滑不动上下文；同时它自带一块底色圆角卡片，
/// 视觉上像另一个页面（用户要求「不要单独起一个卡片，直接放到正文里」）。
class HitlPanel extends StatelessWidget {
  const HitlPanel({
    super.key,
    required this.state,
    required this.sessionId,
    required this.colors,
    required this.onAnswer,
    required this.onDecide,
    this.approvalsEnabled = true,
    this.questionsEnabled = true,
  });

  final HitlState state;

  /// 只渲染当前会话的卡：挂起表是全连接的（含其它会话），不过滤会把别的
  /// 会话的提问/审批渲染进当前页（2026-11-16 真机反馈）。
  final String? sessionId;
  final DsColors colors;

  /// 提交一套答案（chat_state.answerQuestion）。
  final void Function(PendingQuestion, List<QuestionAnswerItem>) onAnswer;

  /// 审批决定（chat_state.decideApproval）。
  final void Function(PendingApproval, bool allow) onDecide;

  /// 审批卡是否展示（approvals-v1）。老桥不认 `approval-response`，
  /// 展示了也只会点了没反应，故由调用方传 false 整段隐藏。
  final bool approvalsEnabled;

  /// 提问卡是否展示（questions-v1）。老桥不认 `question-answer`，
  /// 展示出来只会把输入条切成「作答」却发不出去。
  final bool questionsEnabled;

  @override
  Widget build(BuildContext context) {
    final questions = questionsEnabled
        ? state.sessionQuestions(sessionId)
        : const <PendingQuestion>[];
    final approvals = approvalsEnabled
        ? state.sessionApprovals(sessionId)
        : const <PendingApproval>[];
    if (questions.isEmpty && approvals.isEmpty) return const SizedBox.shrink();
    // 宽窗把卡片收在会话页可读列上（§4.16）：手机是屏宽，卡片铺满正文列；
    // 平板按 0.9 缩放，一张审批卡不会被拉成 1181dp 的横幅。宽度取实际拿到的
    // 布局宽度——抽屉打开时页面缩窄，卡片跟着收。
    //
    // 不再限高、不再内滚：卡片排在 CustomScrollView 的一个 sliver 里，跟消息
    // 一起滚，题目再多也只是把正文撑长（2026-11-28 口径）。
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite
            ? readableColumnWidth(constraints.maxWidth)
            : null;
        return Center(
          // heightFactor: 1 —— 按内容高度收缩，不吃满可用高度（否则列表顶上
          // 留一块空白），横向才居中限宽。
          heightFactor: 1,
          child: SizedBox(
            key: hitlColumnKey,
            width: maxW,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final a in approvals)
                  _ApprovalCard(
                    approval: a,
                    colors: colors,
                    onDecide: onDecide,
                  ),
                for (final q in questions)
                  _QuestionCard(
                    question: q,
                    colors: colors,
                    onAnswer: onAnswer,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ---------- 审批卡 ----------

/// 审批卡（官方 approval 包语义）：
/// - 顶部 strip 状态条（小圆点 + 「等待审批」），决定提交后按钮全禁用
///   （官方 answered 态 disabled + aria-busy）；
/// - full-access 越权标题「工具 {toolName} 请求越权执行」，standard 保持
///   「DSH 请求使用 {toolName}」；
/// - reason 用代码等宽字体（官方 detail 是 command 代码字体）；
/// - 只有「拒绝」「允许一次」两键（协议 decideApproval 只收 allow bool，
///   官方亦无「始终允许」第三键）。
class _ApprovalCard extends StatefulWidget {
  const _ApprovalCard({
    required this.approval,
    required this.colors,
    required this.onDecide,
  });

  final PendingApproval approval;
  final DsColors colors;
  final void Function(PendingApproval, bool) onDecide;

  @override
  State<_ApprovalCard> createState() => _ApprovalCardState();
}

class _ApprovalCardState extends State<_ApprovalCard> {
  /// 本地 answered 态：决定已提交（等待 resolved 摘表）期间按钮全禁用。
  bool _answered = false;

  @override
  Widget build(BuildContext context) {
    final approval = widget.approval;
    final c = widget.colors;
    final title = approval.risk == 'full-access'
        ? '工具 ${approval.toolName} 请求越权执行'
        : 'DSH 请求使用 ${approval.toolName}';
    final reason = approval.reason;
    return Container(
      margin: const EdgeInsets.fromLTRB(
        DsSpacing.screenPad,
        DsSpacing.blockGap,
        DsSpacing.contentPadRight,
        0,
      ),
      padding: const EdgeInsets.all(DsSpacing.codeBlockPad),
      decoration: BoxDecoration(
        color: c.settingsWarnBg,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: DsSpacing.liGap,
                height: DsSpacing.liGap,
                decoration: BoxDecoration(
                  color: c.settingsWarnFg,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: DsSpacing.chipIconGap),
              Text(
                '等待审批',
                style: DsTypography.caption.copyWith(color: c.settingsWarnFg),
              ),
            ],
          ),
          const SizedBox(height: DsSpacing.liGap),
          Row(
            children: [
              Icon(
                Icons.gavel,
                size: DsSpacing.processIconSize,
                color: c.settingsWarnFg,
              ),
              const SizedBox(width: DsSpacing.processIconGap),
              Expanded(
                child: Text(
                  title,
                  style: DsTypography.smallStrong.copyWith(
                    color: c.settingsWarnFg,
                  ),
                ),
              ),
            ],
          ),
          if (reason != null && reason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: DsSpacing.liGap),
              child: Text(
                reason,
                // 官方 detail 用代码等宽字体展示命令文本。
                style: DsTypography.codeBlockLabel.copyWith(
                  color: c.settingsWarnFg,
                ),
              ),
            ),
          // detail = 关联 tool/call 的命令预览（bridge redactApprovalText 截
          // 1200；官方 ApprovalFlow body：等宽代码字体 break-all）。与 reason
          // 同字体，超长命令靠 Flutter 默认按字符换行兜住。
          if (approval.detail != null)
            Padding(
              padding: const EdgeInsets.only(top: DsSpacing.liGap),
              child: Text(
                approval.detail!,
                style: DsTypography.codeBlockLabel.copyWith(
                  color: c.settingsWarnFg,
                ),
              ),
            ),
          SizedBox(
            height: DsSpacing.composerButtonSize,
            child: Row(
              children: [
                const Spacer(),
                TextButton(
                  onPressed: _answered
                      ? null
                      : () {
                          setState(() => _answered = true);
                          widget.onDecide(approval, false);
                        },
                  child: Text(
                    '拒绝',
                    style: DsTypography.small.copyWith(
                      color: _answered ? c.labelTertiary : c.danger,
                    ),
                  ),
                ),
                const SizedBox(width: DsSpacing.chipGap),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.link,
                    foregroundColor: c.onBrand,
                  ),
                  onPressed: _answered
                      ? null
                      : () {
                          setState(() => _answered = true);
                          widget.onDecide(approval, true);
                        },
                  child: const Text('允许一次'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------- 提问卡 ----------

class _QuestionCard extends StatefulWidget {
  const _QuestionCard({
    required this.question,
    required this.colors,
    required this.onAnswer,
  });

  final PendingQuestion question;
  final DsColors colors;
  final void Function(PendingQuestion, List<QuestionAnswerItem>) onAnswer;

  @override
  State<_QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<_QuestionCard> {
  /// 每题已选 label 集（key=question.id）。
  final Map<String, Set<String>> _selected = {};

  /// 自定义回答输入框（key=question.id）。
  final Map<String, TextEditingController> _custom = {};

  DsColors get c => widget.colors;

  @override
  void dispose() {
    for (final ctl in _custom.values) {
      ctl.dispose();
    }
    super.dispose();
  }

  /// 能否提交：每题都要有选择（选项或自定义文本）。
  bool get _canSubmit {
    for (final q in widget.question.questions) {
      final picked = _selected[q.id] ?? const {};
      final text = _custom[q.id]?.text.trim() ?? '';
      if (picked.isEmpty && text.isEmpty) return false;
    }
    return true;
  }

  void _submit() {
    final answers = <QuestionAnswerItem>[];
    for (final q in widget.question.questions) {
      final text = _custom[q.id]?.text.trim() ?? '';
      answers.add(
        QuestionAnswerItem(
          id: q.id,
          selected: (_selected[q.id] ?? const {}).toList(),
          custom: text.isEmpty ? null : text,
        ),
      );
    }
    widget.onAnswer(widget.question, answers);
  }

  @override
  Widget build(BuildContext context) {
    // 平铺在正文里（2026-11-28 用户要求「不要单独起一个卡片，直接放到正文里」）：
    // 不再套一块底色圆角卡片，只留正文页边距——左缘与上面那条消息对齐。
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DsSpacing.screenPad,
        DsSpacing.blockGap,
        DsSpacing.contentPadRight,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final q in widget.question.questions) _oneQuestion(q),
          const SizedBox(height: DsSpacing.liGap),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _canSubmit ? c.link : c.drawerGroupLabel,
                foregroundColor: c.onBrand,
              ),
              onPressed: _canSubmit ? _submit : null,
              child: const Text('提交'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _oneQuestion(UserQuestion q) {
    final picked = _selected.putIfAbsent(q.id, () => {});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (q.header != null && q.header!.isNotEmpty)
          Text(
            q.header!,
            style: DsTypography.caption.copyWith(color: c.drawerGroupLabel),
          ),
        Text(q.question, style: DsTypography.smallStrong),
        if (q.detail != null && q.detail!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.liGap),
            child: Text(
              q.detail!,
              style: DsTypography.caption.copyWith(color: c.labelSecondary),
            ),
          ),
        const SizedBox(height: DsSpacing.chipIconGap),
        if (q.options.isEmpty)
          _customField(q)
        else ...[
          // 一行一个选项、整行可点（2026-12-04 真机：FilterChip 的标签是单行、
          // 长标签被裁在字形中间，用户只看到半句）。整行铺满宽度后文字自动折行，
          // 选中态换底色 + 右侧对勾，宽度不吃字。
          for (final opt in q.options)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpacing.chipIconGap),
              child: _OptionRow(
                colors: c,
                option: opt,
                selected: picked.contains(opt.label),
                onTap: () => setState(() {
                  if (picked.contains(opt.label)) {
                    picked.remove(opt.label);
                  } else {
                    // 单选题新选一个时清掉旧的（bridge 每题独立 multiSelect）。
                    if (!q.multiSelect) picked.clear();
                    picked.add(opt.label);
                  }
                }),
              ),
            ),
          const SizedBox(height: DsSpacing.chipIconGap),
          _customField(q),
        ],
        const SizedBox(height: DsSpacing.blockGap),
      ],
    );
  }

  Widget _customField(UserQuestion q) {
    return TextField(
      controller: _custom.putIfAbsent(q.id, TextEditingController.new),
      // 软键盘弹出时留在键盘上方（卡片在聊天列表里，默认 20 容易被盖住）。
      scrollPadding: const EdgeInsets.only(top: 20, bottom: 120),
      style: DsTypography.small,
      decoration: const InputDecoration(
        isDense: true,
        hintText: '或输入自定义回答…',
        border: OutlineInputBorder(),
      ),
      onChanged: (_) => setState(() {}),
    );
  }
}

/// 提问卡的一个选项：整行圆角描边按钮，标签按可用宽度折行。
///
/// 不用 [FilterChip] 的原因写在 `_oneQuestion` 的注释里：chip 标签单行、
/// 放不下就裁字，而提问的选项常常是一整句话（官方 AskQuestion 的 label
/// 本来就是句子）。这里不设 maxLines，宁可把行撑高也不藏字。
class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.colors,
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final DsColors colors;
  final UserQuestionOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final radius = BorderRadius.circular(DsSpacing.settingsChipRadius);
    final desc = option.description;
    return Material(
      // 选中态只换底色，不换字重：文字长度不变，行高也不会跳。
      color: selected ? c.chipSelectedBg : c.bgLayer1,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: selected ? c.brand : c.borderL1),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsChipPadH,
            vertical: DsSpacing.settingsChipPadV,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      option.label,
                      style: DsTypography.small.copyWith(
                        color: selected ? c.chipSelectedFg : c.labelPrimary,
                      ),
                    ),
                    if (desc != null && desc.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          desc,
                          style: DsTypography.caption.copyWith(
                            color: c.labelTertiary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: DsSpacing.chipIconGap),
                Icon(Icons.check, size: 16, color: c.chipSelectedFg),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
