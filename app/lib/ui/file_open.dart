/// 会话工作区文件的「打开 / 预览 / 分享」共用入口。
///
/// 产物卡（ArtifactCard）与交付卡（DeliverablesCard）都从桥的 REST
/// 文件面取字节：resolve 拿 rootId/contentType，readContent 拿字节，
/// 再交给系统查看器或系统分享。Markdown 走 App 内全屏渲染页。
///
/// 这里刻意收成一处：两套卡片的打开链此前各写一遍，行为已经出现分叉
/// （交付卡能打开、产物卡只能复制路径），再复制第三份只会继续漂移。
library;

import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../bridge/gateway.dart';
import '../bridge/media.dart';
import '../bridge/platform.dart';
import '../design/tokens.dart';
import 'media_player.dart';
import 'md_viewer.dart';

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
  int? maxBytes,
}) async {
  if (_isMarkdown(path)) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => MdViewerPage(
          gateway: gateway,
          absolutePath: path,
          title: name,
          colors: colors,
        ),
      ),
    );
    return;
  }
  // 鸿蒙：系统「打开方式」要把整段字节写进缓存再交给别的应用，华为视频对
  // 沙箱 file:// 直接 `jumpToVideoPlayer fail`，用户体验就是「点了没反应」；
  // 改走 App 内播放页（content 端点边下边播）。
  // Android/iOS 的 FileProvider/UIDocumentInteractionController 一直可用，
  // **不接管**，避免把本来正常的系统打开方式换成另一条路。
  final mediaType = mediaTypeForName(name);
  if (Platform.operatingSystem == 'ohos' &&
      inlineVideoEnabled &&
      (mediaType.startsWith('video/') || mediaType.startsWith('audio/'))) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FullscreenVideoPage(
          block: ContentMediaRef(
            mediaType: mediaType,
            path: path,
            name: name,
          ),
          resolver: gatewayMediaSource(gateway),
          colors: colors,
        ),
      ),
    );
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  try {
    final resolved = await gatewayResolvePath(gateway, path);
    // 这条路把整份字节读进内存再交给原生写缓存（`DshPlatform.openFile` 的
    // 契约就是字节）。视频动辄上百 MB，超过上限宁可不打开，也不要先把
    // 桥和手机内存一起吃掉 —— 提示比闪退好。
    final size = resolved.size;
    if (maxBytes != null && size != null && size > maxBytes) {
      _warn(messenger, '文件较大（${_mb(size)} MB），不下载到本机打开');
      return;
    }
    final bytes =
        await gatewayReadFileBytes(gateway, resolved.rootId, resolved.path);
    final opened = await DshPlatform.openFile(
      name: name,
      bytes: bytes,
      mime: resolved.contentType,
    );
    if (opened) return;
    if (!context.mounted) return;
    messenger.showSnackBar(
      const SnackBar(content: Text('没有可打开此文件的应用，改为分享')),
    );
    await shareWorkspaceFile(
      context,
      gateway: gateway,
      path: path,
      name: name,
    );
  } on RequestException {
    _warn(messenger, '文件读取失败');
  } on Exception {
    _warn(messenger, '打开失败');
  }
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
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final resolved = await gatewayResolvePath(gateway, path);
    final bytes =
        await gatewayReadFileBytes(gateway, resolved.rootId, resolved.path);
    final shared = await DshPlatform.shareFile(
      name: name,
      bytes: bytes,
      mime: resolved.contentType,
    );
    if (!messenger.mounted) return;
    if (shared) return;
    await _fallbackSharePath(messenger, path, '当前平台不支持文件分享，已改为分享路径');
  } on Exception {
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
  messenger.showSnackBar(SnackBar(content: Text(ok ? tip : '分享暂不可用')));
}

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(0);

void _warn(ScaffoldMessengerState messenger, String text) {
  if (!messenger.mounted) return;
  messenger.showSnackBar(SnackBar(content: Text(text)));
}
