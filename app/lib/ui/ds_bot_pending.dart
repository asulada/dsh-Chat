/// DS Bot 团队的「待处理」列表：审批与提问/提问卡片。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';

class DsBotPendingList extends StatelessWidget {
  const DsBotPendingList({
    super.key,
    required this.colors,
    required this.state,
    required this.writable,
    required this.onWrite,
    required this.onRefresh,
  });

  final DsColors colors;
  final DsBotState state;
  final bool writable;
  final void Function(String endpoint, Map<String, dynamic> payload) onWrite;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final items = state.pending;
    if (items.isEmpty) {
      return Center(
        child: Text(
          L10n.tr('ds-bot.s12'),
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, index) => _card(c, items[index]),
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
            Wrap(spacing: 8, children: _actions(card)),
          ],
        ],
      ),
    );
  }

  List<Widget> _actions(DsBotPendingCard card) {
    if (card.kind == 'approval') {
      return <Widget>[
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
      ];
    }
    return <Widget>[
      OutlinedButton(
        onPressed: () => onWrite(
          card.kind == 'question' ? 'dismiss-question' : 'dismiss-view',
          <String, dynamic>{'sessionId': card.sessionId},
        ),
        child: Text(L10n.tr('ds-bot.s30')),
      ),
    ];
  }
}
