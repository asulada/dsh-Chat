  /// DS Bot 聊天气泡（2026-12-16 观感重做，从 ds_bot_chat_page.dart 拆出守 §7）。
/// 事件居中胶囊 / 用户右气泡带时间 / Bot 左气泡带头像+名字+尖角，宽度按列宽比例。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/tokens.dart';
import 'ds_bot_avatar.dart';
import 'md_view.dart';
import 'message_time.dart';

Widget dsBotBubble(
  BuildContext context,
  DsColors c,
  DsBotChatItem item, {
  required String title,
  required DsBotClient client,
}) {
    // 系统/分隔事件：居中胶囊，弱化处理（对齐主聊天页的事件行观感）。
    if (item.isEvent) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpacing.blockGap / 2),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.dsBotCardPadH,
              vertical: DsSpacing.dsBotBadgePadV,
            ),
            decoration: BoxDecoration(
              color: c.bgOverlay,
              borderRadius: BorderRadius.circular(DsSpacing.chipRadius),
            ),
            child: Text(
              item.text.isNotEmpty ? item.text : item.event,
              textAlign: TextAlign.center,
              style: DsTypography.caption.copyWith(color: c.labelSecondary),
            ),
          ),
        ),
      );
    }

    final maxW = MediaQuery.sizeOf(context).width *
        DsSpacing.dsBotBubbleMaxWidthFrac;
    final time = item.time;

    if (item.isUser) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpacing.liGap / 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxW),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: DsSpacing.dsBotCardPadH,
                  vertical: DsSpacing.settingsCardPadV,
                ),
                decoration: BoxDecoration(
                  color: c.userBubble,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(DsSpacing.dsBotBubbleRadius),
                    topRight: Radius.circular(DsSpacing.dsBotBubbleRadius),
                    bottomLeft: Radius.circular(DsSpacing.dsBotBubbleRadius),
                    bottomRight: Radius.circular(DsSpacing.dsBotBadgeRadius),
                  ),
                ),
                child: SelectableText(
                  item.text,
                  style: DsTypography.base.copyWith(color: c.userBubbleText),
                ),
              ),
            ),
            if (time != null) _dsBotTimeLine(c, time),
          ],
        ),
      );
    }

    // Bot / 群成员：头像 + 名字 + 气泡（带尖角）+ 时间。
    // 身份色：每个 bot 按自身 color 给名字与气泡描边着色（对齐官方群聊），
    // 用户气泡仍走 userBubble，人 vs bot 一眼可分。
    final ink = item.color.isNotEmpty ? c.inkOf(item.color) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.liGap / 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DsBotAvatar(
            colors: c,
            name: item.name.isNotEmpty ? item.name : title,
            avatar: null,
            client: client,
            botId: item.botId.isNotEmpty ? item.botId : null,
            radius: DsSpacing.chipRadius,
            color: item.color,
          ),
          const SizedBox(width: DsSpacing.settingsIconGap - 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (item.name.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: DsSpacing.liGap / 2,
                    ),
                    child: Text(
                      item.name,
                      style: DsTypography.smallStrong.copyWith(
                        color: ink ?? c.labelSecondary,
                      ),
                    ),
                  ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxW),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: DsSpacing.dsBotCardPadH,
                      vertical: DsSpacing.settingsCardPadV,
                    ),
                    decoration: BoxDecoration(
                      color: c.bgLayer1,
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(DsSpacing.dsBotBadgeRadius),
                        topRight: Radius.circular(DsSpacing.dsBotBubbleRadius),
                        bottomLeft: Radius.circular(DsSpacing.dsBotBubbleRadius),
                        bottomRight: Radius.circular(DsSpacing.dsBotBubbleRadius),
                      ),
                      border: Border.all(
                        color: ink != null
                            ? ink.withValues(alpha: c.dark ? 0.42 : 0.30)
                            : c.borderL2,
                      ),
                    ),
                    child: item.text.contains(RegExp(r'[#*`>\-\[\]()]'))
                        ? DsMarkdownView(text: item.text, colors: c, small: true)
                        : SelectableText(
                            item.text,
                            style:
                                DsTypography.base.copyWith(color: c.labelPrimary),
                          ),
                  ),
                ),
                if (time != null) _dsBotTimeLine(c, time),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dsBotTimeLine(DsColors c, int time) => Padding(
        padding: const EdgeInsets.only(top: DsSpacing.messageTimeGap / 2),
        child: Text(
          messageTimeLabel(time),
          style: DsTypography.caption.copyWith(color: c.labelTertiary),
        ),
      );

