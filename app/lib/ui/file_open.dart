/// 会话工作区文件的「打开 / 预览 / 分享」共用入口。
///
/// 产物卡（ArtifactCard）与交付卡（DeliverablesCard）都从桥的 REST
/// 文件面取字节：resolve 拿 rootId/contentType，readContent 拿字节，
/// 再交给系统查看器或系统分享。Markdown 走 App 内全屏渲染页。
///
/// 这里刻意收成一处：两套卡片的打开链此前各写一遍，行为已经出现分叉
/// （交付卡能打开、产物卡只能复制路径），再复制第三份只会继续漂移。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../bridge/platform.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'md_viewer.dart';
import 'media_audio.dart';
import 'media_fullscreen.dart';
import 'media_player.dart';

bool _isMarkdown(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.md') || lower.endsWith('.markdown');
}

/// 打开文件：md 进 App 内渲染页；视频/音频进 App 内播放页；其他交给系统「打开方式」。
///
/// 系统没有可打开的应用时，退回「分享真文件」而不是死交互；
/// 分享也不可用时只提示，不抛异常。
Future<void> openWorkspaceFile(
  BuildContext context, {
  required GatewayClient gateway,
  required String path,
  required String name,
  required DsColors colors,
  String? cwd,
  int? maxBytes,
}) async {
  // 交付卡/产物卡里的路径可能是**相对会话 cwd** 的（内核 present 工具常这么给），
  // 而 `/roots/resolve` 只收绝对路径 —— 相对路径会 400 `PATH_NOT_ABSOLUTE`，
  // 真机上表现为点开就「文件读取失败」（2026-12-01）。先补全再问桥。
  final absolute = absolutizeWorkspacePath(path, cwd);
  DshLog.w('file open: $name <- $absolute');
  if (_isMarkdown(absolute)) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => MdViewerPage(
          gateway: gateway,
          absolutePath: absolute,
          title: name,
          colors: colors,
        ),
      ),
    );
    return;
  }
  // 视频/音频一律先进 App 内播放页（content 端点边下边播）：
  // ① 系统「打开方式」要把整份字节读进内存、写进 cacheDir 再交给别的应用，
  //    大视频直接把桥+手机内存吃掉；鸿蒙上华为视频对沙箱 file:// 还会
  //    `jumpToVideoPlayer fail`，用户体验就是「点了没反应」。
  // ② 三端内嵌播放器已统一走 video_player（鸿蒙是 CPF video_player_ohos），
  //    没必要再各自维护一条系统播放链路。
  // ③ 音频必须进**音频页**：视频页在 Android 的兜底是 platformView，纯音频
  //    没有视频轨，video_player_android 的原生监听器会抛未捕获异常直接闪退
  //    （2026-12-09 真机 mp3 事故）。
  var mediaType = mediaTypeForName(name);
  // 显示名可能不带扩展名（个别卡片只传了标题），退回按路径末段判一次。
  if (mediaType == 'application/octet-stream') {
    mediaType = mediaTypeForName(baseNameOf(absolute));
  }
  if (inlineVideoEnabled && mediaType.startsWith('audio/')) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FullscreenAudioPage(
          block: ContentMediaRef(mediaType: mediaType, path: absolute, name: name),
          resolver: gatewayMediaSource(gateway),
          colors: colors,
        ),
      ),
    );
    return;
  }
  if (inlineVideoEnabled && mediaType.startsWith('video/')) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FullscreenVideoPage(
          block: ContentMediaRef(mediaType: mediaType, path: absolute, name: name),
          resolver: gatewayMediaSource(gateway),
          colors: colors,
        ),
      ),
    );
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  // 读字节是一整趟网络往返（大文件更久，HTTP 超时 30s），点下去到系统界面弹出来
  // 之间不能一片安静 —— 2026-12-05 真机反馈就是「点了没反应」。
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('正在打开 $name…'),
        duration: const Duration(seconds: 30),
      ),
    );
  try {
    final resolved = await gatewayResolvePath(gateway, absolute);
    // 这条路把整份字节读进内存再交给原生写缓存（`DshPlatform.openFile` 的
    // 契约就是字节）。视频动辄上百 MB，超过上限宁可不打开，也不要先把
    // 桥和手机内存一起吃掉 —— 提示比闪退好。
    final size = resolved.size;
    if (maxBytes != null && size != null && size > maxBytes) {
      _warn(messenger, L10n.tr('ui-misc.s41', {'mb': _mb(size)}));
      return;
    }
    final bytes = await gatewayReadFileBytes(
      gateway,
      resolved.rootId,
      resolved.path,
    );
    final opened = await DshPlatform.openFile(
      name: name,
      bytes: bytes,
      mime: resolved.contentType,
    );
    DshLog.w(
      'file open result: $name opened=$opened '
      'mime=${resolved.contentType} bytes=${bytes.length}',
    );
    if (opened) {
      messenger.hideCurrentSnackBar();
      return;
    }
    if (!context.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('没有可打开此文件的应用，改为分享')),
      );
    await shareWorkspaceFile(
      context,
      gateway: gateway,
      path: absolute,
      name: name,
    );
  } on RequestException catch (e) {
    // 带上 message：光说「文件读取失败」看不出是路径不在根内、还是 400 相对路径。
    DshLog.w('file open failed: ${e.code} ${e.message} <- $absolute');
    _warn(messenger, '文件读取失败：${e.message}');
  } on Exception catch (e) {
    DshLog.w('file open threw: $e <- $absolute');
    _warn(messenger, '打开失败');
  }
}

/// 把卡片里的路径补成绝对路径（桥的 `/roots/resolve` 只收绝对路径）。
String absolutizeWorkspacePath(String path, String? cwd) {
  final normalized = path.replaceAll(r'\', '/');
  final absolute =
      normalized.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(normalized);
  if (absolute) return normalized;
  if (cwd == null || cwd.isEmpty) return normalized;
  final base = cwd.replaceAll(r'\', '/').replaceAll(RegExp(r'/+$'), '');
  return '$base/$normalized';
}

/// 分享工作区文件（真文件字节，不是路径文本）。
///
/// 平台通道不支持文件分享时，退回分享路径并明确说明是路径，避免
/// 用户以为对方收到了文件。
Future<void> shareWorkspaceFile(
  BuildContext context, {
  required GatewayClient gateway,
  required String path,
  required String name,
  String? cwd,
}) async {
  final absolute = absolutizeWorkspacePath(path, cwd);
  final messenger = ScaffoldMessenger.of(context);
  // 读字节是一整趟网络往返（大文件更久，HTTP 超时 30s），点下去到系统界面弹出来
  // 之间不能一片安静 —— 2026-12-05 真机反馈就是「点了没反应」。
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('正在打开 $name…'),
        duration: const Duration(seconds: 30),
      ),
    );
  try {
    final resolved = await gatewayResolvePath(gateway, absolute);
    final bytes = await gatewayReadFileBytes(
      gateway,
      resolved.rootId,
      resolved.path,
    );
    final shared = await DshPlatform.shareFile(
      name: name,
      bytes: bytes,
      mime: resolved.contentType,
    );
    if (!messenger.mounted) return;
    if (shared) return;
    await _fallbackSharePath(messenger, path, '当前平台不支持文件分享，已改为分享路径');
  } on Exception catch (e) {
    DshLog.w('file share failed: $e <- $path');
    await _fallbackSharePath(messenger, path, '文件读取失败，已改为分享路径');
  }
}

Future<void> _fallbackSharePath(
  ScaffoldMessengerState messenger,
  String path,
  String tip,
) async {
  final ok = await DshPlatform.share(path);
  if (!messenger.mounted) return;
  messenger.showSnackBar(
    SnackBar(content: Text(ok ? tip : L10n.tr('ui-misc.s35'))),
  );
}

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(0);

void _warn(ScaffoldMessengerState messenger, String text) {
  if (!messenger.mounted) return;
  // 「正在打开…」还挂着时先把带走，否则提示排队等它 30s 才出得来。
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
