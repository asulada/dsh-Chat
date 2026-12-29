/// 助手回复里的媒体块显示（桥 `media-blocks-v1`，2026-11-27）。
///
/// ## 取字节为什么是两步
///
/// 块里只有服务器绝对路径（桥侧投影不碰文件系统，所以连 size 都没有），
/// 手机端必须先问「这个路径落在哪个授权根里」再取字节：
/// `GET /api/v1/roots/resolve?path=<绝对路径>` → `GET /api/v1/roots/{rootId}/content?path=<相对路径>`
/// （openapi.yaml 的 resolveAbsolutePath / readContent，都需 files.read）。
/// 路径在授权根外（或文件根本不存在）→ resolve 回 404，界面显示
/// 「文件不存在或不在授权目录内」，**不重试**：那不是网络抖动，重试一万次也一样。
///
/// ## 视频/音频怎么显示
///
/// 视频（Android/iOS/鸿蒙，[inlineVideoSupported] 为真时）出 `DsVideoTile`：
/// 进屏先自动初始化出首帧预览、点按播放，控制条带全屏入口；没有解析器或
/// 桌面平台退回文件行。音频同样在能播的平台出可点行，点按进
/// `FullscreenAudioPage` 播放（2026-12-29 真机：原来只弹「手机端暂不内嵌播放」）；
/// 没有解析器或桌面平台仍出文件行（图标 + 文件名 + 类型），点按弹路径/大小，
/// 至少在手机上能确认「有这么个文件、在哪」。
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/asset_cache.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';
import 'image_viewer.dart';
import 'media_audio.dart';
import 'media_player.dart';
import 'media_video_tile.dart';

/// 进程内字节缓存（键 = 服务器绝对路径）。
///
/// **不能假设「同一路径下的内容不变」**：模型完全可以把一张图原地重画
/// （2026-12-04 反馈：上一个回复的图被改成新图，界面还显示旧的那张）。
/// 所以条目除了字节，还带着桥 stat 出来的 `size` / `modifiedAt`；取字节时
/// 先 `roots/resolve`（这一步本来就要走），元信息变了就重下。
/// 桥两样都没给时才退回老的「命中即复用」。
final Map<String, _MediaEntry> _mediaCache = {};

/// 缓存条目：字节 + 取回时桥报的元信息。
class _MediaEntry {
  _MediaEntry({
    required this.bytes,
    required this.size,
    required this.modifiedAt,
  });

  final Uint8List bytes;
  final int? size;
  final int? modifiedAt;

  bool isSameContent({required int? size, required int? modifiedAt}) =>
      mediaContentUnchanged(
        cachedSize: this.size,
        cachedModifiedAt: this.modifiedAt,
        size: size,
        modifiedAt: modifiedAt,
      );
}

/// 缓存条目与刚 resolve 出来的元信息是否还是同一份内容。
///
/// 优先级：`modifiedAt` 两边都有就比它（同 mtime 再核 size）；只有 size 就比
/// size；两边都比不了（老桥）返回 true —— 宁可少下一次，也别每帧重扫磁盘。
bool mediaContentUnchanged({
  required int? cachedSize,
  required int? cachedModifiedAt,
  required int? size,
  required int? modifiedAt,
}) {
  if (cachedModifiedAt != null && modifiedAt != null) {
    if (cachedModifiedAt != modifiedAt) return false;
    if (cachedSize != null && size != null) return cachedSize == size;
    return true;
  }
  if (cachedSize != null && size != null) return cachedSize == size;
  return true;
}

/// 清空字节缓存（测试用；运行时不需要）。
void clearMediaCache() => _mediaCache.clear();

/// 单张图片/文件的最大下载量：超过就不下（手机上转圈到 OOM 比不显示更糟）。
/// 桥的 `file-download` 上限是 512 MiB，那是给「存到手机」用的，不是给气泡渲染用的。
const int maxMediaFetchBytes = 24 * 1024 * 1024;

/// 媒体字节下载器（由 ChatPage 注入 gateway，避免本文件反向依赖会话状态）。
typedef MediaBytesFetcher = Future<Uint8List> Function(ContentMediaRef ref);

/// 默认下载器：resolve → content，两步都带 Bearer token。
///
/// resolve 每次都走（顺带拿到 size/mtime 判新鲜度），字节按需重下。
MediaBytesFetcher gatewayMediaFetcher(GatewayClient gateway) {
  return (ContentMediaRef ref) async {
    final disk = AssetCache.instance;
    if (AssetCache.enabled && disk != null) {
      ResolvedFile? resolved;
      final bytes = await loadViaAssetCache(
        path: ref.path,
        cache: disk,
        alwaysResolve: true,
        resolveEtag: () async {
          final r = await gatewayResolvePath(gateway, ref.path);
          resolved = r;
          final size = r.size;
          if (size != null && size > maxMediaFetchBytes) {
            throw RequestException(
              'TOO_LARGE',
              '文件 ${_humanSize(size)}，超过 ${_humanSize(maxMediaFetchBytes)} 不加载',
            );
          }
          return weakEtagOf(r);
        },
        fetch: () async {
          resolved ??= await gatewayResolvePath(gateway, ref.path);
          final r = resolved!;
          final bytes = await gatewayReadFileBytes(gateway, r.rootId, r.path);
          if (bytes.isEmpty) throw RequestException('EMPTY', '文件为空');
          return Uint8List.fromList(bytes);
        },
      );
      if (resolved != null) {
        _mediaCache[ref.path] = _MediaEntry(
          bytes: bytes,
          size: resolved!.size,
          modifiedAt: resolved!.modifiedAt,
        );
      }
      return bytes;
    }
    // 没有可用磁盘目录（桌面/测试/关掉开关）：保持原内存缓存路径。
    // 1) 绝对路径 → 授权根内的相对路径（根外 = FILE_404，不再往下走）。
    final resolved = await gatewayResolvePath(gateway, ref.path);
    final cached = _mediaCache[ref.path];
    if (cached != null &&
        cached.isSameContent(
          size: resolved.size,
          modifiedAt: resolved.modifiedAt,
        )) {
      return cached.bytes;
    }
    final size = resolved.size;
    if (size != null && size > maxMediaFetchBytes) {
      throw RequestException(
        'TOO_LARGE',
        '文件 ${_humanSize(size)}，超过 ${_humanSize(maxMediaFetchBytes)} 不加载',
      );
    }
    // 2) 取原始字节。
    final bytes = await gatewayReadFileBytes(
      gateway,
      resolved.rootId,
      resolved.path,
    );
    if (bytes.isEmpty) throw RequestException('EMPTY', '文件为空');
    final data = Uint8List.fromList(bytes);
    _mediaCache[ref.path] = _MediaEntry(
      bytes: data,
      size: resolved.size,
      modifiedAt: resolved.modifiedAt,
    );
    return data;
  };
}

/// 一组媒体块：图片出图、其余出文件行（顺序即 content 顺序）。
class DsMediaList extends StatelessWidget {
  const DsMediaList({
    super.key,
    required this.blocks,
    required this.colors,
    required this.fetcher,
    this.sourceResolver,
    this.maxWidth = 260,
  });

  final List<ContentMediaRef> blocks;
  final DsColors colors;
  final MediaBytesFetcher? fetcher;

  /// 视频流式播放的材料来源（`ChatPage` 注入）。为 null 或平台不支持时，
  /// 视频退回文件行 —— **平台判据只有 [inlineVideoSupported] 一处**。
  final MediaSourceResolver? sourceResolver;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    if (blocks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final block in blocks)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpacing.mediaGap),
            child: _tile(context, block),
          ),
      ],
    );
  }

  Widget _tile(BuildContext context, ContentMediaRef block) {
    final resolver = sourceResolver;
    switch (mediaTileKindFor(
      block,
      hasResolver: resolver != null,
      inlinePlayable: inlineVideoEnabled,
    )) {
      case MediaTileKind.image:
        return _MediaImage(
          block: block,
          colors: colors,
          fetcher: fetcher,
          maxWidth: maxWidth,
        );
      case MediaTileKind.video:
        return DsVideoTile(block: block, colors: colors, resolver: resolver!);
      case MediaTileKind.audio:
        return _MediaFileTile(
          block: block,
          colors: colors,
          onTap: () => _openAudio(context, block, resolver!),
        );
      case MediaTileKind.file:
        return _MediaFileTile(block: block, colors: colors);
    }
  }

  /// 音频行点按：进全屏音频页（与 `openResource` 打开音频是同一个页面与解析器）。
  void _openAudio(
    BuildContext context,
    ContentMediaRef block,
    MediaSourceResolver resolver,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FullscreenAudioPage(
          block: block,
          resolver: resolver,
          colors: colors,
        ),
      ),
    );
  }
}

/// 媒体块出哪种行（判据收一处，便于单测）。
enum MediaTileKind { image, video, audio, file }

/// 图片永远出图（自己取字节）；视频/音频只在「有解析器且平台能内嵌播放」时
/// 出播放形态（视频 `DsVideoTile`、音频可点行进 `FullscreenAudioPage`），
/// 否则退回文件行（点按看路径）。桌面没有内嵌播放器，仍走文件行。
MediaTileKind mediaTileKindFor(
  ContentMediaRef block, {
  required bool hasResolver,
  required bool inlinePlayable,
}) {
  // 判据统一走 `resourceKindOf`（2026-12-29 收口），这里只把种类翻译成行形态。
  final kind = resourceKindOf(
    block.path,
    name: block.name,
    mediaType: block.mediaType,
  );
  if (kind == ResourceKind.image) return MediaTileKind.image;
  if (hasResolver && inlinePlayable) {
    if (kind == ResourceKind.video) return MediaTileKind.video;
    if (kind == ResourceKind.audio) return MediaTileKind.audio;
  }
  return MediaTileKind.file;
}

/// 图片块：自己在 initState 里取字节（解析失败/根外/过大都落到占位行）。
class _MediaImage extends StatefulWidget {
  const _MediaImage({
    required this.block,
    required this.colors,
    required this.fetcher,
    required this.maxWidth,
  });

  final ContentMediaRef block;
  final DsColors colors;
  final MediaBytesFetcher? fetcher;
  final double maxWidth;

  @override
  State<_MediaImage> createState() => _MediaImageState();
}

class _MediaImageState extends State<_MediaImage> {
  Uint8List? _bytes;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _MediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换了文件，或者换了下载器（换会话/网关）：重新走一遍（不要拿旧字节顶着）。
    // 同会话通知必须复用同一闭包，否则每次通知都会清字节重拉（见 ChatPage._bindMediaFetchers）。
    if (oldWidget.block.path != widget.block.path ||
        oldWidget.fetcher != widget.fetcher) {
      _bytes = null;
      _error = null;
      _load();
    }
  }

  /// 内容可能被原地改写（同路径换图），所以每条路径都要向桥核对一次
  /// 元信息：**不能**在这里只看本地缓存就返回（2026-12-04 反馈）。
  Future<void> _load() async {
    final fetcher = widget.fetcher;
    if (fetcher == null) {
      // ChatPage 还没注入下载器（首帧）：缓存里有就先顶一下，不报错，
      // 下一次重建会带着 fetcher 再核一遍。
      _bytes = _mediaCache[widget.block.path]?.bytes;
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bytes = await fetcher(widget.block);
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _loading = false;
      });
    } on RequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '图片打不开';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return _frame(
        key: const ValueKey('media-image-box'),
        onTap: () => openImageViewer(context, bytes: bytes),
        child: Image.memory(
          bytes,
          width: widget.maxWidth,
          height: DsSpacing.mediaTileHeight,
          fit: BoxFit.cover,
        ),
      );
    }
    // 占位：加载中转圈；失败给出原因（根外/过大/网络），点按重试。
    return _frame(
      key: const ValueKey('media-image-box'),
      onTap: _error == null ? null : _load,
      child: Container(
        width: widget.maxWidth,
        height: DsSpacing.mediaTileHeight,
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.codeBlockPad,
          vertical: DsSpacing.codeBlockPadV,
        ),
        decoration: BoxDecoration(
          color: widget.colors.mdCodeBlockBg,
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        ),
        alignment: Alignment.center,
        child: Row(
          children: [
            if (_loading)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: widget.colors.labelTertiary,
                ),
              )
            else
              Icon(
                Icons.broken_image_outlined,
                size: 18,
                color: widget.colors.labelTertiary,
              ),
            const SizedBox(width: DsSpacing.mediaGap),
            Expanded(
              child: Text(
                _error ?? widget.block.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: DsTypography.caption.copyWith(
                  color: _error == null
                      ? widget.colors.labelTertiary
                      : widget.colors.link,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 加载态与成图共用同一个固定盒子：替换内容不改变行高，也不会把上下内容推走。
  Widget _frame({
    required Key key,
    required Widget child,
    VoidCallback? onTap,
  }) {
    return SizedBox(
      key: key,
      width: widget.maxWidth,
      height: DsSpacing.mediaTileHeight,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
          child: child,
        ),
      ),
    );
  }
}

/// 非图片媒体（视频/音频/其它）：文件行，点按弹路径与类型。
class _MediaFileTile extends StatelessWidget {
  const _MediaFileTile({required this.block, required this.colors, this.onTap});

  final ContentMediaRef block;
  final DsColors colors;

  /// 给了就点按执行（音频进播放页）；不给则弹路径说明框。
  final VoidCallback? onTap;

  IconData get _icon {
    if (block.isVideo) return Icons.movie_outlined;
    if (block.isAudio) return Icons.audiotrack_outlined;
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap ?? () => _showPath(context),
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.codeBlockPad,
          vertical: DsSpacing.codeBlockPadV,
        ),
        decoration: BoxDecoration(
          color: colors.mdCodeBlockBg,
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        ),
        child: Row(
          children: [
            Icon(_icon, size: 20, color: colors.labelTertiary),
            const SizedBox(width: DsSpacing.mediaGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    block.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.base.copyWith(
                      color: colors.labelPrimary,
                    ),
                  ),
                  Text(
                    '${block.kindLabel} · ${onTap == null ? '点按看路径' : '点按播放'}',
                    style: DsTypography.caption.copyWith(
                      color: colors.labelTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showPath(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(block.kindLabel),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              block.path,
              style: DsTypography.caption.copyWith(
                color: colors.labelSecondary,
              ),
            ),
            const SizedBox(height: DsSpacing.mediaGap),
            Text(
              block.isVideo || block.isAudio
                  ? '手机端暂不内嵌播放，可在电脑上直接打开这个路径。'
                  : '这个文件类型没有内置预览。',
              style: DsTypography.caption.copyWith(color: colors.labelTertiary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }
}

String _humanSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '$bytes B';
}
