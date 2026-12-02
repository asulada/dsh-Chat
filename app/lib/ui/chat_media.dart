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
/// ## 为什么视频/音频只给文件行
///
/// 本工程没有视频播放器依赖（宪法 §8：新依赖先登记），而手机端真要看片
/// 得装播放内核。这里先给「文件名 + 类型 + 路径」，点按弹路径/大小，
/// 至少在手机上能确认「有这么个文件、在哪」。播放器留到有需求时再引依赖。
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';
import 'image_viewer.dart';
import 'media_player.dart';

/// 进程内字节缓存（键 = 服务器绝对路径）。媒体是不可变文件，命中即复用；
/// 同一张图在历史里出现多次只下一次。
final Map<String, Uint8List> _mediaCache = {};

/// 单张图片/文件的最大下载量：超过就不下（手机上转圈到 OOM 比不显示更糟）。
/// 桥的 `file-download` 上限是 512 MiB，那是给「存到手机」用的，不是给气泡渲染用的。
const int maxMediaFetchBytes = 24 * 1024 * 1024;

/// 媒体字节下载器（由 ChatPage 注入 gateway，避免本文件反向依赖会话状态）。
typedef MediaBytesFetcher = Future<Uint8List> Function(ContentMediaRef ref);

/// 默认下载器：resolve → content，两步都带 Bearer token。
MediaBytesFetcher gatewayMediaFetcher(GatewayClient gateway) {
  return (ContentMediaRef ref) async {
    final cached = _mediaCache[ref.path];
    if (cached != null) return cached;
    // 1) 绝对路径 → 授权根内的相对路径（根外 = FILE_404，不再往下走）。
    final resolved = await gatewayResolvePath(gateway, ref.path);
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
    _mediaCache[ref.path] = data;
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
            child: _tile(block),
          ),
      ],
    );
  }

  Widget _tile(ContentMediaRef block) {
    if (block.isImage) {
      return _MediaImage(
        block: block,
        colors: colors,
        fetcher: fetcher,
        maxWidth: maxWidth,
      );
    }
    // 视频优先内嵌播放（Android）；其它平台/没有解析器时退回文件行。
    final resolver = sourceResolver;
    if (block.isVideo && resolver != null && inlineVideoEnabled) {
      return DsVideoTile(block: block, colors: colors, resolver: resolver);
    }
    return _MediaFileTile(block: block, colors: colors);
  }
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

  Future<void> _load() async {
    final fetcher = widget.fetcher;
    final cached = _mediaCache[widget.block.path];
    if (cached != null) {
      _bytes = cached;
      return;
    }
    if (fetcher == null) {
      // ChatPage 还没注入下载器（首帧）。不报错：下一次重建会再试。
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
      return InkWell(
        onTap: () => openImageViewer(context, bytes: bytes),
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: widget.maxWidth),
            child: Image.memory(bytes, fit: BoxFit.cover),
          ),
        ),
      );
    }
    // 占位：加载中转圈；失败给出原因（根外/过大/网络），点按重试。
    return InkWell(
      onTap: _error == null ? null : _load,
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      child: Container(
        width: widget.maxWidth,
        padding: const EdgeInsets.symmetric(horizontal: DsSpacing.codeBlockPad, vertical: DsSpacing.codeBlockPadV),
        decoration: BoxDecoration(
          color: widget.colors.mdCodeBlockBg,
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        ),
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
}

/// 非图片媒体（视频/音频/其它）：文件行，点按弹路径与类型。
class _MediaFileTile extends StatelessWidget {
  const _MediaFileTile({required this.block, required this.colors});

  final ContentMediaRef block;
  final DsColors colors;

  IconData get _icon {
    if (block.isVideo) return Icons.movie_outlined;
    if (block.isAudio) return Icons.audiotrack_outlined;
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => _showPath(context),
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: DsSpacing.codeBlockPad, vertical: DsSpacing.codeBlockPadV),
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
                    style: DsTypography.base.copyWith(color: colors.labelPrimary),
                  ),
                  Text(
                    '${block.kindLabel} · 点按看路径',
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
              style: DsTypography.caption.copyWith(color: colors.labelSecondary),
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

/// 正文里内联的图片（`![](D:\\…\\x.png)` 在原位出图，2026-11-30）。
///
/// 为什么单独一个 widget：正文交给 gpt_markdown 渲染，它把图片目标当 URL 去抓，
/// 本地绝对路径必然失败 —— 真机上表现为正文中间一块灰底破图。这里通过
/// `imageBuilder` 接住那个目标，走与 [DsMediaList] 完全相同的取字节路径
/// （resolve → content），并共用同一个 [_mediaCache]。
class DsInlineMediaImage extends StatelessWidget {
  const DsInlineMediaImage({
    super.key,
    required this.path,
    required this.colors,
    required this.fetcher,
  });

  final String path;
  final DsColors colors;
  final MediaBytesFetcher fetcher;

  @override
  Widget build(BuildContext context) {
    final mediaType = mediaTypeForName(path);
    // 非图片（pdf/zip/视频……）在正文里内联没有意义，留给尾部文件行。
    if (!mediaType.startsWith('image/')) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.mediaGap),
      child: _MediaImage(
        block: ContentMediaRef(
          mediaType: mediaType,
          path: path,
          name: baseNameOf(path),
        ),
        colors: colors,
        fetcher: fetcher,
        maxWidth: 320,
      ),
    );
  }
}
