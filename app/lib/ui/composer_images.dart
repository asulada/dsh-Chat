// 待发送图片条（part of composer.dart）。
//
// 2026-11-28 从输入条第二行挪出来：原先图片 chip 和模型 chip、上下文环、发送键
// 挤同一行，360dp 机上留给图片的只有 ~90dp（模型 chip 上限就吃掉 140dp），而
// chip 又是 `reverse: true` 横滑——溢出时先丢掉左侧，屏幕上只剩最后一张的右端
// 那个删除按钮。用户原话：「多个图片也只能看到一个图片的右边一小节删除」。
//
// 现在它是输入区上方独立一行，整行宽度都归图片用，多图超出屏宽可左右拖动。
//
// 2026-11-30 从「文件名 chip」改成缩略图（真机反馈：「上传图片在输入区的上方
// 不能预览」）：旧行只画一个图片图标 + 文件名，选了哪张、拍歪没有全靠记名字。
// 缩略图边长/圆角/删除键见 DsSpacing.composerImageThumb* 一组 token。
part of 'composer.dart';

/// 待发送图片条：输入条上方固定一行缩略图，从左往右排，超出屏宽横滑。
///
/// 收起/展开动画不参与——图片条的高度是内容高度，输入条本体照旧由
/// [_ComposerRows] 补间（见 composer_rows.dart），两者互不影响。
class _PendingImageStrip extends StatefulWidget {
  const _PendingImageStrip({
    required this.images,
    required this.colors,
    required this.onRemove,
  });

  final List<_PendingImage> images;
  final DsColors colors;

  /// 点缩略图右上角的叉：按待发队列下标移除（与发送顺序一致）。
  final ValueChanged<int> onRemove;

  @override
  State<_PendingImageStrip> createState() => _PendingImageStripState();
}

class _PendingImageStripState extends State<_PendingImageStrip> {
  /// 已解码的缩略图字节，按图片路径缓存：一屏最多 6 张、单张可达 8MiB base64，
  /// 每帧重新 decode 会把输入框拖到掉帧，而待发图是静态的，解一次就够。
  /// 空字节 = 上次解码失败，记下来免得每帧重试。
  final Map<String, Uint8List> _decoded = <String, Uint8List>{};

  @override
  void didUpdateWidget(covariant _PendingImageStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 删图/发图后把不在列表里的缓存清掉，别把已发出去的图一直留在内存里。
    if (_decoded.length > widget.images.length) {
      final live = <String>{for (final img in widget.images) img.path};
      _decoded.removeWhere((path, _) => !live.contains(path));
    }
  }

  /// 取缩略图字节：首帧解码并缓存；解码失败返回 null（渲染占位图标）。
  Uint8List? _bytesOf(_PendingImage img) {
    final cached = _decoded[img.path];
    if (cached != null) return cached.isEmpty ? null : cached;
    Uint8List bytes;
    try {
      bytes = base64Decode(img.base64);
    } on FormatException {
      bytes = Uint8List(0);
    }
    _decoded[img.path] = bytes;
    return bytes.isEmpty ? null : bytes;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return Padding(
      // 与下方输入条之间留一道透气的缝（输入条自带阴影，贴太近会糊成一片）。
      padding: const EdgeInsets.only(bottom: DsSpacing.composerKeyGap),
      // 撑满一行再横滑：外层 Column 默认居中，不撑满时单张图会被摆在正中间
      // （2026-12-03 真机反馈「上传图片没有左对齐」）。撑满 + Row 正向排布
      // 之后，第一张永远贴着左边缘。
      child: SizedBox(
        width: double.infinity,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          // 正向排布、左对齐：第一张永远从左边缘露出。老实现用 reverse，内容被
          // 钉在右端，溢出时先看不见的正是文件名开头，只剩删除键。
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < widget.images.length; i++)
                Padding(
                  padding: EdgeInsets.only(
                    right: i == widget.images.length - 1
                        ? 0
                        : DsSpacing.tabChipGap,
                  ),
                  child: _PendingImageTile(
                    image: widget.images[i],
                    bytes: _bytesOf(widget.images[i]),
                    colors: c,
                    onRemove: () => widget.onRemove(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一张待发送图片的缩略图 + 右上角删除键。
///
/// 文件名不进画面（缩略图本身就是「哪张图」），但挂 `Tooltip` 保留：长按能看
/// 文件名，读屏也能报出「待发送图片 xxx.png」。
class _PendingImageTile extends StatelessWidget {
  const _PendingImageTile({
    required this.image,
    required this.bytes,
    required this.colors,
    required this.onRemove,
  });

  final _PendingImage image;

  /// 已解码字节；null = 解码失败，画占位图标。
  final Uint8List? bytes;
  final DsColors colors;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final bytes = this.bytes;
    return Tooltip(
      message: image.name,
      child: SizedBox(
        width: DsSpacing.composerImageThumb,
        height: DsSpacing.composerImageThumb,
        child: Stack(
          children: [
            Positioned.fill(
              // 点缩略图看图、点右上角的叉删图：两者分开命中区。
              // 2026-12-03 真机反馈「预览不好点，一点就删除了」——原来整张图
              // 没有预览入口，叉的命中区又是 32dp，几乎盖住半个缩略图。
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: bytes == null
                    ? null
                    : () => openImageViewer(context, bytes: bytes),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    DsSpacing.composerImageThumbRadius,
                  ),
                  child: bytes == null
                      ? _ThumbPlaceholder(colors: colors)
                      : ColoredBox(
                          // 透明 PNG / 加载首帧时先垫一层，免得透出底下的气泡白。
                          color: colors.chipSelectedBg,
                          child: Image.memory(
                            bytes,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.low,
                            // 字节是从相册读到的图片，正常解得出；个别损坏文件
                            // 退成占位图标，不让整条输入条跟着抛异常。
                            errorBuilder: (_, _, _) =>
                                _ThumbPlaceholder(colors: colors),
                          ),
                        ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              // 命中区比可见的叉大一圈（56dp 的图上 20dp 的叉不好点）。
              width: DsSpacing.composerImageRemoveHit,
              height: DsSpacing.composerImageRemoveHit,
              child: GestureDetector(
                onTap: onRemove,
                behavior: HitTestBehavior.opaque,
                child: Align(
                  alignment: Alignment.topRight,
                  child: Container(
                    width: DsSpacing.composerImageRemoveSize,
                    height: DsSpacing.composerImageRemoveSize,
                    margin: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: colors.bgLayer1,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.borderL2),
                    ),
                    child: Icon(
                      Icons.close,
                      size: DsSpacing.chipIconSize,
                      color: colors.labelSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 解码失败的占位：淡底 + 破图图标（不让整条图失踪，用户还能点叉删掉）。
class _ThumbPlaceholder extends StatelessWidget {
  const _ThumbPlaceholder({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: colors.chipSelectedBg,
      child: Icon(
        Icons.broken_image_outlined,
        size: DsSpacing.composerKeySize / 2,
        color: colors.chipSelectedFg,
      ),
    );
  }
}
