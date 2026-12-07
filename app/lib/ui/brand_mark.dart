/// 品牌标记（原创绘制的「对话气泡 + 闪电」图形，不复用任何官方素材）。
///
/// 空态尺寸沿用官方 App 实测外接框：logo 116x88px / 3.0 ≈ 38.7x29.3dp，
/// 水平居中，与下方问候语间隔 66px ≈ 22dp。
///
/// 几何与 `scripts/brand-icons.py` 的 `mark_mask()` 是同一套归一化坐标
/// （启动闪屏标记、应用图标都由那份脚本出图），改比例时两边一起改。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';

/// 原创品牌标记：圆角对话气泡（尾巴在左下）+ 镂空闪电。
/// 主体色与镂空色都由调用方按主题给出。
class DsBrandMark extends StatelessWidget {
  const DsBrandMark({
    super.key,
    required this.color,
    required this.bellyColor,
    this.width = DsSpacing.brandMarkWidth,
    this.height = DsSpacing.brandMarkHeight,
  });

  /// 主体色（浅色=品牌青绿，深色=深色主题青绿）。
  final Color color;

  /// 镂空色（= 页面底色，形成负形）。
  final Color bellyColor;

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: Center(
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: _MarkPainter(color: color, bellyColor: bellyColor),
        ),
      ),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter({required this.color, required this.bellyColor});

  final Color color;
  final Color bellyColor;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final dx = (size.width - side) / 2;
    final dy = (size.height - side) / 2;
    final body = Paint()..color = color;

    // 气泡：0.07..0.93 / 0.05..0.75，圆角 0.24；尾巴在左下。
    // 圆角矩形与尾巴取 union（不能用 addPolygon 叠同一路径：两者绕向相反，
    // 重叠区会被非零环绕规则挖空，尾巴与气泡之间出现白缝）。
    final body0 = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            dx + 0.07 * side,
            dy + 0.05 * side,
            dx + 0.93 * side,
            dy + 0.75 * side,
          ),
          Radius.circular(0.24 * side),
        ),
      );
    final tail = Path()
      ..addPolygon(
        [
          Offset(dx + 0.25 * side, dy + 0.67 * side),
          Offset(dx + 0.19 * side, dy + 0.94 * side),
          Offset(dx + 0.50 * side, dy + 0.71 * side),
        ],
        true,
      );
    final bubble = Path.combine(PathOperation.union, body0, tail);

    // 闪电负形：与气泡取差集。
    final bolt = Path()
      ..addPolygon(
        [
          Offset(dx + 0.56 * side, dy + 0.16 * side),
          Offset(dx + 0.33 * side, dy + 0.50 * side),
          Offset(dx + 0.47 * side, dy + 0.50 * side),
          Offset(dx + 0.41 * side, dy + 0.69 * side),
          Offset(dx + 0.65 * side, dy + 0.34 * side),
          Offset(dx + 0.51 * side, dy + 0.34 * side),
        ],
        true,
      );
    final mark = Path.combine(PathOperation.difference, bubble, bolt);
    canvas.drawPath(mark, body);
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.color != color || old.bellyColor != bellyColor;
}
