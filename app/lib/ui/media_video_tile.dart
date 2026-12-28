/// 助手消息里的视频块：进屏先初始化出首帧（不自动播放），点按才开始播放。
///
/// 首帧预览经 [videoPreviewLimiter] 并发闸排队（同时最多
/// [videoPreviewMaxConcurrent] 条在「解析 + 初始化」），一屏多条视频不会同时
/// 把解码器占满。播放地址与控制器的启动顺序收在 `media_player.dart`：
/// [openMediaController] 纹理优先、Android 纹理失败才换 platformView。
library;

import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'media_fullscreen.dart';
import 'media_player.dart';

/// 预览任务在排队 / 初始化途中被作废（换了请求，或 widget 已销毁）。
class _Cancelled implements Exception {
  const _Cancelled();
}

/// 视频块：自动出首帧预览，点按播放/暂停，控制条带全屏入口。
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

  /// 内嵌两条解码路径都失败：内嵌不可用，但全屏（另外的 Surface）可能可以。
  bool _decodeBlocked = false;

  /// 已解析到的地址：全屏复用控制器时给文件操作菜单用。
  MediaSource? _source;

  /// 全屏页正显示中：内嵌不再画同一个控制器（platformView 不能挂两处）。
  bool _inFullscreen = false;

  /// 预览还在准备时用户点了播放：控制器就绪后直接起播。
  bool _wantPlay = false;

  /// 自增代号：被作废的在途结果不能顶掉新状态（旧控制器直接销毁）。
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _prepare(gated: true);
  }

  @override
  void dispose() {
    _gen++;
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  /// 初始化控制器。首帧预览 [gated] = true（受并发闸限制）；
  /// 用户点按重试/起播不走闸（人手点的优先）。
  Future<void> _prepare({required bool gated, bool play = false}) async {
    final gen = ++_gen;
    _wantPlay = play;
    setState(() {
      _loading = true;
      _error = null;
      _decodeBlocked = false;
    });
    Uri? uri;
    Future<VideoPlayerController> open() async {
      if (!mounted || gen != _gen) throw const _Cancelled();
      final source = await widget.resolver(widget.block);
      uri = source.uri;
      _source = source;
      if (!mounted || gen != _gen) throw const _Cancelled();
      return openMediaController(source, label: widget.block.name);
    }

    try {
      final ready = gated ? await videoPreviewLimiter.run(open) : await open();
      if (!mounted || gen != _gen) {
        await ready.dispose();
        return;
      }
      ready.addListener(_onTick);
      if (!_wantPlay) {
        // 暂停态也要把首帧吐到纹理上：iOS 的 AVPlayer 不 seek 会停在黑屏。
        try {
          await ready.seekTo(Duration.zero);
        } catch (_) {
          // 尽力而为：seek 失败仍可点按播放。
        }
      }
      if (!mounted || gen != _gen) {
        ready.removeListener(_onTick);
        await ready.dispose();
        return;
      }
      final old = _controller;
      old?.removeListener(_onTick);
      setState(() {
        _controller = ready;
        _loading = false;
      });
      await old?.dispose();
      if (_wantPlay) {
        try {
          await ready.play();
        } catch (e) {
          DshLog.w(
            'video play failed: ${widget.block.name} ${describeMediaError(e)}',
          );
        }
      }
    } on _Cancelled {
      return;
    } on RequestException catch (e) {
      DshLog.w(
        'video refused: ${widget.block.name} ${e.code} ${e.message} uri=$uri',
      );
      if (!mounted || gen != _gen) return;
      _wantPlay = false;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      DshLog.w(
        'video open failed: ${widget.block.name} '
        '${describeMediaError(e)} uri=$uri',
      );
      if (!mounted || gen != _gen) return;
      _wantPlay = false;
      setState(() {
        _loading = false;
        // 纹理与 platformView 都解不开（多见于 HarmonyOS 兼容层的 HiSilicon
        // 解码器）：内嵌放弃，改提示全屏播放。
        _decodeBlocked = Platform.isAndroid;
        _error = L10n.tr('chatrender.s5');
      });
    }
  }

  Future<void> _onPlaceholderTap() async {
    if (_decodeBlocked) {
      await _openFullscreen();
      return;
    }
    if (_loading) {
      // 预览还在路上（或初始化卡住，要等 [mediaInitTimeout] 看门狗）：
      // 别让点按石沉大海，直接进全屏另起一条（全屏不受预览并发闸限制）。
      await _openFullscreen();
      return;
    }
    await _prepare(gated: false, play: true);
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
    final ratio = value.aspectRatio > 0 ? value.aspectRatio : 16 / 9;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _box(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            child: ColoredBox(
              color: _inFullscreen ? Colors.black : widget.colors.mdCodeBlockBg,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (!_inFullscreen)
                    Center(
                      child: AspectRatio(
                        aspectRatio: ratio,
                        child: VideoPlayer(controller),
                      ),
                    ),
                  if (!value.isPlaying && !_inFullscreen)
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
        _controls(
          playing: value.isPlaying,
          progress: progress,
          position: value.position,
          duration: value.duration,
          onToggle: _toggle,
          onFullscreen: _openFullscreen,
        ),
      ],
    );
  }

  /// 成图与占位共用固定盒：初始化前后视频区尺寸一致，不会把下方内容推走。
  Widget _box({required Widget child}) {
    return SizedBox(
      key: const ValueKey('video-tile-box'),
      width: DsSpacing.mediaTileWidth,
      height: DsSpacing.mediaTileHeight,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        child: child,
      ),
    );
  }

  Widget _controls({
    required bool playing,
    required double progress,
    required Duration position,
    required Duration duration,
    required VoidCallback onToggle,
    required VoidCallback onFullscreen,
  }) {
    return SizedBox(
      width: DsSpacing.mediaTileWidth,
      child: Row(
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
            child: Icon(
              playing ? Icons.pause : Icons.play_arrow,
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
            '${mediaClock(position)} / ${mediaClock(duration)}',
            style: DsTypography.caption.copyWith(
              color: widget.colors.labelTertiary,
            ),
          ),
          const SizedBox(width: DsSpacing.mediaGap),
          Tooltip(
            message: L10n.tr('chatrender.s196'),
            child: InkWell(
              onTap: onFullscreen,
              borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
              child: Icon(
                Icons.fullscreen,
                size: 20,
                color: widget.colors.labelSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openFullscreen() async {
    final controller = _controller;
    final share = controller != null && controller.value.isInitialized;
    if (share) {
      // 复用内嵌这条流：全屏不再重新解析/下载/占第二个解码器。
      // 内嵌被全屏页盖住期间不再听 100ms 进度通知（省掉离屏整块重建）。
      controller.removeListener(_onTick);
      setState(() => _inFullscreen = true);
    }
    if (!mounted) return;
    final ok = await Navigator.of(context).push<bool>(
      PageRouteBuilder<bool>(
        // 默认 MaterialPageRoute 要滑 300ms，全屏这种「同一画面撑满」的切换
        // 用短淡入（DsMotion.fabFade）更跟手；转屏另由全屏页发起。
        transitionDuration: DsMotion.fabFade,
        reverseTransitionDuration: DsMotion.fabFade,
        pageBuilder: (_, _, _) => FullscreenVideoPage(
          block: widget.block,
          resolver: widget.resolver,
          colors: widget.colors,
          controller: share ? controller : null,
          source: share ? _source : null,
        ),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    if (!mounted) return;
    if (share) {
      // 全屏播完返回：停在内嵌，点按继续（与旧行为一致）。
      if (controller.value.isPlaying) {
        await controller.pause();
      }
      if (!mounted) return;
      controller.addListener(_onTick);
      setState(() => _inFullscreen = false);
    }
    if (ok == true) {
      // 返回后内嵌不必再试：标记失败态保持，「点按」仍进全屏。
      setState(() => _loading = false);
    }
  }

  Widget _placeholder() {
    final failed = _error != null;
    final blocked = _decodeBlocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _box(
          child: InkWell(
            onTap: _onPlaceholderTap,
            borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
            child: Container(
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
                      blocked
                          ? Icons.fullscreen
                          : (failed
                                ? Icons.error_outline
                                : Icons.play_circle_outline),
                      size: 20,
                      color: failed
                          ? widget.colors.link
                          : widget.colors.labelTertiary,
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
                          blocked
                              ? L10n.tr('chatrender.s6')
                              : (_error == null
                                    ? (_loading
                                          ? L10n.tr('chatrender.s7')
                                          : L10n.tr('chatrender.s8'))
                                    : L10n.tr('chatrender.s9', {
                                        'error': _error,
                                      })),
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
          ),
        ),
        const SizedBox(height: DsSpacing.mediaGap),
        // 预留与成图完全同形的控制条（不可见、不通点）：换入控制器时高度不跳。
        ExcludeSemantics(
          child: IgnorePointer(
            child: Opacity(
              opacity: 0,
              child: _controls(
                playing: false,
                progress: 0,
                position: Duration.zero,
                duration: Duration.zero,
                onToggle: _onPlaceholderTap,
                onFullscreen: _onPlaceholderTap,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
