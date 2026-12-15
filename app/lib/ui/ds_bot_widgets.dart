/// DS Bot 团队页共享组件：状态徽章、卡片容器、空态、骨架屏、搜索栏，
/// 以及 Bot/群聊的排序与筛选纯逻辑（便于单测）。
///
/// 2026-12-16 观感重做：把散落在 ds_bot_page.dart 里的 ListTile+Divider
/// 收成一套对齐主聊天页的卡片语言，全部走 DsColors/DsTypography/DsSpacing
/// 与 design_tokens_layout.dart 的 dsBot* token，无裸色/裸字号。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';

/// Bot 卡片上的状态徽章：主 Bot / 置顶 / 等待 / 暂停 / 只读。
enum DsBotBadgeKind { main, pinned, waiting, paused, readOnly }

/// 徽章文案与配色（纯函数，单测直接断言）。
({String label, Color Function(DsColors) color}) dsBotBadgeStyle(
  DsBotBadgeKind kind,
) =>
    switch (kind) {
      DsBotBadgeKind.main => (
          label: L10n.tr('ds-bot.s88'),
          color: (c) => c.brand,
        ),
      DsBotBadgeKind.pinned => (
          label: L10n.tr('ds-bot.s89'),
          color: (c) => c.brand,
        ),
      DsBotBadgeKind.waiting => (
          label: L10n.tr('ds-bot.s90'),
          color: (c) => c.chatStatusWarn,
        ),
      DsBotBadgeKind.paused => (
          label: L10n.tr('ds-bot.s91'),
          color: (c) => c.chatStatusWarn,
        ),
      DsBotBadgeKind.readOnly => (
          label: L10n.tr('ds-bot.s92'),
          color: (c) => c.labelTertiary,
        ),
    };

/// 单个状态徽章。
class DsBotBadge extends StatelessWidget {
  const DsBotBadge({
    super.key,
    required this.kind,
    required this.colors,
  });

  final DsBotBadgeKind kind;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final style = dsBotBadgeStyle(kind);
    final color = style.color(c);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.dsBotBadgePadH,
        vertical: DsSpacing.dsBotBadgePadV,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: c.dark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(DsSpacing.dsBotBadgeRadius),
      ),
      child: Text(
        style.label,
        style: DsTypography.caption.copyWith(color: color),
      ),
    );
  }
}

/// Bot/房间列表卡：头像 + 标题 + 徽章行 + 副信息 + 尾部操作 + 点击进会话。
class DsBotListCard extends StatelessWidget {
  const DsBotListCard({
    super.key,
    required this.colors,
    required this.avatar,
    required this.title,
    required this.badges,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  final DsColors colors;
  final Widget avatar;
  final String title;
  final List<DsBotBadgeKind> badges;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Material(
      color: c.bgLayer1,
      borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
      child: InkWell(
        borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.dsBotCardPadH,
            vertical: DsSpacing.dsBotCardPadV,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
            border: Border.all(color: c.borderL2, width: 1),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              avatar,
              const SizedBox(width: DsSpacing.settingsIconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.baseStrong.copyWith(
                        color: c.labelPrimary,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: DsSpacing.liGap / 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style:
                            DsTypography.small.copyWith(color: c.labelSecondary),
                      ),
                    ],
                    if (badges.isNotEmpty) ...[
                      const SizedBox(height: DsSpacing.liGap),
                      Wrap(
                        spacing: DsSpacing.chipGap / 2,
                        runSpacing: DsSpacing.liGap / 2,
                        children: [
                          for (final kind in badges)
                            DsBotBadge(kind: kind, colors: c),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: DsSpacing.chipGap / 2),
                trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 空态占位：图标 + 主文案 + 副文案（可选操作）。
class DsBotEmptyView extends StatelessWidget {
  const DsBotEmptyView({
    super.key,
    required this.colors,
    required this.icon,
    required this.title,
    this.hint,
    this.action,
  });

  final DsColors colors;
  final IconData icon;
  final String title;
  final String? hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.screenPad * 2,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: c.labelTertiary),
            const SizedBox(height: DsSpacing.settingsCategoryBodyGap),
            Text(
              title,
              textAlign: TextAlign.center,
              style: DsTypography.baseStrong.copyWith(color: c.labelSecondary),
            ),
            if (hint != null) ...[
              const SizedBox(height: DsSpacing.liGap),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: DsTypography.small.copyWith(color: c.labelTertiary),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: DsSpacing.settingsSectionGap),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// 加载骨架屏：若干条灰底圆角块 + 轻微呼吸动画，替代转圈。
class DsBotSkeleton extends StatefulWidget {
  const DsBotSkeleton({super.key, required this.colors});

  final DsColors colors;

  @override
  State<DsBotSkeleton> createState() => _DsBotSkeletonState();
}

class _DsBotSkeletonState extends State<DsBotSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 0.9).animate(_controller),
      child: ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: DsSpacing.screenPad),
        itemCount: DsSpacing.dsBotSkeletonRows,
        separatorBuilder: (_, _) =>
            const SizedBox(height: DsSpacing.dsBotCardGap),
        itemBuilder: (context, index) => Container(
          margin: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.dsBotCardPadH,
            vertical: DsSpacing.dsBotCardPadV,
          ),
          decoration: BoxDecoration(
            color: c.bgLayer1,
            borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
            border: Border.all(color: c.borderL1),
          ),
          child: Row(
            children: [
              Container(
                width: DsSpacing.dsBotAvatarSize,
                height: DsSpacing.dsBotAvatarSize,
                decoration: BoxDecoration(
                  color: c.borderL2,
                  borderRadius: BorderRadius.circular(
                    DsSpacing.dsBotCardRadius,
                  ),
                ),
              ),
              const SizedBox(width: DsSpacing.settingsIconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 12,
                      width: 120,
                      color: c.borderL2,
                    ),
                    const SizedBox(height: DsSpacing.liGap),
                    Container(height: 10, color: c.borderL1),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 搜索栏：圆角输入框 + 清除键。
class DsBotSearchBar extends StatelessWidget {
  const DsBotSearchBar({
    super.key,
    required this.colors,
    required this.controller,
    required this.hint,
    this.onChanged,
  });

  final DsColors colors;
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.screenPad,
        vertical: DsSpacing.liGap,
      ),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        style: DsTypography.small.copyWith(color: c.labelPrimary),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: DsTypography.small.copyWith(color: c.labelTertiary),
          prefixIcon: Icon(Icons.search, size: DsSpacing.menuIconSize, color: c.labelTertiary),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    icon: Icon(Icons.close, size: DsSpacing.chipIconSize, color: c.labelTertiary),
                    onPressed: () => controller.clear(),
                  ),
          ),
          filled: true,
          fillColor: c.bgLayer1,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.dsBotCardPadH,
            vertical: DsSpacing.settingsCardPadV,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
            borderSide: BorderSide(color: c.borderL2),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
            borderSide: BorderSide(color: c.borderL2),
          ),
        ),
      ),
    );
  }
}

/// Bot 排序方式（纯枚举，便于单测与持久化）。
enum DsBotSort { defaultOrder, name, recent }

/// 按查询词过滤 Bot（命中名称/角色/模型，大小写不敏感）。
List<DsBotInfo> filterBots(List<DsBotInfo> bots, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return bots;
  return bots
      .where(
        (b) =>
            b.name.toLowerCase().contains(q) ||
            b.role.toLowerCase().contains(q) ||
            b.model.toLowerCase().contains(q),
      )
      .toList(growable: false);
}

/// 按查询词过滤群聊（命中名称/成员名/模式）。
List<DsBotRoomInfo> filterRooms(
  List<DsBotRoomInfo> rooms,
  String query, {
  Map<String, String> botNames = const {},
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return rooms;
  return rooms
      .where(
        (r) =>
            r.name.toLowerCase().contains(q) ||
            r.mode.toLowerCase().contains(q) ||
            r.members.any(
              (id) => (botNames[id] ?? id).toLowerCase().contains(q),
            ),
      )
      .toList(growable: false);
}

/// Bot 排序：默认（服务端顺序）/ 名称 / 置顶与主 Bot 优先。
List<DsBotInfo> sortBots(
  List<DsBotInfo> bots,
  DsBotSort sort, {
  required String mainBotId,
}) {
  final out = List<DsBotInfo>.from(bots);
  switch (sort) {
    case DsBotSort.defaultOrder:
      // 主 Bot/置顶沉顶，其余保持服务端顺序。
      out.sort((a, b) {
        final ap = a.id == mainBotId || a.raw['pinned'] == true;
        final bp = b.id == mainBotId || b.raw['pinned'] == true;
        if (ap != bp) return ap ? -1 : 1;
        return 0;
      });
    case DsBotSort.name:
      out.sort((a, b) => a.name.compareTo(b.name));
    case DsBotSort.recent:
      // 有会话的在前（服务端已按最近活动排，这里只做稳定分组）。
      out.sort((a, b) {
        if (a.hasSession != b.hasSession) return a.hasSession ? -1 : 1;
        return 0;
      });
  }
  return out;
}
