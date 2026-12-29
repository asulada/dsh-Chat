/// 会话工作区文件的路径补全与分享（打开入口见 `ui/resource_open.dart`）。
///
/// 2026-12-29 收口：原先这里的 `openWorkspaceFile` 与 `ui/workspace_link.dart`
/// 的 `openWorkspacePath` 各带一套「按扩展名分流」，现在都改调唯一入口
/// `openResource`（判据在 `bridge/media.dart` 的 `resourceKindOf`）。
/// 本文件只留两件共用的事：相对路径按 cwd 补全、分享真文件本体。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway.dart';
import '../bridge/platform.dart';
import '../design/l10n.dart';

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
