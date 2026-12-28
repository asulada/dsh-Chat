/// 媒体播放的核心：地址解析、平台闸、控制器启动。
///
/// ## 为什么不下载整段字节
///
/// 图片是「取回来再解码」，视频不一样：桥的
/// `GET /api/v1/roots/{rootId}/content` 支持 `Range`（回 206 + `Content-Range`
/// + `ETag`，边读边发），所以播放器直接拿这个 URL 边下边播。把几百 MB 读进
/// 内存再播既慢又会把手机打爆——[maxMediaFetchBytes] 只服务图片。
///
/// ## 平台口径（2026-12-09）
///
/// - Android：`video_player` 走 ExoPlayer；纹理失败时可换 platformView（见
///   [openMediaController]）。
/// - iOS：`video_player_avfoundation` 可用（钉 2.12.1，见 pubspec 注释），只有纹理。
/// - 鸿蒙：CPF `video_player_ohos`（Flutter Texture）接管；`inlineVideoSupported`
///   只在这里判一次。加平台就改这里，别在 UI 里散落判据。
///
/// ## Token 怎么过去
///
/// 播放地址就是 content 端点，鉴权和 REST 一样是 `Authorization: Bearer`。
/// `VideoPlayerController.networkUrl` 支持 `httpHeaders`，凭证跟请求头走，
/// 不进 URL（会落日志）。
///
/// 具体界面在 [DsVideoTile]（`media_video_tile.dart`）、
/// `FullscreenVideoPage`（`media_fullscreen.dart`）、
/// `FullscreenAudioPage`（`media_audio.dart`）。
library;

import 'dart:async' show TimeoutException;
import 'dart:io' show Platform;

import 'package:flutter/services.dart' show PlatformException;
import 'package:video_player/video_player.dart';

import '../bridge/asset_cache.dart';
import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../bridge/video_cache.dart';
import '../design/l10n.dart';
import 'image_load_limiter.dart';

/// 首帧预览同时初始化的上限：解码器/硬件解码槽有限，一屏多条视频不能全起。
const int videoPreviewMaxConcurrent = 2;

/// 首帧预览的并发闸（FIFO，靠上的先出首帧；复用图片取字节的并发闸）。
/// 用户点按播放/重试直接走 [openMediaController]，不排这道闸。
final ImageLoadLimiter videoPreviewLimiter = ImageLoadLimiter(
  maxConcurrent: videoPreviewMaxConcurrent,
);

/// 一次播放需要的全部材料：地址 + 请求头。
class MediaSource {
  const MediaSource({required this.uri, this.headers = const {}, this.direct});

  final Uri uri;
  final Map<String, String> headers;

  /// 走本机缓存代理（loopback）时，桥的原始地址 + 鉴权头。
  ///
  /// 代理初始化卡死时按它直连兜底；没走代理就是 null。
  final MediaSource? direct;
}

/// 单次 `initialize()` 的看门狗：超时就弃掉这条控制器换下一种地址。
///
/// 2026-12-26 真机：点视频名一直转圈、整页不发一条日志——原生 ExoPlayer
/// 既不 READY 也不报错时 `initialize()` 永不完成，Dart 侧没有任何超时。
/// 原生读超时是 8s，正常初始化远早于此；10s 只为兜住「事件丢了/挂住」。
const Duration mediaInitTimeout = Duration(seconds: 10);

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
/// 2026-12-09 起三端都开：鸿蒙由 CPF 维护的 `video_player_ohos`
/// （`packages/video_player/video_player_ohos`，走 Flutter Texture）接管，
/// 与 Android/iOS 同一套 `VideoPlayerController`。
bool inlineVideoSupported(String operatingSystem, {required bool hasResolver}) {
  return hasResolver &&
      (operatingSystem == 'android' ||
          operatingSystem == 'ios' ||
          operatingSystem == 'ohos');
}

/// 当前进程能不能播视频（UI 层用它决定「出播放器还是出文件行」）。
bool get inlineVideoEnabled =>
    inlineVideoSupported(Platform.operatingSystem, hasResolver: true);

/// 默认解析器：绝对路径 → 授权根内相对路径 → content 端点 URL + Bearer 头。
MediaSourceResolver gatewayMediaSource(GatewayClient gateway) {
  return (ContentMediaRef ref) async {
    final token = gateway.token;
    if (token == null || token.isEmpty) {
      throw RequestException('NO_TOKEN', L10n.tr('chatrender.s160'));
    }
    final resolved = await gatewayResolvePath(gateway, ref.path);
    final upstream = MediaSource(
      uri: mediaContentUri(gateway.baseUrl, resolved.rootId, resolved.path),
      headers: {'Authorization': 'Bearer $token'},
    );
    final cache = AssetCache.instance;
    if (!AssetCache.enabled || cache == null) return upstream;
    try {
      final proxy = await VideoStreamCache.shared(cache.dir);
      final local = await proxy.attach(
        path: ref.path,
        etag: weakEtagOf(resolved),
        size: resolved.size,
        contentType: resolved.contentType ?? ref.mediaType,
        upstream: upstream.uri,
        headers: upstream.headers,
      );
      if (local != null) return MediaSource(uri: local, direct: upstream);
    } catch (e) {
      DshLog.w('video cache fallback: $e');
    }
    return upstream;
  };
}

/// 原生异常的可读描述（日志用，不含 token）。
String describeMediaError(Object e) =>
    e is PlatformException ? '${e.code} | ${e.message} | ${e.details}' : '$e';

/// 打开一个已解析的媒体地址，返回**已 initialize** 的控制器。
///
/// ## 顺序是「纹理优先，失败才 platformView」——不能反过来
///
/// Android 的 platformView 实现（`video_player_android` 2.13.0 的
/// `PlatformViewExoPlayerEventListener.sendInitialized`）直接从
/// `exoPlayer.videoFormat` 取宽高，`videoFormat == null` 时**在原生主线程抛
/// `IllegalStateException: sendInitialized called with no video playing`**。
/// 这个异常没有任何 Dart 侧 try/catch 接得住，进程当场退出：
/// 2026-12-09 真机（JEF-AN20）点 mp3 文件卡闪退，根因就是它。
///
/// 纯音频（mp3/m4a/wav…）和「只有音轨的 mp4 容器」都没有 videoFormat，
/// 所以绝不能走 platformView。纹理路径取的是 `exoPlayer.videoSize`
/// （`TextureExoPlayerEventListener.sendInitialized`），宽高为 0 也安全，
/// 音频能正常播。
///
/// 反过来，纹理真的初始化失败（华为兼容层实测 `setPortMode DynamicANWBuffer
/// failed`）说明容器里确实有视频轨，此时 platformView 的 `videoFormat` 必然
/// 非空，换过去才安全。iOS/鸿蒙没有 platformView 兜底（[allowPlatformView]）。
/// 兜底直连地址：先试 [source]（可能是本机代理），不行再试 [MediaSource.direct]。
///
/// - 初始化**报错**：沿用原口径，纹理失败才换 platformView（那说明容器里确有
///   视频轨）；整组都失败再换直连地址。
/// - 初始化**超时**（[mediaInitTimeout]）：不据此换 platformView（没确认有视频轨
///   就换过去会在原生主线程抛 `sendInitialized called with no video playing`），
///   直接换下一种地址；直连是最后一种时抛超时。
Future<VideoPlayerController> openMediaController(
  MediaSource source, {
  required String label,
  bool? allowPlatformView,
}) async {
  final fallback = allowPlatformView ?? Platform.isAndroid;
  Object? firstError;
  final candidates = <MediaSource>[
    source,
    if (source.direct != null) source.direct!,
  ];
  for (final candidate in candidates) {
    for (final type in <VideoViewType>[
      VideoViewType.textureView,
      if (fallback) VideoViewType.platformView,
    ]) {
      final controller = VideoPlayerController.networkUrl(
        candidate.uri,
        httpHeaders: candidate.headers,
        viewType: type,
      );
      final watch = Stopwatch()..start();
      try {
        await controller.initialize().timeout(mediaInitTimeout);
        DshLog.w(
          'media ready ($type): $label ${watch.elapsedMilliseconds}ms '
          'uri=${candidate.uri}',
        );
        return controller;
      } on TimeoutException catch (e) {
        firstError ??= e;
        DshLog.w(
          'media init timed out ($type): $label ${describeMediaError(e)} '
          'uri=${candidate.uri}',
        );
        await _disposeQuietly(controller);
        break;
      } catch (e) {
        firstError ??= e;
        DshLog.w(
          'media init failed ($type): $label ${describeMediaError(e)} '
          'uri=${candidate.uri}',
        );
        await _disposeQuietly(controller);
      }
    }
  }
  throw firstError ?? StateError('media init failed: $label');
}

/// 弃掉没建成的控制器；`dispose()` 本身可能等不到创建完成，最多等 2s。
Future<void> _disposeQuietly(VideoPlayerController controller) async {
  try {
    await controller.dispose().timeout(const Duration(seconds: 2));
  } catch (_) {
    // 初始化挂住时 dispose 可能永远不完成：尽力而为，不等它。
  }
}

/// `m:ss` / `h:mm:ss`。播放器不显示毫秒，够用即可。
String mediaClock(Duration value) {
  final total = value.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(hours > 0 ? 2 : 1, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}
