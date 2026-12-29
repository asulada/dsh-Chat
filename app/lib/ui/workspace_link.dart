/// 消息正文里的「链接」出口：
/// - `http/https` 交给系统浏览器（`md_view.dart` 已有逻辑，这里不重复）；
/// - 工作区文件路径（绝对路径 / 相对会话 cwd 的路径 / `file://`）→ 解析出
///   路径后统一交给 `ui/resource_open.dart` 的 `openResource`（判据与去向都在
///   那里，见 `bridge/media.dart` 的 `ResourceKind`）。
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/asset_cache.dart';
import '../bridge/media.dart';
import '../design/tokens.dart';
import 'chat_state.dart';
import 'md_image.dart';
import 'resource_open.dart';

/// 把消息里的链接解析成「可 resolve 的工作区路径」；不是文件路径就返回 null。
///
/// 判据（顺序即优先级）：
/// 1. 带 scheme（`http://` 等）→ null，交给浏览器；
/// 2. `file://` → 去掉 scheme 当前缀；
/// 3. 绝对路径（POSIX `/…`、Windows `C:\…`、UNC `\\…`）→ 直接用；
/// 4. 相对路径：**必须命中 [resourceKindOf] 的文本/视频/音频**（图片另有
///    [workspaceImagePathOf] 通道），且给了 [cwd] 才拼；
///    否则一律 null（避免把 `a/b` 这种正文片段误当文件）。
String? workspacePathOf(String raw, {String? cwd}) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  // 1) 有 scheme 但不是 file:// → 不是本模块的活。
  final scheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(text);
  String path = text;
  if (scheme != null) {
    if (scheme.group(1)!.toLowerCase() != 'file') return null;
    path = Uri.tryParse(text)?.toFilePath() ?? text.substring(7);
  }
  if (path.contains('://')) return null;

  // 反斜杠一律归一成正斜杠：桥只认正斜杠，下面的「以 / 开头 = 绝对路径」也只看
  // 正斜杠，否则 `D:\a\b.md` 会被当相对路径拼到 cwd 后面（与 md_image 同口径）。
  path = path.replaceAll('\\', '/');
  // `/d:/…` 与 `D:/…` 是同一个文件，但桥只认后者（与 md_image 同口径）。
  path = stripDriveSlash(path);

  // 去掉行尾标点（句号、逗号、右括号、引号），正文里常把路径写在句子里。
  path = path.replaceAll(
    RegExp(
      r'[.,;:)\]}'
      "'"
      r']+$',
    ),
    '',
  );
  if (path.isEmpty) return null;

  // 判据统一在 `resourceKindOf`（2026-12-29 收口）：
  // 文本（markdown/text）与视频/音频算「可打开的工作区文件」；图片走
  // `workspaceImagePathOf` 自己的通道，不算在这里。
  final kind = resourceKindOf(path);
  final openable = kind == ResourceKind.markdown ||
      kind == ResourceKind.text ||
      kind == ResourceKind.video ||
      kind == ResourceKind.audio;

  // 3) 绝对路径：POSIX `/…`、Windows `C:\…` / `C:/…`、UNC `\\…`。
  //    只要看起来有扩展名，或者本来就是绝对路径，都算。
  if (isAbsoluteWorkspacePath(path)) {
    return openable || path.contains('.') ? toWirePath(path) : null;
  }

  // 4) 相对路径：必须是认得的文本/视频/音频扩展名，且有 cwd 才能拼。
  if (!openable) return null;
  final base = cwd?.trim();
  if (base == null || base.isEmpty) return null;
  return joinWorkspacePath(base, path);
}

/// 打开正文里的工作区链接。返回 true 表示这次点击已被本模块消化。
Future<bool> openWorkspacePath(
  BuildContext context,
  ChatState state,
  String raw, {
  required DsColors colors,
}) async {
  final current = state.sessions.where((s) => s.id == state.sessionId);
  final cwd = current.isEmpty ? null : current.first.cwdAbsolute;

  // 图片链接（`[截图](app/build/shots/x.png)`）先按图片规则解析路径
  // （相对路径拼 cwd、判「是不是图片」都在 workspaceImagePathOf）。
  final imagePath = workspaceImagePathOf(raw, cwd: cwd);
  if (imagePath != null) {
    await openResource(
      context,
      gateway: state.gateway,
      path: imagePath,
      name: baseNameOf(imagePath),
      colors: colors,
      mediaType: mediaTypeForName(baseNameOf(imagePath)),
    );
    return true;
  }

  final path = workspacePathOf(raw, cwd: cwd);
  if (path == null) return false;
  if (!context.mounted) return true;
  await openResource(
    context,
    gateway: state.gateway,
    path: path,
    name: baseNameOf(path),
    colors: colors,
  );
  return true;
}

/// 当前会话的工作目录（绝对路径）；拿不到就 null。
///
/// 正文里的相对图片/文件路径都按它拼（与 [openWorkspacePath] 同一口径）。
String? sessionCwdOf(ChatState state) {
  final id = state.sessionId;
  if (id == null || id.isEmpty) return null;
  for (final s in state.sessions) {
    if (s.id != id) continue;
    final cwd = s.cwdAbsolute;
    return (cwd == null || cwd.isEmpty) ? null : cwd;
  }
  return null;
}

/// 正文图片的取字节器：绝对路径 → `roots/resolve` → `roots/{id}/content`。
///
/// 真机反馈 2026-12-03：`![](app/build/shots/x.png)` 这类工作区图片在手机上
/// 原本是灰底裂图（手机看不到宿主机的文件）。桥本来就有这两条只读端点
/// （Bearer 鉴权、限定授权根），只是渲染层从没走过 —— 这里补上。
///
/// 2026-12-08 起先过一层磁盘缓存（`bridge/asset_cache.dart`）：同一张图第二次
/// 进屏连 `resolve` 都不发，实测口径见那个文件的头注释。
Future<Uint8List> loadWorkspaceImageBytes(
  ChatState state,
  String absolutePath,
) {
  return loadWorkspaceImageBytesCached(state.gateway, absolutePath);
}
