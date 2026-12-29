/// 助手回复里的媒体块（桥 `media-blocks-v1`，2026-11-27 起）。
///
/// ## 形状（事实来源：bridge `docs/project/API.md`「助手回复里的媒体」小节
/// + `docs/api/asyncapi.yaml` 的 `MediaBlock`）
///
/// assistant/message 的 content 数组里会多出一种块：
/// `{type:'media', mediaType:'image/png', path:'D:/x/frame1s.png', name:'frame1s.png'}`。
/// 桥把助手**正文里提到的绝对路径**投影成块，历史与实时同源（实时那份在
/// `chat.message.committed`，本客户端 committed 后统一 reloadHistory，所以
/// 只走历史这一条路就够了）。
///
/// ## 三个必须知道的性质
///
/// 1. **块里没有字节**，`path` 只是提示：桥侧投影不碰文件系统（不 stat、
///    不探测），所以「存在吗、多大、能不能读」只有取字节那一步才知道 →
///    [gatewayMediaFetcher] 的两步走（`/roots/resolve` → `/roots/{rootId}/content`）。
/// 2. **块不是授权**：路径在授权根外时块照样出现，取字节回 `PATH_OUTSIDE_ROOTS`
///    （`gatewayResolvePath` 抛 `FILE_404`），界面按 [MediaLoadError] 显示原因。
/// 3. **未知 mediaType 别当错误**：老桥/新类型都按 [ContentMediaRef.isImage]
///    分类，非图片一律降级成「文件行」，不崩不空。
library;

import '../design/l10n.dart';

/// 一条媒体块。
/// 正文里 markdown 图片语法指向的目标（`![alt](D:\\a\\b.png)` 里的 `D:\\a\\b.png`）。
///
/// 为什么需要它：桥的媒体块只带「这条消息附了哪些媒体」，不带「在正文哪个位置」，
/// 所以「原位显示」只能在渲染时把正文里的目标与块对上 —— 比的是归一后的路径
/// （见 [normalizeMediaPath]）。**只认 markdown 图片语法**：裸路径没法可靠区分
/// 「想显示」和「只是提到」。
List<String> markdownImageTargets(String text) {
  final targets = <String>[];
  for (final match in _markdownImagePattern.allMatches(text)) {
    // 尖括号写法落在 group(1)，裸写法落在 group(2)。
    final target = (match.group(1) ?? match.group(2))?.trim();
    if (target == null || target.isEmpty) continue;
    targets.add(target);
  }
  return targets;
}

final RegExp _markdownImagePattern = RegExp(
  // 两种写法都要认：`![](D:\a b\x.png)`（尖括号里允许空格）与 `![](D:/a/x.png)`。
  r'!\[[^\]]*\]\(\s*(?:<([^>]*)>|([^)\s]+))',
);

/// 路径比较口径：统一正斜杠（Windows 的 `D:\a` 与 wire 里的 `D:/a` 是同一路径）。
String normalizeMediaPath(String path) => path.replaceAll('\\', '/');

/// 资源种类：客户端「一个工作区路径该怎么打开/渲染」的**唯一判据**（2026-12-29 收口）。
///
/// 此前图片/视频/音频/文本各判各的：[mediaTileKindFor]（`ui/chat_media.dart`）
/// 认音视频、`ui/workspace_link.dart` 的 `isPlayableWorkspacePath` +
/// `kReadableExtensions` 再判一遍、`ui/file_open.dart` 自己 `_isMarkdown`、
/// `ui/md_viewer.dart` 兜底再判、[mediaRefsFromText] 又判一次 —— 真机连续报
/// 「正文点视频名转圈卡死」「音频块点开说不支持」都是判据分散漏改。
/// 新增可打开的资源类型只改 [resourceKindOf] 这一处，其余代码按种类选动作。
enum ResourceKind { image, video, audio, markdown, text, other }

/// 可当文本查看的扩展名（含 markdown 两种）。
const List<String> kReadableExtensions = [
  '.md',
  '.markdown',
  '.txt',
  '.json',
  '.yaml',
  '.yml',
  '.dart',
  '.ts',
  '.js',
  '.py',
  '.kt',
  '.java',
  '.c',
  '.cpp',
  '.h',
  '.sh',
  '.log',
  '.csv',
  '.html',
  '.css',
  '.xml',
  '.toml',
  '.ini',
];

const Set<String> _markdownExtensions = {'.md', '.markdown'};

/// 判定 [path] 的资源种类（[ResourceKind]）。
///
/// 顺序：MIME → 扩展名（markdown 先于普通文本）。
/// [mediaType]（桥给的 MIME）优先于扩展名；[name] 是显示名，可能比 path 更准
/// （个别卡片只传标题），两边扩展名都认。[mediaTypeForName] 查不到时的
/// `application/octet-stream` 不当作有效 MIME，继续按扩展名判。
ResourceKind resourceKindOf(String path, {String? name, String? mediaType}) {
  final candidate = (name != null && name.trim().isNotEmpty)
      ? name.trim()
      : path;
  var mime = (mediaType ?? '').trim().toLowerCase();
  if (mime.isEmpty || mime == 'application/octet-stream') {
    final guess = mediaTypeForName(candidate);
    if (guess != 'application/octet-stream') {
      mime = guess;
    } else {
      final byPath = mediaTypeForName(path);
      if (byPath != 'application/octet-stream') mime = byPath;
    }
  }
  if (mime.startsWith('image/')) return ResourceKind.image;
  if (mime.startsWith('video/')) return ResourceKind.video;
  if (mime.startsWith('audio/')) return ResourceKind.audio;
  if (mime == 'text/markdown') return ResourceKind.markdown;
  final lowerName = candidate.toLowerCase();
  final lowerPath = path.toLowerCase();
  bool endsWithAny(Set<String> exts) =>
      exts.any(lowerName.endsWith) || exts.any(lowerPath.endsWith);
  if (endsWithAny(_markdownExtensions)) return ResourceKind.markdown;
  if (endsWithAny(kReadableExtensions.toSet())) return ResourceKind.text;
  if (mime.startsWith('text/')) return ResourceKind.text;
  return ResourceKind.other;
}

class ContentMediaRef {
  const ContentMediaRef({
    required this.mediaType,
    required this.path,
    required this.name,
  });

  /// MIME，如 `image/png` / `video/mp4` / `audio/mpeg`。
  /// 桥给的是按扩展名查表的结果（media-blocks.ts 的 MEDIA_TYPES）。
  final String mediaType;

  /// 服务器绝对路径，**正斜杠**（与 deliverables / `[Image: source: …]` 同口径）。
  final String path;

  /// 文件名（已去掉目录）。
  final String name;

  factory ContentMediaRef.from(Map<String, dynamic> block) {
    final path = _string(block['path']);
    final rawName = _string(block['name']);
    // 先定 name、再按 name 猜 MIME：块里只给 path 不给 name 时（桥偶尔这样），
    // 若拿空串去猜，一段明确的音频会被降级成 `application/octet-stream`
    // （`mediaTypeForName('')` 找不到扩展名），界面就从「音频」变成「文件」。
    final name = rawName.isEmpty ? baseNameOf(path) : rawName;
    final mediaType = _string(block['mediaType']);
    return ContentMediaRef(
      mediaType: mediaType.isEmpty ? mediaTypeForName(name) : mediaType,
      path: path,
      name: name,
    );
  }

  /// 只有 path 是硬条件：没路径就点不开，也就不该上屏。
  bool get isValid => path.isNotEmpty;

  bool get isImage => mediaType.startsWith('image/');
  bool get isVideo => mediaType.startsWith('video/');
  bool get isAudio => mediaType.startsWith('audio/');

  /// 中文类型标签（界面上不显示裸 MIME）。
  String get kindLabel {
    if (isImage) return L10n.tr('bridge-core.s130');
    if (isVideo) return L10n.tr('bridge-core.s131');
    if (isAudio) return L10n.tr('bridge-core.s132');
    return L10n.tr('bridge-core.s133');
  }

  Map<String, dynamic> toJson() => {
    'type': 'media',
    'mediaType': mediaType,
    'path': path,
    'name': name,
  };

  @override
  bool operator ==(Object other) =>
      other is ContentMediaRef &&
      other.mediaType == mediaType &&
      other.path == path &&
      other.name == name;

  @override
  int get hashCode => Object.hash(mediaType, path, name);
}

String _string(Object? v) => v is String ? v : '';

/// 扩展名 → MIME 的兜底表（只在块里 mediaType 缺失时用；正常情况桥会给）。
/// 只收 media-blocks.ts 那 22 种里最常见的几类，其余按 `application/octet-stream`
/// 当「文件」处理——宁可降级也不猜错。
const Map<String, String> _mimeByExtension = {
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'bmp': 'image/bmp',
  'avif': 'image/avif',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'svg': 'image/svg+xml',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
  'mkv': 'video/x-matroska',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/wav',
  'flac': 'audio/flac',
  'ogg': 'audio/ogg',
  'opus': 'audio/opus',
};

/// 按文件名猜 MIME（取不到就 `application/octet-stream`）。
String mediaTypeForName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return 'application/octet-stream';
  final ext = name.substring(dot + 1).toLowerCase();
  return _mimeByExtension[ext] ?? 'application/octet-stream';
}

/// 从路径取文件名（正/反斜杠都认；`path` 是服务器的绝对路径，Windows 主机
/// 上历史数据里可能还留着反斜杠）。
String baseNameOf(String path) {
  final normalized = path.replaceAll(r'\', '/');
  final slash = normalized.lastIndexOf('/');
  return slash < 0 ? normalized : normalized.substring(slash + 1);
}

/// 从 content 数组里挑出媒体块（幂等、去重、最多 8 条——与桥上限定一致）。
/// content 是 primitive 字符串时直接返回空表。
List<ContentMediaRef> mediaRefsOf(dynamic content) {
  if (content is! List) return const [];
  final out = <ContentMediaRef>[];
  final seen = <String>{};
  for (final block in content) {
    if (block is! Map) continue;
    if (block['type'] != 'media') continue;
    final ref = ContentMediaRef.from(Map<String, dynamic>.from(block));
    if (!ref.isValid) continue;
    if (!seen.add(ref.path)) continue;
    out.add(ref);
    if (out.length >= maxMediaPerMessage) break;
  }
  return out;
}

/// 单条消息最多渲染几条媒体块（与桥 `MEDIA_BLOCK_MAX_PER_MESSAGE` 同值）。
const int maxMediaPerMessage = 8;

/// 单条用户消息最多渲染几个附件卡（粘贴长文 + 选中的文件合计）。
const int maxAttachmentsPerMessage = 4;

/// 正文「裸媒体路径」降级显示的上限（桥没投影媒体块时，视频/音频只留 3 条）。
const int maxMediaFromText = 3;

/// 路径 token：从 `/` 起，到空白或常见中英文标点为止。
/// 前面不能是路径字符（`./x.mp4`、`out/x.mp4` 里的斜杠都不算绝对路径起点）。
final RegExp _pathToken = RegExp(
  r'(?<![A-Za-z0-9._~-])/[^\s`"<>()\[\]{}（），。；：！？【】]+',
);

/// 从助手正文里认出**绝对路径形式的视频/音频文件**。
///
/// 桥把媒体投影成 `type:'media'` 块之前，助手回复里的 `../out.mp4` 只是一段
/// 纯文本；客户端按「以 `/` 开头 + 扩展名是已知视频/音频」做**降级**识别，
/// 让真机至少能点开播。图片不在其列（图片有自己的 image 块/handoff 通道）。
///
/// 误判兜底在 UI 侧：`DsInlineMediaFromText` 会先 `roots/resolve`，解析不到
/// 的文件直接不显示，正文一个字不改。
List<ContentMediaRef> mediaRefsFromText(String text) {
  if (text.isEmpty) return const [];
  final out = <ContentMediaRef>[];
  final seen = <String>{};
  for (final match in _pathToken.allMatches(text)) {
    var path = match.group(0)!;
    // 句末标点（英文逗号/句号/分号）不算路径。
    while (path.isNotEmpty && '.,;:!?'.contains(path[path.length - 1])) {
      path = path.substring(0, path.length - 1);
    }
    if (path.length < 2) continue;
    final kind = resourceKindOf(path);
    if (kind != ResourceKind.video && kind != ResourceKind.audio) continue;
    final mediaType = mediaTypeForName(baseNameOf(path));
    if (!seen.add(path)) continue;
    out.add(
      ContentMediaRef(mediaType: mediaType, path: path, name: baseNameOf(path)),
    );
    if (out.length >= maxMediaFromText) break;
  }
  return out;
}
