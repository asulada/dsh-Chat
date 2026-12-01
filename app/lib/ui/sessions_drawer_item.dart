/// 抽屉里的一行会话（从 sessions_drawer.dart 拆出，宪法 §7 控行数）。
///
/// 默认是单行条目；带 [SessionsDrawerItem.subtitle] 时下面加一行注脚（正文命中
/// 片段）。这一件被抽屉本体与「对话内容」一节共用。
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../bridge/models.dart';
import '../design/tokens.dart';

class SessionsDrawerItem extends StatelessWidget {
  const SessionsDrawerItem({
    super.key,
    required this.session,
    required this.selected,
    this.badge,
    this.running = false,
    this.unread = false,
    this.subtitle,
    required this.colors,
    this.onTap,
    this.onLongPress,
  });

  final DshSession session;
  final bool selected;

  /// 行尾状态小字（null = 不显示）。
  final String? badge;

  /// 这一条正在跑（行尾画一颗旋转环）。
  ///
  /// 优先级 badge > running > unread，与 host-go `session_tile` 的
  /// pending > running > unread 同序。
  final bool running;

  /// 这一条有未读消息（行尾一颗静态圆点）。
  ///
  /// 2026-12-01 拆开两个状态：进行中用会转的环、已结束但未读才用圆点——
  /// 在此之前两个状态都是一颗 7dp 蓝点，用户在手机上分不出来。
  final bool unread;

  /// 第二行（正文命中片段）。null = 单行条目（默认形态）。
  final String? subtitle;
  final DsColors colors;

  /// null = 这一行不可点（会话已不在列表里）。
  final VoidCallback? onTap;

  /// 长按开会话操作菜单（重命名 / 归档）。null = 不提供菜单。
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final title = Text(
      session.displayTitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: DsTypography.small.copyWith(
        color: selected ? colors.brand : colors.labelPrimary,
        height: DsSpacing.drawerLineHeight / 14,
      ),
    );
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.drawerItemPadH,
          vertical: DsSpacing.drawerItemPadV,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: title),
                ..._statusTrailing(),
              ],
            ),
            // 正文命中片段：压一行、次级色，比标题轻——它是「为什么这条命中」的注脚。
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: DsSpacing.drawerItemSubtitleGap),
                child: Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.caption.copyWith(color: colors.labelSecondary),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 行尾状态：待回答小字 > 进行中旋转环 > 未读圆点（都不满足时为空）。
  List<Widget> _statusTrailing() {
    final gap = const SizedBox(width: DsSpacing.drawerSearchIconGap + 4);
    if (badge != null) {
      return [
        const SizedBox(width: DsSpacing.drawerSearchIconGap),
        Text(
          badge!,
          style: DsTypography.small.copyWith(color: colors.chatStatusWarn),
        ),
      ];
    }
    if (running) return [gap, _RunningRing(color: colors.brand)];
    if (unread) return [gap, _UnreadDot(color: colors.brand)];
    return const [];
  }
}

/// 未读圆点（已结束、但这一条还没被打开看）。
class _UnreadDot extends StatelessWidget {
  const _UnreadDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '未读',
      child: Container(
        width: DsSpacing.drawerStatusDot,
        height: DsSpacing.drawerStatusDot,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}

/// 进行中：一段 270° 的弧转起来。
///
/// 系统关掉动画（辅助功能「移除动画」）时停在第一帧：不转，但与未读圆点
/// 形状不同（空心弧 vs 实心点），照样能区分。
class _RunningRing extends StatefulWidget {
  const _RunningRing({required this.color});

  final Color color;

  @override
  State<_RunningRing> createState() => _RunningRingState();
}

class _RunningRingState extends State<_RunningRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (still) {
      if (_ctrl.isAnimating) _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ring = SizedBox(
      key: const ValueKey<String>('drawer-running-ring'),
      width: DsSpacing.drawerRunningRing,
      height: DsSpacing.drawerRunningRing,
      child: CustomPaint(painter: _RingPainter(color: widget.color)),
    );
    return Semantics(
      label: '进行中',
      child: RotationTransition(turns: _ctrl, child: ring),
    );
  }
}

/// 270° 弧（留 90° 缺口）：配合 [RotationTransition] 就是一圈转动的进度环。
class _RingPainter extends CustomPainter {
  const _RingPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = DsSpacing.drawerRunningRingStroke;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(
      (Offset.zero & size).deflate(stroke / 2),
      0,
      math.pi * 1.5,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => oldDelegate.color != color;
}
