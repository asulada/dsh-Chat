/// 视频播放（Android / iOS 内嵌；鸿蒙与桌面降级文件行）。
///
/// ## 为什么不下载整段字节
///
/// 图片是「取回来再解码」，视频不一样：桥的
/// `GET /api/v1/roots/{rootId}/content` 支持 `Range`（回 206 + `Content-Range`
/// + `ETag`，边读边发），所以播放器直接拿这个 URL 边下边播。把几百 MB 读进
/// 内存再播既慢又会把手机打爆——[maxMediaFetchBytes] 只服务图片。
///
/// ## 平台口径（2026-12-08）
///
/// - Android：`video_player` 走 ExoPlayer，开箱可用。
/// - iOS：`video_player_avfoundation` 可用（钉 2.12.5，见 pubspec 注释）。
/// - 鸿蒙：Flutter-OH 插件生态里没有 `video_player_ohos`，硬接会「编得过、
///   点了没反应」——按平台闸回文件行，并明确提示「鸿蒙端暂不内嵌播放」。
///
/// 注：2026-12-08 真机实测，本仓 checkout 的桥**尚未投影** `type:'media'`
/// 块（对助手回复里的 .mp4 路径只当纯文本），所以Android 内嵌这条还缺真实
/// 素材源；播放器本身的初始化/播放路径已按 content 端点（Range）写死，
/// 桥上线后无需改客户端。
///   将来 CPF 补了实现，只改 [inlineVideoSupported] 一处判据。
///
/// ## Token 怎么过去
///
/// 播放地址就是 content 端点，鉴权和 REST 一样是 `Authorization: Bearer`。
/// `VideoPlayerController.networkUrl` 支持 `httpHeaders`，凭证跟请求头走，
/// 不进 URL（会落日志）。
library;

import 'dart:io' show Platform;

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';

/// 一次播放需要的全部材料：地址 + 请求头。
class MediaSource {
  const MediaSource({required this.uri, this.headers = const {}});

  final Uri uri;
  final Map<String, String> headers;
}

/// 由聊天页注入（拿到 gateway 才能 resolve 并带 token）。
typedef MediaSourceResolver = Future<MediaSource> Function(ContentMediaRef ref);

/// content 端点的完整地址。**纯函数**（`Uri.encodeComponent` 处理中文/空格；
/// `rootId` 是路径段，同样要编码）。
Uri mediaContentUri(String baseUrl, String rootId, String wirePath) {
  final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
  return Uri.parse(
    '$base/api/v1/roots/${Uri.encodeComponent(rootId)}/content'
    '?path=${Uri.encodeComponent(wirePath)}',
  );
}

/// 这台平台是否内嵌播放视频。**纯函数**：判据只有「平台 + 有没有解析器」。
///
/// 2026-12-08 起 Android 与 iOS 都开；鸿蒙（`ohos`）没有 `video_player` 实现，
/// 保持关闭并回退文件行。要加平台就改这里，别在 UI 里散落判据。
bool inlineVideoSupported(String operatingSystem, {required bool hasResolver}) {
  return hasResolver &&
      (operatingSystem == 'android' || operatingSystem == 'ios');
}

/// 当前进程能不能播视频（UI 层用它决定「出播放器还是出文件行」）。
bool get inlineVideoEnabled =>
    inlineVideoSupported(Platform.operatingSystem, hasResolver: true);

/// 默认解析器：绝对路径 → 授权根内相对路径 → content 端点 URL + Bearer 头。
MediaSourceResolver gatewayMediaSource(GatewayClient gateway) {
  return (ContentMediaRef ref) async {
    final token = gateway.token;
    if (token == null || token.isEmpty) {
      throw RequestException('NO_TOKEN', '尚未配对');
    }
    final resolved = await gatewayResolvePath(gateway, ref.path);
    return MediaSource(
      uri: mediaContentUri(gateway.baseUrl, resolved.rootId, resolved.path),
      headers: {'Authorization': 'Bearer $token'},
    );
  };
}

/// 视频块：点一下才初始化播放器（一屏多条视频不会同时起解码器）。
class DsVideoTile extends StatefulWidget {
  const DsVideoTile({
    super.key,
    required this.block,
    required this.colors,
    required this.resolver,
  });

  final ContentMediaRef block;
  final DsColors colors;
  final MediaSourceResolver resolver;

  @override
  State<DsVideoTile> createState() => _DsVideoTileState();
}

class _DsVideoTileState extends State<DsVideoTile> {
  VideoPlayerController? _controller;
  String? _error;
  bool _loading = false;

  @override
  void dispose() {
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // 播放器是原生解码器：错误只在「视频打不开」上屏，日志把地址（不含 token）
    // 与原生异常记进 dsh.log，诊断页可整份分享。
    Uri? uri;
    try {
      final source = await widget.resolver(widget.block);
      uri = source.uri;
      final controller = VideoPlayerController.networkUrl(
        source.uri,
        httpHeaders: source.headers,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      controller.addListener(_onTick);
      setState(() {
        _controller = controller;
        _loading = false;
      });
      await controller.play();
    } on RequestException catch (e) {
      DshLog.w(
        'video refused: ${widget.block.name} ${e.code} ${e.message} uri=$uri',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      DshLog.w(
        'video open failed: ${widget.block.name} '
        '${e is PlatformException ? '${e.code} | ${e.message} | ${e.details}' : e} '
        'uri=$uri',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '视频打不开';
      });
    }
  }

  Future<void> _toggle() async {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      if (controller.value.position >= controller.value.duration) {
        await controller.seekTo(Duration.zero);
      }
      await controller.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return _placeholder();
    }
    final value = controller.value;
    final total = value.duration.inMilliseconds;
    final progress = total <= 0
        ? 0.0
        : (value.position.inMilliseconds / total).clamp(0.0, 1.0).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
          child: AspectRatio(
            aspectRatio: value.aspectRatio,
            child: GestureDetector(
              onTap: _toggle,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  VideoPlayer(controller),
                  if (!value.isPlaying)
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: DsSpacing.mediaGap),
        Row(
          children: [
            InkWell(
              onTap: _toggle,
              borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
              child: Icon(
                value.isPlaying ? Icons.pause : Icons.play_arrow,
                size: 20,
                color: widget.colors.labelSecondary,
              ),
            ),
            const SizedBox(width: DsSpacing.mediaGap),
            Expanded(
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 2,
                backgroundColor: widget.colors.mdCodeBlockBg,
                color: widget.colors.labelTertiary,
              ),
            ),
            const SizedBox(width: DsSpacing.mediaGap),
            Text(
              '${_clock(value.position)} / ${_clock(value.duration)}',
              style: DsTypography.caption.copyWith(
                color: widget.colors.labelTertiary,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _placeholder() {
    final failed = _error != null;
    return InkWell(
      onTap: _start,
      borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      child: Container(
        width: 260,
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.codeBlockPad,
          vertical: DsSpacing.codeBlockPadV,
        ),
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
                failed ? Icons.error_outline : Icons.play_circle_outline,
                size: 20,
                color: failed ? widget.colors.link : widget.colors.labelTertiary,
              ),
            const SizedBox(width: DsSpacing.mediaGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.block.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.base.copyWith(
                      color: widget.colors.labelPrimary,
                    ),
                  ),
                  Text(
                    _error == null
                        ? (_loading ? '正在打开视频…' : '视频 · 点按播放')
                        : '$_error，点按重试',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.caption.copyWith(
                      color: failed
                          ? widget.colors.link
                          : widget.colors.labelTertiary,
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
}

/// `m:ss` / `h:mm:ss`。播放器不显示毫秒，够用即可。
String _clock(Duration value) {
  final total = value.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(hours > 0 ? 2 : 1, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}
