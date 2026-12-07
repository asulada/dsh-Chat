/// 正文里的图片（真机反馈 2026-12-03）：`![](app/build/shots/x.png)` 这类
/// **工作区本地路径**在手机上原本是灰底裂图 —— 手机读的是自己的存储，宿主机
/// 工作区里的文件它看不见，桥也没有把这些文件变成可 GET 的 URL。
///
/// 这里把图片分三路：
/// - `http(s)://` → 网络图（官方口径，失败给文件卡而不是裂图）；
/// - `data:` → 内联字节直接解；
/// - 工作区路径（绝对 / `file://` / 相对会话 cwd）→ 走网关
///   `GET /api/v1/roots/{rootId}/content` 取字节（Bearer 鉴权，与历史图片同一条路）；
///   拿不到就退化成一枚**文件卡**（图标 + 文件名 + 可点重试），不再出现裂图。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../bridge/dlog.dart';
import '../bridge/gateway_events.dart';
import '../design/tokens.dart';
import 'image_load_limiter.dart';
import 'image_viewer.dart';

/// 当作图片打开的扩展名。**必须**是图片：正文里 `.dart`、`.md` 这类路径
/// 由 `workspace_link.dart` 走全屏查看页，不该在这里抢。
const List<String> kImageExtensions = [
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
  '.gif',
  '.bmp',
  '.heic',
];

/// 取工作区图片字节（入参是绝对路径）。由调用方注入，便于测试替换。
typedef WorkspaceImageBytes = Future<Uint8List> Function(String absolutePath);

/// 一条路径是不是「已经绝对」：POSIX 的 `/…`、Windows 盘符的 `C:\…` / `C:/…`、
/// UNC 的 `\\server\…`。
///
/// 为什么自成一条判据（2026-12-02 真机）：Windows 宿主上助手写的是
/// `D:\Programs\Toonflow-app\data\.tmp\out\cmp3.png`，早先只认 `startsWith('/')`，
/// 于是这条被当成**相对路径**拼到会话 cwd 后面 —— 拼出一个不存在的路径，
/// `/roots/resolve` 回 404，界面报「不在授权目录内」，看着像权限问题。
bool isAbsoluteWorkspacePath(String path) {
  if (path.startsWith('/')) return true;
  if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) return true;
  return path.startsWith(r'\\');
}

/// 去掉盘符前那个多余的斜杠：`/d:/a.png` → `d:/a.png`。
///
/// 为什么必须单独一条（2026-12-07 真机诊断日志）：
/// `md image failed: /d:/Programs/Toonflow-app/docs/…/ff_provider_ref.jpg
/// (FILE_404 文件不存在或不在授权目录内)` —— 正文里的 Windows 路径常被写成
/// `/D:/Programs/…`（`file:///D:/…` 摘掉 `file:` 后、或模型自己拼路径时都可能留下这个
/// 前导斜杠）。桥把 `/d:/…` 当成「当前盘根下的 `d:` 目录」（Node
/// `path.win32.resolve('/d:/x')` → `<cwd 所在盘>:\d:\x`），于是永远 404，
/// 而客户端看起来就是「不在授权目录内」，像是权限问题。
/// 反斜杠归一之后调用（`/D:\x` 也能命中）。
String stripDriveSlash(String path) =>
    RegExp(r'^/[A-Za-z]:/').hasMatch(path) ? path.substring(1) : path;

/// 送桥前统一成**正斜杠**。桥的 `wireRelative` 也用 `/`，两端保持一致，
/// 免得同一个文件在「原路径」与「相对路径」两种写法下被当成两个。
String toWirePath(String path) => path.replaceAll(r'\', '/');

/// 相对路径拼到会话 cwd 后面（两侧都先归一到正斜杠）。
String joinWorkspacePath(String? cwd, String relative) {
  final base = toWirePath(cwd ?? '').replaceAll(RegExp(r'/+$'), '');
  return '$base/${toWirePath(relative)}';
}

/// 把 Markdown 图片地址解析成「可读的工作区绝对路径」；不是本地图片就返回 null。
///
/// 判据与 [workspacePathOf] 一致（scheme → file:// → 绝对 → 相对 cwd），
/// 但**只认图片扩展名**：`![](docs/plan.md)` 不该被当图渲染。
String? workspaceImagePathOf(String raw, {String? cwd}) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  final scheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(text);
  String path = text;
  if (scheme != null) {
    final name = scheme.group(1)!.toLowerCase();
    // 网络图与 data: 由 md_image 的另一条分支处理。
    if (name != 'file') return null;
    // Windows 上 `toFilePath()` 给的是反斜杠（`file:///D:/x.png` → `D:\x.png`），
    // 而后面按「以 / 开头 = 绝对路径」判、桥也只认正斜杠，这里统一成正斜杠。
    path = Uri.tryParse(text)?.toFilePath() ?? text.substring(7);
    path = path.replaceAll('\\', '/');
  }
  // Windows 绝对路径的反斜杠：桥只认正斜杠，下面「以 / 开头 = 绝对路径」的判据
  // 也只看正斜杠。不在这里归一，`D:\a\b.png` 会落进相对路径分支、被 cwd 前缀
  // 拼成 `D:/proj/D:\a\b.png` 这种垃圾路径（2026-12-04 真机：正文里的
  // `D:\Programs\…\plus4_f0.png` 卡片显示「取图失败」）。
  path = path.replaceAll('\\', '/');
  path = stripDriveSlash(path);
  if (path.contains('://')) return null;

  // Markdown 里常把路径写在句子里，行尾标点要剔掉（与 workspacePathOf 同口径，
  // 另外补上中文全角句读 —— 正文是中文时 `x.png）。` 这种尾巴很常见）。
  path = path.replaceAll(
    RegExp(
      r'[.,;:)\]}'
      "'"
      r'。，、；：）】」』！？]+$',
    ),
    '',
  );
  if (path.isEmpty) return null;
  if (!kImageExtensions.any(path.toLowerCase().endsWith)) return null;

  // Windows 盘符 / UNC 也算绝对（`D:\…` 早先被当成相对路径拼到 cwd 后面）。
  if (isAbsoluteWorkspacePath(path)) return toWirePath(path);

  final base = cwd?.trim();
  if (base == null || base.isEmpty) return null;
  return joinWorkspacePath(base, path);
}

/// 正文图片：网络图、内联图、工作区图三合一，外加统一的降级卡片。
class DsMarkdownImage extends StatefulWidget {
  const DsMarkdownImage({
    super.key,
    required this.url,
    required this.colors,
    this.width,
    this.height,
    this.cwd,
    this.cwdOf,
    this.loadBytes,
    this.maxWidth = 320,
  });

  final String url;
  final DsColors colors;

  /// Markdown 的 `![WxH](...)` 里声明的尺寸（可空）。
  final double? width;
  final double? height;

  /// 会话工作目录：相对路径按它拼绝对路径。
  final String? cwd;

  /// 取 cwd 的**实时**回调（优先于 [cwd]）。
  ///
  /// 不能用构造时传进来的静态 cwd：`GptMarkdown` 只在正文文本变化时重建
  /// span，新会话第一帧拿不到 cwd 时，之后 `sessions` 填好了它也不会重调
  /// `imageBuilder`（2026-12-03 鸿蒙真机实测：卡片永远停在「待定位工作目录」）。
  final String? Function()? cwdOf;

  final WorkspaceImageBytes? loadBytes;
  final double maxWidth;

  @override
  State<DsMarkdownImage> createState() => _DsMarkdownImageState();

  /// 测试用：清掉静态字节缓存与限流冷却（它们跨用例会串）。
  static void debugResetCaches() => _DsMarkdownImageState._resetCaches();
}

class _DsMarkdownImageState extends State<DsMarkdownImage> {
  /// 进程内字节缓存（工作区文件在一次会话里基本不变；按绝对路径存）。
  ///
  /// 2026-12-07 换成带上限的 LRU：原先只增不减，长会话几十张原图会把内存吃满。
  static final LruByteCache _cache = LruByteCache();

  /// 并发闸 + 限流冷却（一次进屏几十张图会撞上桥的 120 次/分钟配额，
  /// 见 `ui/image_load_limiter.dart` 头注释）。
  static final ImageLoadLimiter _limiter = ImageLoadLimiter();
  static final FailureCooldown _cooldown = FailureCooldown();

  /// 测试用：清掉静态缓存与冷却（它们跨用例会串）。
  static void _resetCaches() {
    _cache.clear();
    _cooldown.clearAll();
  }

  String? _path;
  Uint8List? _bytes;
  String? _error;
  bool _loading = false;

  bool get _isNetwork =>
      RegExp(r'^https?://', caseSensitive: false).hasMatch(widget.url.trim());

  bool get _isData => widget.url.trimLeft().toLowerCase().startsWith('data:');

  /// cwd 还没到时的补加载定时器（拿到 cwd 或重试用尽就停）。
  Timer? _cwdRetry;
  int _cwdTries = 0;

  String? get _cwd => widget.cwdOf?.call() ?? widget.cwd;

  @override
  void initState() {
    super.initState();
    _path = workspaceImagePathOf(widget.url, cwd: _cwd);
    if (_isData) {
      _bytes = _decodeDataUrl(widget.url);
    } else if (!_isNetwork && _path != null) {
      final cached = _cache.get(_path!);
      if (cached != null) {
        _bytes = cached;
      } else {
        unawaited(_load());
      }
    }
    if (!_isNetwork && !_isData && _path == null) _scheduleCwdRetry();
  }

  /// cwd 迟到时的补加载：1s 一次、最多 6 次（会话列表通常在首帧后 1s 内到）。
  void _scheduleCwdRetry() {
    if (widget.cwdOf == null) return;
    _cwdRetry?.cancel();
    _cwdRetry = Timer(const Duration(seconds: 1), () {
      if (!mounted || _cwdTries >= 6) return;
      _cwdTries++;
      final path = workspaceImagePathOf(widget.url, cwd: _cwd);
      if (path == null) {
        _scheduleCwdRetry();
        return;
      }
      setState(() => _path = path);
      unawaited(_load(force: true));
    });
  }

  @override
  void dispose() {
    _cwdRetry?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant DsMarkdownImage old) {
    super.didUpdateWidget(old);
    // cwd 也要比：新会话刚进来时 `sessions` 还没把 cwd 填好，第一次渲染
    // 拿不到路径；等会话列表刷新后 cwd 补上，这里必须重新算一遍并加载，
    // 否则那张图会永远停在「无法预览」。
    if (old.url != widget.url || old.cwd != widget.cwd) {
      _bytes = null;
      _error = null;
      // 让在途的旧请求作废（代号一变，它的结果回来也不会再上屏）。
      _gen++;
      _path = workspaceImagePathOf(widget.url, cwd: _cwd);
      final cached = _path == null ? null : _cache.get(_path!);
      if (cached != null) {
        _bytes = cached;
      } else if (!_isNetwork && !_isData && _path != null) {
        unawaited(_load(force: true));
      }
    }
  }

  /// 加载兜底超时：桥的 `/roots/resolve` 与 `/roots/{id}/content` 各自 30s 超时，
  /// 这里再兜一层 —— 任何情况下卡片都必须落到一个**可见结论**，不能停在
  /// 「取图中…」（2026-12-06 真机：图片一直显示取图中，且卡片点不动）。
  static const Duration _loadTimeout = Duration(seconds: 60);

  /// 每次加载的代号：地址/路径变了就用新代号，旧的在途结果直接丢弃，
  /// 免得慢请求回来把新图覆盖成旧图。
  int _gen = 0;

  /// 点一下卡片强制重取（`force` 连在途的那次也重来）。
  void _retry() => unawaited(_load(force: true));

  Future<void> _load({bool force = false}) async {
    _path ??= workspaceImagePathOf(widget.url, cwd: _cwd);
    final path = _path;
    final loader = widget.loadBytes;
    if (path == null || loader == null) return;
    if (_loading && !force) return;
    // 冷却：这张图刚被桥限流过（429），10s 内别再打 —— 划走再划回来就是一整屏
    // 重发，只会把自己续在 429 里。点卡片仍然强制重取。
    if (!force && _cooldown.blocked(path)) {
      setState(() {
        _loading = false;
        _error = '请求太频繁，稍后再试';
      });
      return;
    }
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 并发闸：排队取名额（先进先出），别让几十张图同时压桥。
      final bytes =
          await _limiter.run(() => loader(path)).timeout(_loadTimeout);
      if (!mounted || gen != _gen) return;
      _cache.put(path, bytes);
      setState(() {
        _bytes = bytes;
        _loading = false;
      });
    } on Object catch (e, st) {
      // **必须 catch Object，不能只 catch Exception**：JSON 强转失败抛的是
      // `TypeError`（Error 的子类，不是 Exception），`Uint8List.fromList` 撞大文件
      // 抛 `OutOfMemoryError` 也一样 —— 漏掉它们时 `_loading` 永远停在 true，
      // 卡片就是「一直取图中…」，日志里还一片空白（2026-12-06 真机报障）。
      if (gen != _gen) return;
      // 429 才记冷却：路径错/404 记了没意义，反而会挡住用户修好文件后的重试。
      if (e is RequestException && e.rateLimited) _cooldown.record(path);
      // 卡片上只给一句「取图失败」查不出原因（2026-12-04 真机卡在这儿）：
      // 路径、桥的 code、异常类型与最上面三帧全写进诊断日志。
      DshLog.w('md image failed: $path (${_describe(e)})\n${_firstFrames(st)}');
      if (!mounted) return;
      setState(() {
        _error = _messageFor(e);
        _loading = false;
      });
    }
  }

  static Uint8List? _decodeDataUrl(String url) {
    final comma = url.indexOf(',');
    if (comma < 0) return null;
    final meta = url.substring(0, comma);
    if (!meta.toLowerCase().contains('base64')) return null;
    try {
      return base64Decode(url.substring(comma + 1));
    } on FormatException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final w = widget.width;
    final h = widget.height;

    final bytes = _bytes;
    if (bytes != null) {
      // 点图放大（与历史图片同口径：黑底 + 双指缩放）。
      return GestureDetector(
        onTap: () => unawaited(openImageViewer(context, bytes: bytes)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            bytes,
            width: w,
            height: h,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => _fallback(colors, '格式不支持'),
          ),
        ),
      );
    }
    if (_isNetwork) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          widget.url.trim(),
          width: w,
          height: h,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => _fallback(colors, '网络图加载失败'),
          loadingBuilder: (ctx, child, progress) =>
              progress == null ? child : _placeholder(colors, '加载中…'),
        ),
      );
    }

    final pending = _path == null && !_isNetwork && !_isData;
    final label =
        _error ?? (_loading ? '取图中…' : (pending ? '待定位工作目录' : '无法预览'));
    // 失败、在途、路径还没定位到 —— 三种状态都能点：点一下强制重取。
    // 早先只给「失败 / 未定位」开点击，于是卡在「取图中」的那张图连反馈都没有
    // （2026-12-06 真机）。路径未知时点一下也能重算（会话 cwd 可能刚到）。
    final canRetry =
        widget.loadBytes != null && (_error != null || _loading || pending);
    final card = _fallback(
      colors,
      label,
      name: _basename(_path ?? widget.url),
      onTap: canRetry ? _retry : null,
    );
    // 本地图给个外框，视觉上跟正文分段（官方附件卡是浅灰底 + 圆角）。
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxWidth),
      child: card,
    );
  }

  Widget _placeholder(DsColors colors, String text) => Container(
    width: 120,
    height: 60,
    alignment: Alignment.center,
    color: colors.bgLayer2,
    child: Text(
      text,
      style: DsTypography.small.copyWith(color: colors.labelTertiary),
    ),
  );

  Widget _fallback(
    DsColors colors,
    String text, {
    String? name,
    VoidCallback? onTap,
  }) {
    final body = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.bgLayer2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.borderL1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_outlined, size: 18, color: colors.labelTertiary),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name ?? text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DsTypography.small.copyWith(
                    color: colors.labelPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: DsTypography.small.copyWith(
                    color: colors.labelTertiary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return body;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: body,
    );
  }
}

String _basename(String path) {
  final parts = path.split('/').where((s) => s.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// 日志里的原因：桥的 `RequestException` 带上 code + message，其余直接用异常串。
String _describe(Object e) =>
    e is RequestException ? '${e.code} ${e.message}' : '$e';

/// 卡片上的短原因。
/// 桥的 404 是「不在授权根内」；其余给 code 便于报障时自证；
/// `Error`（TypeError / OOM 这类）额外给类型名 —— 它们是 2026-12-06
/// 「一直取图中」的嫌疑人群，卡上先露出来才好指认。
String _messageFor(Object e) {
  if (e is TimeoutException) return '取图超时';
  if (e is RequestException) {
    if (e.rateLimited) return '请求太频繁，稍后再试';
    return e.code == 'FILE_404' ? '不在授权目录内' : '取图失败（${e.code}）';
  }
  if (e is Error) return '取图失败（${e.runtimeType}）';
  return '取图失败';
}

/// 栈的前三帧（日志一行里够定位了，整栈交给 IDE）。
String _firstFrames(StackTrace st) => st.toString().split('\n').take(3).join('\n');
