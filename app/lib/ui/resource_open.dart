/// 工作区资源的**唯一去向入口**（2026-12-29 收口，用户拍板）。
///
/// 之前「怎么打开一个路径」散在四处，新增资源类型总是漏改一处：
/// - 正文链接：`ui/workspace_link.dart` 的 `openWorkspacePath`（视频/音频/其余各自 if）
/// - 文件卡/交付卡：`ui/file_open.dart` 的 `openWorkspaceFile`（自己判 markdown）
/// - 媒体块：`ui/chat_media.dart` 的 `mediaTileKindFor`（自己判 image/video/audio）
/// - 文本查看页兜底：`ui/md_viewer.dart`（自己再判一次音视频）
///
/// 现在统一为：**先问 [resourceKindOf] 得到 [ResourceKind]，再按种类选动作**：
/// - image → 全屏看图（字节走磁盘缓存 [loadWorkspaceImageBytesCached]）；
/// - markdown / text → App 内 [MdViewerPage] 渲染（纯文本也可读）；
/// - video / audio → 能内嵌播放（[inlineVideoEnabled]）进 [FullscreenVideoPage] /
///   [FullscreenAudioPage] 边下边播；桌面不能播时退回系统「打开方式」；
/// - other → `resolve + readFileBytes + openFile`，没有可打开的应用则转分享。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/asset_cache.dart';
import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/large_file_download.dart';
import '../bridge/media.dart';
import '../bridge/platform.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';
import 'file_open.dart';
import 'file_ops_actions.dart' show formatFileBytes;
import 'image_viewer.dart';
import 'md_viewer.dart';
import 'media_audio.dart';
import 'media_fullscreen.dart';
import 'media_player.dart';

/// 打开一个工作区资源（正文链接 / 文件卡 / 交付卡共用）。
///
/// [path] 可以是绝对路径、`file://` 或相对会话 cwd 的路径（[cwd] 给出时补全）；
/// [name] 是显示名（缺省取路径末段）；[mediaType] 是桥给的 MIME（有就优先）。
Future<void> openResource(
  BuildContext context, {
  required GatewayClient gateway,
  required String path,
  required DsColors colors,
  String? name,
  String? cwd,
  String? mediaType,
  int? maxBytes,
}) async {
  final absolute = absolutizeWorkspacePath(path, cwd);
  final title = (name == null || name.trim().isEmpty) ? baseNameOf(absolute) : name;
  final kind = resourceKindOf(absolute, name: title, mediaType: mediaType);
  DshLog.w('resource open: ${kind.name} $title <- $absolute');

  switch (kind) {
    case ResourceKind.image:
      await _openImage(context, gateway, absolute, title);
    case ResourceKind.markdown:
    case ResourceKind.text:
      if (!context.mounted) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => MdViewerPage(
            gateway: gateway,
            absolutePath: absolute,
            title: title,
            colors: colors,
          ),
        ),
      );
    case ResourceKind.video:
      if (inlineVideoEnabled) {
        if (!context.mounted) return;
        await Navigator.push<void>(
          context,
          MaterialPageRoute<void>(
            builder: (_) => FullscreenVideoPage(
              block: ContentMediaRef(
                mediaType: _mimeOf(absolute, title, mediaType),
                path: absolute,
                name: title,
              ),
              resolver: gatewayMediaSource(gateway),
              colors: colors,
            ),
          ),
        );
        return;
      }
      await _openWithSystem(context, gateway, absolute, title, maxBytes);
    case ResourceKind.audio:
      if (inlineVideoEnabled) {
        if (!context.mounted) return;
        await Navigator.push<void>(
          context,
          MaterialPageRoute<void>(
            builder: (_) => FullscreenAudioPage(
              block: ContentMediaRef(
                mediaType: _mimeOf(absolute, title, mediaType),
                path: absolute,
                name: title,
              ),
              resolver: gatewayMediaSource(gateway),
              colors: colors,
            ),
          ),
        );
        return;
      }
      await _openWithSystem(context, gateway, absolute, title, maxBytes);
    case ResourceKind.other:
      await _openWithSystem(context, gateway, absolute, title, maxBytes);
  }
}

/// 播放器需要的 MIME：桥给的优先，其次显示名，再其次路径末段。
String _mimeOf(String absolute, String title, String? mediaType) {
  final given = (mediaType ?? '').trim();
  if (given.isNotEmpty && given != 'application/octet-stream') return given;
  final byTitle = mediaTypeForName(title);
  if (byTitle != 'application/octet-stream') return byTitle;
  return mediaTypeForName(baseNameOf(absolute));
}

Future<void> _openImage(
  BuildContext context,
  GatewayClient gateway,
  String absolute,
  String title,
) async {
  try {
    final bytes = await loadWorkspaceImageBytesCached(gateway, absolute);
    if (!context.mounted) return;
    await openImageViewer(context, bytes: bytes);
  } on Exception {
    if (!context.mounted) return;
    // 手机端只弹一条，不打断阅读。
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(L10n.tr('ui-misc.s31', {'name': title}))),
    );
  }
}

/// 交给系统「打开方式」：整份字节读进内存再交原生写缓存。
///
/// 系统没有可打开的应用时，退回「分享真文件」而不是死交互；
/// 分享也不可用时只提示，不抛异常。
Future<void> _openWithSystem(
  BuildContext context,
  GatewayClient gateway,
  String absolute,
  String name,
  int? maxBytes,
) async {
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
    final size = resolved.size;
    if (maxBytes != null && size != null && size > maxBytes) {
      _warn(messenger, L10n.tr('ui-misc.s41', {'mb': _mb(size)}));
      return;
    }
    if (isLargeWorkspaceFile(resolved)) {
      // 大文件：分块落盘 + 断点续传，下完按路径交系统（字节不进内存）。
      DshLog.w('resource open large: $name size=$size -> large channel');
      final how = await deliverLargeWorkspaceFile(
        messenger: messenger,
        gateway: gateway,
        resolved: resolved,
        name: name,
        forShare: false,
      );
      if (how != LargeDelivery.failed) return;
      if (!messenger.mounted) return;
      final ok = await DshPlatform.share(absolute);
      _warn(
        messenger,
        ok ? '没有可打开此文件的应用，已改为分享路径' : L10n.tr('ui-misc.s35'),
      );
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
      'resource open result: $name opened=$opened '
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
  } on LargeFileDownloadInterrupted catch (e) {
    DshLog.w('resource open interrupted at ${e.received}/${e.total}: $e <- $absolute');
    _warn(
      messenger,
      '下载中断（已保留 ${formatFileBytes(e.received)}），再点一次接着下',
    );
  } on RequestException catch (e) {
    // 带上 message：光说「文件读取失败」看不出是路径不在根内、还是 400 相对路径。
    DshLog.w('resource open failed: ${e.code} ${e.message} <- $absolute');
    _warn(messenger, '文件读取失败：${e.message}');
  } on Exception catch (e) {
    DshLog.w('resource open threw: $e <- $absolute');
    _warn(messenger, '打开失败');
  }
}

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(0);

void _warn(ScaffoldMessengerState messenger, String text) {
  if (!messenger.mounted) return;
  // 「正在打开…」还挂着时先把带走，否则提示排队等它 30s 才出得来。
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
