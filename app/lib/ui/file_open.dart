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
import '../bridge/platform.dart';
import '../design/tokens.dart';
import 'md_viewer.dart';

bool _isMarkdown(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.md') || lower.endsWith('.markdown');
}

/// 打开文件：md 进 App 内渲染页；其他交给系统「打开方式」。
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
}) async {
  // 交付卡/产物卡里的路径可能是**相对会话 cwd** 的（内核 present 工具常这么给），
  // 而 `/roots/resolve` 只收绝对路径 —— 相对路径会 400 `PATH_NOT_ABSOLUTE`，
  // 真机上表现为点开就「文件读取失败」（2026-12-01）。先补全再问桥。
  final absolute = absolutizeWorkspacePath(path, cwd);
  // 产物卡/交付卡的点击以前失败时只在界面上闪一句，日志里没有痕迹（2026-12-05
  // 真机「点了没反应」无从查）。这里把路径与桥返回的码记下来，诊断页能导出。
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
    final bytes =
        await gatewayReadFileBytes(gateway, resolved.rootId, resolved.path);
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
///
/// 三类输入：`D:\…`、`/…`（已是绝对）→ 只统一斜杠；`out/x.png` 这类相对路径
/// → 拼到会话 cwd 后面；没有 cwd 就原样返回（让桥给出准确的错误码）。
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
  messenger.showSnackBar(SnackBar(content: Text(ok ? tip : '分享暂不可用')));
}

void _warn(ScaffoldMessengerState messenger, String text) {
  if (!messenger.mounted) return;
  // 「正在打开…」还挂着时先把带走，否则提示排队等它 30s 才出得来。
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
