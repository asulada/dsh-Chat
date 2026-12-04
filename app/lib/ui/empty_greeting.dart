/// 空态问候块（从 chat_page.dart 拆出，避免页面文件越过 AGENTS §7 的 500 行线）：
/// 品牌标 + 问候语 + 工作目录 chip + 建议卡 + 技巧行。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import 'brand_mark.dart';
import 'chat_state.dart';
import 'empty_suggestions.dart';
import 'session_location_sheet.dart';

class EmptyGreeting extends StatelessWidget {
  const EmptyGreeting({
    super.key,
    required this.colors,
    required this.state,
    required this.onPickSuggestion,
  });

  final DsColors colors;
  final ChatState state;

  /// 点了建议卡：把 prompt 填进输入框（不直接发）。
  final ValueChanged<String> onPickSuggestion;

  @override
  Widget build(BuildContext context) {
    final loc = state.pendingLocation;
    // 软键盘弹起时可用高度会骤减（鸿蒙上键盘占下半屏），固定高度的空态列
    // 会直接溢出（黄黑斜纹 + "BOTTOM OVERFLOWED BY ..."）。改成「可滚动 +
    // 空间够时才居中」：高度不足时内容顶对齐并允许上下滑。
    return LayoutBuilder(
      builder: (context, constraints) {
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          DsBrandMark(
            color: colors.brandMark,
            bellyColor: colors.bgBase,
            width: DsSpacing.brandMarkWidth,
            height: DsSpacing.brandMarkHeight,
          ),
          const SizedBox(height: DsSpacing.brandMarkGap),
          Text(
            '嗨！今天想聊些什么？',
            style: DsTypography.greeting.copyWith(color: colors.labelPrimary),
          ),
          // 工作目录（2026-12-01 用户口径：**必选**，不再有「手机会话」默认
          // 落点）：新建对话默认沿用当前会话的目录（2026-12-04 起，见
          // ChatState.newChat 的 inheritedLocation）；只有连当前会话都拿不到
          // （首次进入 / 会话不在列表里）才落回「未选择（必选）」要手选。
          // 本组件只在空态显示。
          const SizedBox(height: DsSpacing.liGap),
          InkWell(
            onTap: () => showSessionLocationSheet(context, state, colors),
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: colors.bgLayer1,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: loc == null ? colors.brand : colors.inputBorder,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.folder, size: 15, color: colors.brand),
                  const SizedBox(width: 8),
                  Text(
                    '工作目录：${loc == null ? '未选择（必选）' : loc.label}',
                    style: DsTypography.small.copyWith(
                      color: loc == null
                          ? colors.labelSecondary
                          : colors.labelPrimary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.expand_more,
                    size: 15,
                    color: colors.labelTertiary,
                  ),
                ],
              ),
            ),
          ),
          // 建议卡与技巧行（dsh-go empty_actions 移植）：左右留出页面边距，
          // 桌面宽度下再限宽，两列不会被拉长也不会贴边。
          const SizedBox(height: DsSpacing.suggestionsGap),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.screenPad,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: DsSpacing.suggestionsMaxWidth,
              ),
              child: SuggestionCards(
                colors: colors,
                onPick: onPickSuggestion,
              ),
            ),
          ),
          const SizedBox(height: DsSpacing.emptyTipGap),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.screenPad,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: DsSpacing.suggestionsMaxWidth,
              ),
              child: EmptyTip(colors: colors),
            ),
          ),
          ],
        );
        // 高度够 → 垂直居中；高度不够（键盘弹起）→ 顶对齐并允许上下滑。
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(child: content),
          ),
        );
      },
    );
  }
}
