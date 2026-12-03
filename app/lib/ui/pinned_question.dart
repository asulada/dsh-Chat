// 钉住的本轮提问卡（2026-12-03 用户要求）：
// 「当用户的消息因为往上拉看不见了以后，就在最上方增加一个小字体卡片，
//   显示模型回答的用户消息内容，多了就隐藏后面的用户消息内容，
//   点击可以展开用户的消息内容，可以进行完整的查看。」
//
// 显隐由会话列表量出来（chat_list.dart 的 _syncQuestionPin + scroll_follow 的
// isBlockOffscreen），这里只画卡片本身：折叠态单行省略，展开态整段（超过限高
// 就在卡片内部滚，别把正文整片盖住）。

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import 'chat_directory.dart';

/// 折叠态最多留多少字符：单行省略稿也只可能显示一行的量，多留一点给宽屏。
const int _kPinPreviewMax = 160;

/// 正文顶部的「本轮提问」卡片。
class PinnedQuestionCard extends StatelessWidget {
  const PinnedQuestionCard({
    super.key,
    required this.text,
    required this.colors,
    required this.expanded,
    required this.onToggle,
    this.images = 0,
    this.maxExpandedHeight = 0,
  });

  /// 提问原文（可以是空串：纯图消息靠 [images] 表达）。
  final String text;

  /// 附带的图片张数（折叠态用「［图片 ×N］」占位）。
  final int images;

  final DsColors colors;

  /// 展开态：显示整段提问。
  final bool expanded;

  /// 点卡片：在展开/收起之间切换（状态归会话列表所有）。
  final VoidCallback onToggle;

  /// 展开态的限高；<= 0 表示不限制（视口很矮时的兜底）。
  final double maxExpandedHeight;

  @override
  Widget build(BuildContext context) {
    final body = expanded
        ? _fullText()
        : chatDirectorySummary(
            text: text,
            images: images,
            max: _kPinPreviewMax,
          );
    final label = Text(
      body,
      // 12 号小字压在正文上，用 `labelTertiary` 会淡到读不清这条到底写了什么；
      // 折叠/展开同一个 `labelSecondary`，靠行数与箭头区分状态就够了。
      style: DsTypography.caption.copyWith(
        color: colors.labelSecondary,
        height: 18 / 12,
      ),
      maxLines: expanded ? null : 1,
      overflow: expanded ? null : TextOverflow.ellipsis,
    );
    final content = expanded && maxExpandedHeight > 0
        ? LayoutBuilder(
            builder: (context, constraints) {
              // 只有真装不下才让它滚（2026-12-03 用户反馈：短提问也套一层可滚
              // 的容器，拖一下会有回弹/滚动条，「看着像下面还有」）。先量一遍：
              // 装得下就是一段普通文字，拖不动、也不出现任何滚动痕迹。
              final painter = TextPainter(
                text: TextSpan(text: body, style: label.style),
                textDirection: Directionality.of(context),
              )..layout(maxWidth: constraints.maxWidth);
              final overflows = painter.height > maxExpandedHeight + 0.5;
              if (!overflows) return label;
              // 底部渐隐只占最后 [pinFadeHeight] 一条，且内容末尾留出同样的高度：
              // 滚到底时末行停在渐隐带上方，不会被淡化盖住（2026-12-03 用户反馈
              // 「最后一行文字处在淡化效果上」）。也正因为有留白，才敢只在真
              // 装不下时出现——装得下的提问走上面那条 return，什么都不加。
              return ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxExpandedHeight),
                child: Stack(
                  children: [
                    ScrollConfiguration(
                      // 限高内滚不带滚动条：一条 12 号字的短条，条子比正文还显眼。
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        child: Padding(
                          padding: const EdgeInsets.only(
                            bottom: DsSpacing.pinFadeHeight,
                          ),
                          child: label,
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: DsSpacing.pinFadeHeight,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                colors.inputFill.withValues(alpha: 0),
                                colors.inputFill,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          )
        : label;

    final radius = BorderRadius.circular(DsSpacing.questionPinRadius);
    return Semantics(
      container: true,
      button: true,
      label: expanded ? '本轮提问，点一下收起' : '本轮提问，点一下看全文',
      child: Container(
        // 描边与阴影挂在外层 Container 上；纯色面交给里面的 Material，
        // 这样 InkWell 的水波才画得出来（Ink 的 decoration 在别处实测不落笔）。
        decoration: BoxDecoration(
          // 浮在正文上的面：底色用 `inputFill`（和指令面板/补全浮层同一档），
          // 再加同一枚阴影——卡片压着正文滚过去，必须有不透明面 + 一点
          // 抬升感，否则下面的文字看着像被裁断了。
          borderRadius: radius,
          border: Border.all(color: colors.borderL2),
          boxShadow: [
            BoxShadow(
              color: colors.shadow,
              blurRadius: 12,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          color: colors.inputFill,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.questionPinPadH,
                vertical: DsSpacing.questionPinPadV,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: content),
                  const SizedBox(width: DsSpacing.actionIconGap),
                  // 右端箭头是「可点」的唯一提示：卡里不另放引号/箭头图标，
                  // 把宽度全留给提问本身（手机上一行读得下的字越多越好）。
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: DsSpacing.actionIconSize,
                    color: colors.labelTertiary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 展开态的完整提问。纯图消息没有文字，就用张数占位。
  String _fullText() {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return images > 0 ? '［图片 ×$images］' : '（空消息）';
    }
    return images > 0 ? '$trimmed\n［图片 ×$images］' : trimmed;
  }
}
