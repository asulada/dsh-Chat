// 待发送图片条（part of composer.dart）。
//
// 2026-11-28 从输入条第二行挪出来：原先图片 chip 和模型 chip、上下文环、发送键
// 挤同一行，360dp 机上留给图片的只有 ~90dp（模型 chip 上限就吃掉 140dp），而
// chip 又是 `reverse: true` 横滑——溢出时先丢掉左侧，屏幕上只剩最后一张的右端
// 那个删除按钮。用户原话：「多个图片也只能看到一个图片的右边一小节删除」。
//
// 现在它是输入区上方独立一行，整行宽度都归图片用，多图超出屏宽可左右拖动。
part of 'composer.dart';

/// 待发送图片条：输入条上方固定一行，从左往右排，超出屏宽横滑。
///
/// 收起/展开动画不参与——图片条的高度是内容高度，输入条本体照旧由
/// [_ComposerRows] 补间（见 composer_rows.dart），两者互不影响。
class _PendingImageStrip extends StatelessWidget {
  const _PendingImageStrip({
    required this.images,
    required this.colors,
    required this.onRemove,
  });

  final List<_PendingImage> images;
  final DsColors colors;

  /// 点 chip 上的删除键：按待发队列下标移除（与发送顺序一致）。
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      // 与下方输入条之间留一道透气的缝（输入条自带阴影，贴太近会糊成一片）。
      padding: const EdgeInsets.only(bottom: DsSpacing.composerKeyGap),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        // 正向排布、左对齐：第一张永远从左边缘露出。老实现用 reverse，内容被
        // 钉在右端，溢出时先看不见的正是文件名开头，只剩删除键。
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < images.length; i++)
              Padding(
                padding: EdgeInsets.only(
                  right: i == images.length - 1 ? 0 : DsSpacing.tabChipGap,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: DsSpacing.composerImageChipMaxWidth,
                  ),
                  child: Chip(
                    avatar: Icon(
                      Icons.image_outlined,
                      size: DsSpacing.chipIconSize,
                      color: c.chipSelectedFg,
                    ),
                    label: Text(
                      images[i].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.caption.copyWith(
                        color: c.chipSelectedFg,
                      ),
                    ),
                    onDeleted: () => onRemove(i),
                    backgroundColor: c.chipSelectedBg,
                    side: BorderSide.none,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
