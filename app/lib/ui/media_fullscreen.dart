/// 全屏播放页（内嵌解码失败时的兜底，也适合手机小屏看长视频）。
///
/// 与内嵌 `DsVideoTile` 共用 [openMediaController] 的启动顺序：纹理优先，
/// Android 纹理失败再换 platformView。**不要在这里硬写 platformView**——
/// 纯音频/无视频轨的容器会让 `video_player_android` 的原生监听器直接抛
/// `sendInitialized called with no video playing` 并整进程退出（2026-12-09
/// 真机 mp3 闪退的事故线）。音频请走 `FullscreenAudioPage`。
///
/// 从内嵌点全屏时传入已经初始化的 [controller]：全屏直接复用同一条流，
/// 不再重新解析/重新下载、不占第二个解码器；只有内嵌解码失败（没有控制器）
/// 才自己从 [resolver] 起步。全屏按视频宽高强制横/竖屏，退出时恢复。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart'
    show DeviceOrientation, MethodChannel, SystemChrome, SystemUiMode;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'file_actions.dart';
import 'media_player.dart';

const MethodChannel _systemUiChannel = MethodChannel('dsh/system_ui');

/// 进入/退出全屏视频时隐藏/恢复系统栏（状态栏与导航栏）。
///
/// Android 不能只靠 `SystemChrome`：targetSdk 36 起系统忽略 Flutter 引擎用的旧
/// `SYSTEM_UI_FLAG_FULLSCREEN`，必须走原生 `WindowInsetsControllerCompat`
/// （`app/android/.../SystemUiChannel.kt`）。iOS/鸿蒙仍用 Flutter 系统栏通道。
/// [androidNative] 仅测试用：真实运行时恒由当前平台决定。
Future<void> applyFullscreenSystemUi(
  bool enabled, {
  bool? androidNative,
}) async {
  try {
    final native =
        androidNative ?? (defaultTargetPlatform == TargetPlatform.android);
    if (native) {
      await _systemUiChannel.invokeMethod<void>('setFullscreen', {
        'enabled': enabled,
      });
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
  } on Exception catch (e) {
    DshLog.w('fullscreen system ui failed: $enabled $e');
  }
}

/// 返回时 `pop(true)`，调用方据此保留「点按重新全屏」的入口。
class FullscreenVideoPage extends StatefulWidget {
  const FullscreenVideoPage({
    super.key,
    required this.block,
    required this.resolver,
    required this.colors,
    this.controller,
    this.source,
  });

  final ContentMediaRef block;
  final MediaSourceResolver resolver;
  final DsColors colors;

  /// 内嵌已初始化的控制器：全屏复用同一条流，不重新下载。
  /// 借用方不负责 dispose（归内嵌 tile）。
  final VideoPlayerController? controller;

  /// 与 [controller] 配套的已解析地址（文件操作菜单用）。
  final MediaSource? source;

  @override
  State<FullscreenVideoPage> createState() => _FullscreenVideoPageState();
}

class _FullscreenVideoPageState extends State<FullscreenVideoPage> {
  VideoPlayerController? _controller;
  MediaSource? _source;
  String? _error;
  bool _loading = true;

  /// 控制器是外部借来的：退出时不能 dispose 它。
  bool _borrowed = false;

  /// 已经按视频方向设过屏幕方向：退出时才需要恢复。
  bool _orientationApplied = false;

  /// 控制层（标题栏 / 进度条 / 播放键）是否可见：播放中 3 秒后自动收起，
  /// 点画面切换显隐（不直接暂停/播放）。暂停时保持可见。
  bool _controlsVisible = true;
  bool _wasPlaying = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    unawaited(applyFullscreenSystemUi(true));
    final shared = widget.controller;
    if (shared != null && shared.value.isInitialized) {
      _borrowed = true;
      _controller = shared;
      _source = widget.source;
      _loading = false;
      _wasPlaying = shared.value.isPlaying;
      shared.addListener(_onTick);
      if (_wasPlaying) _scheduleHide();
      _beginPlayback(shared);
    } else {
      _start();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    final controller = _controller;
    controller?.removeListener(_onTick);
    if (!_borrowed) controller?.dispose();
    if (_orientationApplied) _restoreOrientation();
    unawaited(applyFullscreenSystemUi(false));
    super.dispose();
  }

  /// 控制器每 100ms 报一次进度：这里只在「播放/暂停翻转」时动控制层显隐，
  /// 进度条与时间交给各自的 ValueListenableBuilder，别整页 setState。
  void _onTick() {
    final controller = _controller;
    if (controller == null) return;
    final playing = controller.value.isPlaying;
    if (playing == _wasPlaying) return;
    _wasPlaying = playing;
    if (!mounted) return;
    if (playing) {
      _scheduleHide();
    } else {
      _hideTimer?.cancel();
      if (!_controlsVisible) setState(() => _controlsVisible = true);
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    final controller = _controller;
    if (controller == null || !controller.value.isPlaying) return;
    _hideTimer = Timer(DsMotion.mediaControlsAutoHide, () {
      if (!mounted) return;
      final current = _controller;
      if (current == null || !current.value.isPlaying) return;
      if (_controlsVisible) setState(() => _controlsVisible = false);
    });
  }

  /// 点画面中间切换播放/暂停；点在其余区域只切换控制层显隐。
  void _onSurfaceTapUp(TapUpDetails details, Size surfaceSize) {
    final center = Offset(surfaceSize.width / 2, surfaceSize.height / 2);
    final radius = math.min(surfaceSize.width, surfaceSize.height) * 0.22;
    if ((details.localPosition - center).distance <= radius) {
      _toggle();
    } else {
      _toggleControls();
    }
  }

  void _toggleControls() {
    if (_controlsVisible) {
      _hideTimer?.cancel();
      setState(() => _controlsVisible = false);
    } else {
      setState(() => _controlsVisible = true);
      _scheduleHide();
    }
  }

  void _holdControls(PointerDownEvent _) => _hideTimer?.cancel();
  void _releaseControls(PointerUpEvent _) => _scheduleHide();
  void _cancelControls(PointerCancelEvent _) => _scheduleHide();

  Widget _controlsLayer(Widget child) {
    return AnimatedOpacity(
      opacity: _controlsVisible ? 1 : 0,
      duration: DsMotion.mediaControlsFade,
      child: IgnorePointer(
        ignoring: !_controlsVisible,
        child: Listener(
          onPointerDown: _holdControls,
          onPointerUp: _releaseControls,
          onPointerCancel: _cancelControls,
          child: child,
        ),
      ),
    );
  }

  /// 屏幕方向跟视频走：宽 > 高 横屏，否则竖屏；视频尺寸拿不到时按比例猜。
  Future<void> _applyOrientation(VideoPlayerController controller) async {
    final value = controller.value;
    final size = value.size;
    final landscape = size.width > 0 && size.height > 0
        ? size.width >= size.height
        : value.aspectRatio >= 1;
    try {
      await SystemChrome.setPreferredOrientations(
        landscape
            ? const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : const [DeviceOrientation.portraitUp],
      );
      _orientationApplied = true;
    } on Exception catch (e) {
      DshLog.w('fullscreen orientation failed: $e');
    }
  }

  Future<void> _restoreOrientation() async {
    try {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } on Exception catch (e) {
      DshLog.w('fullscreen orientation restore failed: $e');
    }
  }

  /// 控制器就绪后：转屏和起播并行（先等转屏完成再 play 会多等一个转屏往返），
  /// 进了全屏就是要看，从当前进度接着播。
  Future<void> _beginPlayback(VideoPlayerController controller) async {
    final orientation = _applyOrientation(controller);
    if (!controller.value.isPlaying) {
      try {
        if (controller.value.position >= controller.value.duration) {
          await controller.seekTo(Duration.zero);
        }
        await controller.play();
        _scheduleHide();
      } catch (e) {
        DshLog.w(
          'video fullscreen play failed: ${widget.block.name} '
          '${describeMediaError(e)}',
        );
      }
    }
    await orientation;
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    Uri? uri;
    try {
      final source = await widget.resolver(widget.block);
      uri = source.uri;
      _source = source;
      final controller = await openMediaController(
        source,
        label: widget.block.name,
        // 音频没有视频轨：platformView 兜底在原生理层会抛异常，别试。
        allowPlatformView: widget.block.isAudio ? false : null,
      );
      if (!mounted) {
        await controller.dispose();
        return;
      }
      controller.addListener(_onTick);
      setState(() {
        _controller = controller;
        _loading = false;
      });
      await _beginPlayback(controller);
    } catch (e) {
      DshLog.w(
        'video fullscreen failed: ${widget.block.name} '
        '${describeMediaError(e)} uri=$uri',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is RequestException ? e.message : L10n.tr('chatrender.s5');
      });
    }
  }

  Future<void> _toggle() async {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isPlaying) {
      _hideTimer?.cancel();
      await controller.pause();
    } else {
      if (controller.value.position >= controller.value.duration) {
        await controller.seekTo(Duration.zero);
      }
      await controller.play();
      _scheduleHide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 转圈/报错都按整屏中心定位（不再被顶部标题栏挤得偏下）。
          Positioned.fill(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  )
                : (!ready ? _errorView() : _videoView(controller)),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ready ? _controlsLayer(_topBar()) : _topBar(),
          ),
        ],
      ),
    );
  }

  Widget _topBar() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x99000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back, color: Colors.white),
              ),
              Expanded(
                child: Text(
                  widget.block.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.base.copyWith(color: Colors.white),
                ),
              ),
              DshFileActions(
                name: widget.block.name,
                mime: widget.block.mediaType,
                source: _source,
                iconColor: Colors.white,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: Colors.white, size: 40),
          const SizedBox(height: 12),
          Text(
            _error ?? L10n.tr('chatrender.s5'),
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 16),
          TextButton(
            onPressed: _start,
            child: Text(L10n.tr('chatrender.s2')),
          ),
        ],
      ),
    );
  }

  Widget _videoView(VideoPlayerController controller) {
    return Stack(
      fit: StackFit.expand,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final surfaceSize = constraints.biggest;
            return GestureDetector(
              key: const ValueKey('fullscreen-surface'),
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) => _onSurfaceTapUp(details, surfaceSize),
              child: Center(
                child: AspectRatio(
                  aspectRatio: controller.value.aspectRatio,
                  child: VideoPlayer(controller),
                ),
              ),
            );
          },
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _controlsLayer(_bottomBar(controller)),
        ),
      ],
    );
  }

  Widget _bottomBar(VideoPlayerController controller) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, _) => IconButton(
                onPressed: _toggle,
                icon: Icon(
                  value.isPlaying ? Icons.pause : Icons.play_arrow,
                  color: Colors.white,
                ),
              ),
            ),
            Expanded(
              child: VideoProgressIndicator(
                controller,
                allowScrubbing: true,
                colors: const VideoProgressColors(
                  playedColor: Colors.white,
                  bufferedColor: Colors.white24,
                  backgroundColor: Colors.white12,
                ),
              ),
            ),
            const SizedBox(width: 12),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, _) => Text(
                '${mediaClock(value.position)} / '
                '${mediaClock(value.duration)}',
                style: DsTypography.caption.copyWith(color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
