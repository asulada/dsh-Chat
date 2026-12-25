/// 每一轮正文底部的 token 用量脚注：「本轮 N tokens」。
///
/// 只在轮收尾后出现（判定见 chat_rows.dart 的轮尾逻辑），每轮各一条；
/// 点一下打开统计 Sheet，复用 showChatStatsSheet。
library;

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../design/tokens.dart';
import 'stats_sheet.dart' show formatTokenCount;

class TokenUsageFooter extends StatelessWidget {
  const TokenUsageFooter({
    super.key,
    required this.turnTokens,
    required this.colors,
    this.onTap,
  });

  final int? turnTokens;
  final DsColors colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = turnTokens;
    if (tokens == null || tokens <= 0) return const SizedBox.shrink();
    final label = L10n.tr('chatrender.s197', {
      'tokens': formatTokenCount(tokens),
    });
    final body = Padding(
      padding: const EdgeInsets.symmetric(
        vertical: DsSpacing.nestedListGap,
        horizontal: DsSpacing.nestedListGap,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.data_usage,
            size: DsSpacing.actionIconSize,
            color: colors.labelTertiary,
          ),
          const SizedBox(width: DsSpacing.processIconGap),
          Flexible(
            child: Text(
              label,
              style: DsTypography.caption.copyWith(
                color: colors.labelSecondary,
              ),
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: DsSpacing.nestedListGap),
            Icon(
              Icons.chevron_right,
              size: DsSpacing.actionIconSize,
              color: colors.labelTertiary,
            ),
          ],
        ],
      ),
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: Tooltip(
        message: L10n.tr('chatrender.s199'),
        child: onTap == null
            ? body
            : InkWell(
                borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
                onTap: onTap,
                child: body,
              ),
      ),
    );
  }
}
