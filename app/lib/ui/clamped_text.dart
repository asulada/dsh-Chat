/// 有上限的长文本：**不内嵌滚动条**，超长时给「展开全文 / 收起全文」。
///
/// 2026-12-13 用户口径：「这个模式上滑下拉有时候就不动，只有展开的动」——
/// 展开的思考/工具卡里套 `SingleChildScrollView`，手指落在卡片上就被内层滚动吃掉，
/// 整个会话列表不动（嵌套滚动不会自动链到外层）。所以这里改成按行数截断 +
/// 显式展开按钮：拖拽永远归外层列表，卡片自己不吃手势。
library;

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../design/tokens.dart';

class DsClampedText extends StatefulWidget {
  const DsClampedText({
    super.key,
    required this.text,
    required this.style,
    required this.maxHeight,
    required this.actionColor,
  });

  final String text;
  final TextStyle style;

  /// 收起的最大高度（按行高换算成行数，不做像素级裁剪）。
  final double maxHeight;

  /// 「展开全文 / 收起全文」的着色（调用方传主题色）。
  final Color actionColor;

  @override
  State<DsClampedText> createState() => _DsClampedTextState();
}

class _DsClampedTextState extends State<DsClampedText> {
  bool _open = false;

  /// 「这段文字会不会超出 maxLines」的测量结果缓存（2026-12-13 滑动卡顿）。
  ///
  /// `TextPainter.layout(maxWidth)` 会把**整段文字**都排一遍，工具输出动辄几十 KB；
  /// 列表滚动时行反复重建，等于每帧重排一次。同一段文字在同一宽度下的答案不会变，
  /// 缓存后滚动就是纯命中。
  static final _measured = <int, bool>{};
  static const _measuredMax = 512;

  bool _exceeds(String text, int maxLines, double width) {
    if (text.length > 65536) return _measure(text, maxLines, width);
    final key = Object.hash(
      text.hashCode,
      text.length,
      widget.style.hashCode,
      width.round(),
      maxLines,
    );
    final hit = _measured.remove(key);
    if (hit != null) {
      _measured[key] = hit; // 移到队尾
      return hit;
    }
    final value = _measure(text, maxLines, width);
    _measured[key] = value;
    while (_measured.length > _measuredMax) {
      _measured.remove(_measured.keys.first);
    }
    return value;
  }

  bool _measure(String text, int maxLines, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: widget.style),
      maxLines: maxLines,
      textDirection: Directionality.of(context),
    )..layout(maxWidth: width);
    return painter.didExceedMaxLines;
  }

  int _maxLines() {
    final h = widget.style.height ?? 1.2;
    final size = widget.style.fontSize ?? 14;
    final n = (widget.maxHeight / (size * h)).floor();
    return n < 3 ? 3 : n;
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    if (text.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final maxLines = _maxLines();
        // 收起态只拿前 `maxLines * 200` 个字符参与测量与排版：工具输出动辄几十 KB，
        // 引擎对整串做 shaping 会直接吃掉几十毫秒（2026-12-13 实测 build 尖峰 80–100ms）。
        // 这段前缀远多于 maxLines 能容纳的字符数，判定「是否超出」不受影响；
        // 展开时（用户主动点）才排全文。
        final clampChars = maxLines * 200;
        final shown = !_open && text.length > clampChars
            ? '${text.substring(0, clampChars)}…'
            : text;
        final clipped = _exceeds(shown, maxLines, box.maxWidth);
        final body = Text(
          shown,
          style: widget.style,
          maxLines: _open ? null : maxLines,
          overflow: _open ? TextOverflow.clip : TextOverflow.fade,
        );
        if (!clipped) return body;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            body,
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 2),
                child: Text(
                  L10n.tr(_open ? 'chatrender.s195' : 'chatrender.s194'),
                  style: DsTypography.caption.copyWith(
                    color: widget.actionColor,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
