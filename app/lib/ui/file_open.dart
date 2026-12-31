/// 会话工作区文件的路径补全与分享（打开入口见 `ui/resource_open.dart`）。
///
/// 2026-12-29 收口：原先这里的 `openWorkspaceFile` 与 `ui/workspace_link.dart`
/// 的 `openWorkspacePath` 各带一套「按扩展名分流」，现在都改调唯一入口
/// `openResource`（判据在 `bridge/media.dart` 的 `resourceKindOf`）。
/// 本文件只留两件共用的事：相对路径按 cwd 补全、分享真文件本体。
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../bridge/dlog.dart';
import '../bridge/download_center.dart';
import '../bridge/gateway.dart';
import '../bridge/large_file_download.dart';
import '../bridge/platform.dart';
import '../design/app_settings.dart';
import '../design/l10n.dart';
import 'file_ops_actions.dart' show formatFileBytes;

/// 大文件判定：Android 原生按路径打开/分享已接入，且远端给了大小并超过设置阈值。
///
/// 非 Android（iOS/鸿蒙/桌面）没有 `openFilePath`/`shareFilePath` 通道，
/// 仍走原来的读字节路径；没解析出大小（`size == null`）也不猜。
bool isLargeWorkspaceFile(ResolvedFile resolved) =>
    Platform.isAndroid &&
    resolved.size != null &&
    resolved.size! > appSettings.largeFileThresholdBytes;

/// 大文件怎么交到系统手里的结果。
enum LargeDelivery { opened, shared, failed }

/// 大文件交付（2026-12-31）：分块落盘 + 断点续传（`bridge/large_file_download.dart`），
/// 下完只把路径经 `openFilePath`/`shareFilePath` 交给系统，字节不再过平台通道。
///
/// [forShare] 为真只分享；为假先打开，没有可打开的应用再转分享。
/// 进度写进当前 SnackBar（30s 常驻，按 2% 或 400ms 节流）。
Future<LargeDelivery> deliverLargeWorkspaceFile({
  required ScaffoldMessengerState messenger,
  required GatewayClient gateway,
  required ResolvedFile resolved,
  required String name,
  required bool forShare,
}) async {
  var lastPct = -1;
  var lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  // 登记到 DownloadCenter：下载管理页能看到这条任务并暂停/继续/删除（2026-12-31）。
  final result = await DownloadCenter.instance.start(
    gateway: gateway,
    rootId: resolved.rootId,
    wirePath: resolved.path,
    name: name,
    mime: resolved.contentType,
    expectedBytes: resolved.size,
    onProgress: (got, total) {
      final now = DateTime.now();
      final pct = total != null && total > 0 ? got * 100 ~/ total : -1;
      final due = pct < 0
          ? now.difference(lastAt).inMilliseconds >= 400
          : (lastPct < 0 || pct - lastPct >= 2 || pct == 100);
      if (!due || (pct >= 0 && pct == lastPct)) return;
      lastPct = pct;
      lastAt = now;
      if (!messenger.mounted) return;
      final label = total != null && total > 0
          ? '正在下载 $name $pct%（${formatFileBytes(got)} / ${formatFileBytes(total)}）'
          : '正在下载 $name（${formatFileBytes(got)}）';
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(label), duration: const Duration(seconds: 30)),
        );
    },
  );
  final mime = resolved.contentType;
  if (!forShare) {
    final opened = await DshPlatform.openFilePath(
      path: result.file.path,
      mime: mime,
    );
    if (opened) {
      if (messenger.mounted) messenger.hideCurrentSnackBar();
      return LargeDelivery.opened;
    }
  }
  final shared = await DshPlatform.shareFilePath(
    path: result.file.path,
    mime: mime,
  );
  if (messenger.mounted) messenger.hideCurrentSnackBar();
  return shared ? LargeDelivery.shared : LargeDelivery.failed;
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
    if (isLargeWorkspaceFile(resolved)) {
      final how = await deliverLargeWorkspaceFile(
        messenger: messenger,
        gateway: gateway,
        resolved: resolved,
        name: name,
        forShare: true,
      );
      if (how != LargeDelivery.failed) return;
      await _fallbackSharePath(messenger, path, '当前平台不支持文件分享，已改为分享路径');
      return;
    }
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
  } on LargeFileDownloadInterrupted catch (e) {
    DshLog.w('file share interrupted at ${e.received}/${e.total}: $e <- $path');
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '下载中断（已保留 ${formatFileBytes(e.received)}），再点一次接着下',
          ),
        ),
      );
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
