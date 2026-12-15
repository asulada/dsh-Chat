/// DS Bot 团队的「待处理」列表：审批 / 提问 / 视图卡片。
///
/// 三类卡都能作答/处理（桥写端点 `approval-answer` / `answer-question` /
/// `view-reply`），忽略走 `dismiss-question` / `dismiss-view`。视图卡的
/// 复杂蓝图渲染需要宿主视图协议，这里先提供通用「确认 / 提交」回复以覆盖
/// 最常见的 confirm / submit 动作，未知蓝图按文本展示并提供忽略。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'ds_bot_pending_groups.dart';
import 'ds_bot_work_panel.dart';

class DsBotPendingList extends StatelessWidget {
  const DsBotPendingList({
    super.key,
    required this.colors,
    required this.state,
    required this.client,
    required this.writable,
    required this.onWrite,
    required this.onRefresh,
  });

  final DsColors colors;
  final DsBotState state;
  final DsBotClient client;
  final bool writable;
  final void Function(String endpoint, Map<String, dynamic> payload) onWrite;
  final Future<void> Function() onRefresh;

  /// 构建分组后的扁平行列表：分组头 + 条目。空组按官方做法不渲染。
  List<({DsBotPendingSection? section, DsBotPendingEntry? entry})> _rows() {
    final rows = <({DsBotPendingSection? section, DsBotPendingEntry? entry})>[];
    for (final section in groupDsBotPending(state)) {
      if (section.entries.isEmpty) continue;
      rows.add((section: section, entry: null));
      for (final entry in section.entries) {
        rows.add((section: null, entry: entry));
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final rows = _rows();
    if (rows.isEmpty) {
      return Center(
        child: Text(
          L10n.tr('ds-bot.s12'),
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: rows.length,
        itemBuilder: (_, index) {
          final row = rows[index];
          if (row.section != null) return _sectionHeader(c, row.section!);
          final entry = row.entry!;
          return Padding(
            padding: const EdgeInsets.only(bottom: DsSpacing.dsBotCardGap),
            child: entry.isCard
                ? _card(c, entry.card!)
                : _workCard(c, entry, context),
          );
        },
      ),
    );
  }

  /// 分组头：语义色点 + 标题 + 剩余计数（对齐官方 NeedsYou 的 sectionHead）。
  Widget _sectionHeader(DsColors c, DsBotPendingSection section) {
    final (label, color) = switch (section.group) {
      DsBotPendingGroup.decide => (
          L10n.tr('ds-bot.s116'),
          c.chatStatusWarn,
        ),
      DsBotPendingGroup.fix => (L10n.tr('ds-bot.s117'), c.danger),
      DsBotPendingGroup.suggest => (
          L10n.tr('ds-bot.s118'),
          c.labelTertiary,
        ),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, DsSpacing.settingsSectionGap, 2, 8),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: DsTypography.smallStrong.copyWith(color: c.labelSecondary),
          ),
          const SizedBox(width: 6),
          Text(
            '${section.entries.length}',
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
        ],
      ),
    );
  }

  /// 需要修复的暂停项：摘要 + 「去处理」跳已有工作面板（不动协议）。
  Widget _workCard(DsColors c, DsBotPendingEntry entry, BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgLayer1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.borderL1),
      ),
      child: Row(
        children: [
          Icon(Icons.pause_circle_outline, size: 20, color: c.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.title,
                  style: DsTypography.smallStrong.copyWith(
                    color: c.labelPrimary,
                  ),
                ),
                if (entry.detail.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    entry.detail,
                    style: DsTypography.caption.copyWith(
                      color: c.labelTertiary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          TextButton(
            onPressed: () => showDsBotWorkPanel(
              context,
              colors: c,
              state: state,
              client: client,
              onWrite: onWrite,
              onRefresh: onRefresh,
            ),
            child: Text(L10n.tr('ds-bot.s120')),
          ),
        ],
      ),
    );
  }

  Widget _card(DsColors c, DsBotPendingCard card) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgLayer1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.borderL1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            card.title,
            style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
          ),
          if (card.detail.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              card.detail,
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
          ],
          if (writable) ...<Widget>[
            const SizedBox(height: 8),
            switch (card.kind) {
              'approval' => _approvalActions(card),
              'question' => _QuestionCard(
                card: card,
                colors: c,
                onWrite: onWrite,
              ),
              'view' => _viewActions(card),
              _ => const SizedBox.shrink(),
            },
          ],
        ],
      ),
    );
  }

  Widget _approvalActions(DsBotPendingCard card) {
    return Wrap(spacing: 8, children: <Widget>[
      OutlinedButton(
        onPressed: () => onWrite(
          'approval-answer',
          <String, dynamic>{'id': card.id, 'choice': 'reject'},
        ),
        child: Text(L10n.tr('ds-bot.s29')),
      ),
      FilledButton(
        onPressed: () => onWrite(
          'approval-answer',
          <String, dynamic>{'id': card.id, 'choice': 'allow'},
        ),
        child: Text(L10n.tr('ds-bot.s28')),
      ),
    ]);
  }

  Widget _viewActions(DsBotPendingCard card) {
    // 视图卡的动作是蓝图里「交互组件」的 id（confirm / submit / options / form），
    // 从 card.raw['view'] 里有界深度提取真实 action，而不是写死 'confirm'——
    // 后者对非 confirm 蓝图一律失败。这里只取 action id + 标签，不渲染蓝图
    // 控件（宿主不解释模型返回的 HTML/JS，安全；完整蓝图渲染属无契约范围，见报告表 B8）。
    final view = card.raw['view'];
    var actions = _viewActionsOf(view);
    if (actions.isEmpty) {
      actions = <_ViewAction>[const _ViewAction('confirm', 'confirm', '')];
    }
    final inputs = _collectViewInputs(view);
    return Wrap(spacing: 8, children: <Widget>[
      OutlinedButton(
        onPressed: () => onWrite('dismiss-view', <String, dynamic>{
          'sessionId': card.sessionId,
        }),
        child: Text(L10n.tr('ds-bot.s30')),
      ),
      for (final action in actions)
        FilledButton(
          onPressed: () => onWrite('view-reply', <String, dynamic>{
            'sessionId': card.sessionId,
            'viewId': card.id,
            'action': action.id,
            'values': <String, dynamic>{
              if (action.type == 'confirm') 'confirmed': true,
              ...inputs,
            },
          }),
          child: Text(action.label.isNotEmpty
              ? action.label
              : L10n.tr('ds-bot.s17')),
        ),
    ]);
  }

  /// 有界遍历蓝图，收集交互组件（confirm/submit/options/form）的 id 与标签。
  /// 空蓝图给一个 confirm 兜底，保证未知卡片也能作答。
  List<_ViewAction> _viewActionsOf(Object? node, [int depth = 0]) {
    final out = <_ViewAction>[];
    if (depth > 16) return out;
    if (node is Map) {
      final type = node['type'];
      final id = node['id'];
      const interactive = <String>{'confirm', 'submit', 'options', 'form'};
      if (type is String && interactive.contains(type) && id is String && id.isNotEmpty) {
        final label = _firstString(node['confirmLabel'], node['submitLabel'], node['label']);
        out.add(_ViewAction(id, type, label));
      }
      for (final child in node.values) {
        if (identical(child, node)) continue;
        out.addAll(_viewActionsOf(child, depth + 1));
      }
    } else if (node is List) {
      for (final item in node) {
        out.addAll(_viewActionsOf(item, depth + 1));
      }
    }
    return out;
  }

  String _firstString(Object? a, Object? b, Object? c) {
    for (final v in <Object?>[a, b, c]) {
      if (v is String && v.isNotEmpty) return v;
    }
    return '';
  }

  /// 从视图蓝图里递归收集 `{id, value}` 输入控件当前值（有界深度，防恶意结构）。
  Map<String, dynamic> _collectViewInputs(Object? node, [int depth = 0]) {
    final out = <String, dynamic>{};
    if (depth > 16 || node is! Map) return out;
    final id = node['id'];
    final value = node['value'];
    if (id is String && id.isNotEmpty && value != null) out[id] = value;
    for (final child in node.values) {
      if (child is Map) out.addAll(_collectViewInputs(child, depth + 1));
      if (child is List) {
        for (final item in child) {
          if (item is Map) out.addAll(_collectViewInputs(item, depth + 1));
        }
      }
    }
    return out;
  }
}

/// 视图卡蓝图里的一个交互动作（组件的 id 即 view-reply 的 action）。
class _ViewAction {
  const _ViewAction(this.id, this.type, this.label);
  final String id;
  final String type;
  final String label;
}

/// 提问卡：单选选项即时作答；多选/自定义输入需点「提交回答」。
class _QuestionCard extends StatefulWidget {
  const _QuestionCard({
    required this.card,
    required this.colors,
    required this.onWrite,
  });

  final DsBotPendingCard card;
  final DsColors colors;
  final void Function(String endpoint, Map<String, dynamic> payload) onWrite;

  @override
  State<_QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<_QuestionCard> {
  final _custom = TextEditingController();
  final _selected = <String>{};

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  void _answer({List<String>? selected, String? custom}) {
    final answer = <String, dynamic>{
      'selected': selected ?? _selected.toList(),
      if (custom != null && custom.trim().isNotEmpty) 'custom': custom.trim(),
    };
    widget.onWrite('answer-question', <String, dynamic>{
      'sessionId': widget.card.sessionId,
      'questionId': widget.card.id,
      'answer': answer,
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final card = widget.card;
    final options = card.options;
    final multi = card.multiSelect;
    final needsSubmit = multi || card.allowCustom;
    final prompt = card.questionText.isNotEmpty
        ? card.questionText
        : L10n.tr('ds-bot.s54');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 4),
        Text(prompt, style: DsTypography.small.copyWith(color: c.labelPrimary)),
        if (card.detailText.isNotEmpty) ...<Widget>[
          const SizedBox(height: 2),
          Text(card.detailText,
              style: DsTypography.small.copyWith(color: c.labelSecondary)),
        ],
        if (options.isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          for (final option in options)
            _option(c, option['label'] as String, option['description'] as String, multi),
        ],
        if (needsSubmit) ...<Widget>[
          const SizedBox(height: 8),
          TextField(
            controller: _custom,
            minLines: 1,
            maxLines: 3,
            style: DsTypography.small.copyWith(color: c.labelPrimary),
            decoration: InputDecoration(
              hintText: L10n.tr('ds-bot.s55'),
              hintStyle: DsTypography.small.copyWith(color: c.inputHintText),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
          const SizedBox(height: 6),
          FilledButton(
            onPressed: () => _answer(custom: _custom.text),
            child: Text(L10n.tr('ds-bot.s57')),
          ),
        ],
        const SizedBox(height: 6),
        OutlinedButton(
          onPressed: () => widget.onWrite('dismiss-question', <String, dynamic>{
            'sessionId': card.sessionId,
          }),
          child: Text(L10n.tr('ds-bot.s30')),
        ),
      ],
    );
  }

  Widget _option(DsColors c, String label, String description, bool multi) {
    final checked = _selected.contains(label);
    return InkWell(
      onTap: () {
        if (multi) {
          setState(() {
            if (checked) {
              _selected.remove(label);
            } else {
              _selected.add(label);
            }
          });
        } else {
          _answer(selected: <String>[label]);
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              checked ? Icons.check_box : Icons.check_box_outline_blank,
              size: 18,
              color: c.brand,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(label,
                      style: DsTypography.small.copyWith(color: c.labelPrimary)),
                  if (description.isNotEmpty)
                    Text(description,
                        style: DsTypography.small
                            .copyWith(color: c.labelSecondary)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
