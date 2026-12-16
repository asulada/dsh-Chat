/// 应用新版本检测（真机反馈 2026-11-04 第 9 项）。
///
/// 检测对象是**本仓自己的** Release（`asulada/dsh-Chat`）。上游
/// `westanke/dsh-Chat` 是另一个发布方，而两边的 applicationId 相同 ——
/// 若去问上游，用户点「升级」装回来的就是上游包，本仓的改动（媒体块、
/// Android 视频播放）会随之消失。所以仓名写死在这里，别改回上游。
///
/// 为什么读列表而不是 `releases/latest`：本仓没配 APK 签名密钥时，CI 会把
/// Release 标成 pre-release（debug 签名不该冒充正式版）；而
/// `GET /repos/{owner}/{repo}/releases/latest` 的定义是「最新一个既不是草稿、
/// 也不是预发布的 Release」——本仓的发布对它全部不可见。列表接口
/// `?per_page=5` 按创建时间倒序返回全部（**含 pre-release**），自己挑第一个
/// 带 APK 的条目。列表也拿不到时最后退回 `releases/latest`，兼容「只发正式版」
/// 的历史仓。
///
/// 发布通道：`release.yml` 打 tag `v*` → 出 APK → 建 Release 并挂附件。
/// 只走 GitHub：本仓在 Gitee 上从来没有仓库，2026-11-30 之前的「先探 Gitee」
/// 只会白等一次请求（要么 404、要么超时），已删掉。
///
/// 对比口径：tag_name（`v1.0.38-asulada.2`）与本机版本按**完整 semver** 比，
/// 预发布段照 semver §11 排序（`1.0.38-asulada.1` < `1.0.38-asulada.2` <
/// `1.0.38`）。2026-11-28 之前的实现只比三段整数、并因此禁止后缀——那样
/// `2.0.0-ohos.1` 的第三段会被解析成 0，自己反倒被算成 2.0.0，升级判定失效。
/// 现在 tag 约定为 `<上游版本>-asulada.<N>`（见 docs/project/RELEASE.md §0.1），
/// 后缀是版本语义的一部分，必须按 semver 比。
/// 下载走 App 内的 dart:io HTTP（bridge/apk_download.dart），与检查更新共用
/// 设置里那一个代理；2026-12-02 之前交给原生 DownloadManager，它没有
/// per-request 代理 API，配了代理也下不动。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'dlog.dart';
import 'proxy.dart';

/// 本仓（fork）的发布方。别改回 `westanke/dsh-Chat`，理由见文件头。
const _repo = 'asulada/dsh-Chat';

/// 列表取几个：够覆盖「最近几版里的第一版带 APK」，又不至于让手机在弱网下
/// 拉一堆发布正文。列表按创建时间倒序。
const _listQuery = 'releases?per_page=5';

/// 单次请求上限。`releases/latest` 在配置里是 8 s 的老口径，这里统一 8 s ——
/// 拉不到就报「检查失败」，不能让「检查更新」把界面卡住。
const _timeout = Duration(seconds: 8);

/// 一条可下载的发布信息。
class ReleaseInfo {
  const ReleaseInfo({
    required this.tag,
    required this.apkUrl,
    required this.apkName,
    this.size,
    this.sha256,
    this.notes,
  });

  final String tag; // 如 v2.0.0
  final String apkUrl;
  final String apkName;
  final int? size; // 字节；API 给了才有
  final String? sha256; // SHA256SUMS.txt 或发布正文里给了才有
  final String? notes; // 发布正文（Markdown 纯文本用）

  /// 语义化版本三段（tag 去 v 前缀、去 `-预发布` 与 `+构建号`；解析失败回 0）。
  /// 只给展示与老逻辑用——**判新旧的唯一口径是 [isNewerThan]**。
  List<int> get versionParts => corePartsOf(tag);
}

/// 拉最新发布：GitHub 列表 → GitHub `latest`；都拿不到抛异常。
/// [client] 仅供测试注入 MockClient，生产用默认 http.Client。
/// [proxy] 是用户在设置里填的代理（`socks5://host:port` 之类），空串即直连；
/// dart:io 不读系统代理，所以要显式给（见 bridge/proxy.dart）。
Future<ReleaseInfo> fetchLatestRelease({
  http.Client? client,
  String? proxy,
}) async {
  final own = client == null;
  final c = client ?? httpPackageClientFor(proxy, timeout: _timeout);
  try {
    final rel =
        await _fetch(c, _listQuery) ?? await _fetch(c, 'releases/latest');
    if (rel == null) {
      throw Exception('release check failed (github)');
    }
    return rel;
  } finally {
    if (own) c.close();
  }
}

/// 打一次请求。非 200、网络异常、超时、解析不出带 APK 的条目 —— 一律回 null，
/// 让调用方换下一个地址。**不在这里抛**：从列表退到 `latest` 是常态，
/// 抛异常会把「换地址」变成「失败」。
///
/// 失败原因写进诊断日志（状态码 / 异常类型）：界面上只有一句「连不上」，
/// 没有状态码就分不清是 404（仓名或可见性）、403（限流 / 缺 UA）、
/// 还是超时（网络到不了 api.github.com）。
Future<ReleaseInfo?> _fetch(http.Client c, String path) async {
  final url = 'https://api.github.com/repos/$_repo/$path';
  try {
    final r = await c
        .get(
          Uri.parse(url),
          headers: {
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
            // GitHub 要求带 UA；Dart 默认那个 `Dart/x (dart:io)` 不保证被放行。
            'User-Agent': 'dshchat-update-check',
          },
        )
        .timeout(_timeout);
    if (r.statusCode != 200) {
      DshLog.w('relcheck $path -> HTTP ${r.statusCode}');
      return null;
    }
    final rel = _pickRelease(jsonDecode(r.body));
    if (rel == null) DshLog.w('relcheck $path -> 200 但没有可下载的 APK');
    return rel;
  } on Exception catch (e) {
    DshLog.w('relcheck $path -> ${e.runtimeType}: $e');
    return null;
  }
}

/// 两种形状都吃：列表（`?per_page=5`）与单个（`releases/latest`）。
/// 列表按创建时间倒序，取**第一个带 APK 的**条目 —— 某版只有 IPA、或正文里
/// 没挂附件都算「跳过这一条」，继续往后找。pre-release 照收。
ReleaseInfo? _pickRelease(Object? body) {
  if (body is List) {
    for (final entry in body) {
      final rel = _releaseFromJson(entry);
      if (rel != null) return rel;
    }
    return null;
  }
  return _releaseFromJson(body);
}

/// 从 GitHub 的 release JSON 里挑出 APK 资产。
/// 形状：tag_name / body / assets[]{name,browser_download_url,size}。
ReleaseInfo? _releaseFromJson(Object? body) {
  if (body is! Map) return null;
  final tag = (body['tag_name'] ?? '') as String;
  if (tag.isEmpty) return null;
  final assets = body['assets'];
  if (assets is! List) return null;
  for (final a in assets) {
    if (a is! Map) continue;
    final name = (a['name'] ?? '') as String;
    // 命名三套都要放行：release.sh 的 host-Chat-v*.apk、
    // sync-gitee-release.sh 的 dshchat-*_N-android.apk，以及 release.yml
    // 现在实际挂的 dsh-Chat-<ver>.apk（2.x 检测不到更新的坑）。
    if (!name.endsWith('.apk')) continue;
    final lower = name.toLowerCase();
    if (!lower.startsWith('host-chat-') &&
        !lower.startsWith('dshchat-') &&
        !lower.startsWith('dsh-chat-')) {
      continue;
    }
    final url = (a['browser_download_url'] ?? '') as String;
    if (url.isEmpty) continue;
    return ReleaseInfo(
      tag: tag,
      apkUrl: url,
      apkName: name,
      size: a['size'] is int ? a['size'] as int : null,
      notes: (body['body'] ?? '') as String,
    );
  }
  return null;
}

/// 归一：去掉 `v` 前缀与 `+构建号`，只留 `X.Y.Z[-预发布]`。
String normalizeVersion(String raw) {
  var s = raw.trim();
  if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
  final plus = s.indexOf('+');
  if (plus >= 0) s = s.substring(0, plus);
  return s;
}

/// 三段整数（`1.0.38-asulada.1` → `[1,0,38]`；缺位补 0）。
List<int> corePartsOf(String raw) {
  final core = _splitVersion(raw).$1;
  return [for (var i = 0; i < 3; i++) i < core.length ? core[i] : 0];
}

/// 完整 semver 比较（照 semver §11）：[a] 新于 [b] 返回 1、相同 0、旧于 -1。
///
/// - 先比 `X.Y.Z` 三段整数；
/// - 主版本相同后，**带预发布段的小于不带预发布段的**
///   （`1.0.38-asulada.9` < `1.0.38`）；
/// - 两段预发布逐段比：纯数字段按数值、数字段小于字母段、其余按 ASCII 字典序；
///   前缀全同则段数少的更小（`asulada.1` < `asulada.1.1`）。
int compareVersions(String a, String b) {
  final (coreA, preA) = _splitVersion(a);
  final (coreB, preB) = _splitVersion(b);
  for (var i = 0; i < 3; i++) {
    final x = i < coreA.length ? coreA[i] : 0;
    final y = i < coreB.length ? coreB[i] : 0;
    if (x != y) return x > y ? 1 : -1;
  }
  if (preA.isEmpty && preB.isEmpty) return 0;
  if (preA.isEmpty) return 1; // 正式版 > 预发布
  if (preB.isEmpty) return -1;
  final n = preA.length < preB.length ? preA.length : preB.length;
  for (var i = 0; i < n; i++) {
    final c = _comparePre(preA[i], preB[i]);
    if (c != 0) return c;
  }
  if (preA.length == preB.length) return 0;
  return preA.length > preB.length ? 1 : -1;
}

/// [candidate] 是否比本机 [current] 新。两参数都吃 tag 形态
/// （`v1.0.38-asulada.2`）与本机版本形态（`1.0.38-asulada.2+40`）。
bool isNewerThan(String candidate, String current) =>
    compareVersions(candidate, current) > 0;

/// `X.Y.Z[-预发布]` → (三段整数, 预发布段数组)。
(List<int>, List<String>) _splitVersion(String raw) {
  final s = normalizeVersion(raw);
  final dash = s.indexOf('-');
  final coreStr = dash >= 0 ? s.substring(0, dash) : s;
  final preStr = dash >= 0 ? s.substring(dash + 1) : '';
  final core = <int>[
    for (final p in coreStr.split('.')) int.tryParse(p.trim()) ?? 0,
  ];
  final pre = <String>[
    for (final p in preStr.split('.'))
      if (p.isNotEmpty) p,
  ];
  return (core, pre);
}

/// 单个预发布段的比较：数字按数值、数字 < 字母、字母按 ASCII。
int _comparePre(String x, String y) {
  final ix = int.tryParse(x);
  final iy = int.tryParse(y);
  if (ix != null && iy != null) return ix == iy ? 0 : (ix > iy ? 1 : -1);
  if (ix != null) return -1;
  if (iy != null) return 1;
  return x.compareTo(y) > 0 ? 1 : (x.compareTo(y) < 0 ? -1 : 0);
}
