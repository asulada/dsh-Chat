/// 应用新版本检测（真机反馈 2026-11-04 第 9 项）。
///
/// 检测对象是**本仓自己的** Release（`asulada/host-Chat`）。上游
/// `westanke/host-Chat` 是另一个发布方，而两边的 applicationId 相同 ——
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
/// 国内直连 GitHub 不稳定，所以先探 Gitee（本仓在 Gitee 上没有镜像，会 404
/// 或超时，自然落到 GitHub）。
///
/// 对比口径：tag_name（`v2.0.0`）去掉 `v` 前缀后按语义化三段比较。
/// **不要给 tag 加 `-ohos` / `-fork` 之类后缀**：`2.0.0-ohos.1` 的第三段
/// `0-ohos` 解析成 0，自己反倒被算成 2.0.0，升级判定直接失效。
/// 下载交给原生 DownloadManager（platform.dart 的 downloadApk，零权限）。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

/// 本仓（fork）的发布方。别改回 `westanke/host-Chat`，理由见文件头。
const _repo = 'asulada/host-Chat';

/// 列表取几个：够覆盖「最近几版里的第一版带 APK」，又不至于让手机在弱网下
/// 拉一堆发布正文。列表按创建时间倒序。
const _listQuery = 'releases?per_page=5';

/// 单次请求上限。`releases/latest` 在配置里是 8 s 的老口径，这里统一 8 s ——
/// 两站都超时就报「检查失败」，不能让「检查更新」把界面卡住。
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

  /// 语义化版本三段（tag 去 v 前缀；解析失败回 0.0.0）。
  List<int> get versionParts {
    final t = tag.startsWith('v') ? tag.substring(1) : tag;
    final parts = t.split('.');
    return [
      for (var i = 0; i < 3; i++)
        i < parts.length ? int.tryParse(parts[i]) ?? 0 : 0,
    ];
  }
}

/// 拉最新发布：Gitee 列表 → GitHub 列表 → GitHub `latest`；都拿不到抛异常。
/// [client] 仅供测试注入 MockClient，生产用默认 http.Client。
Future<ReleaseInfo> fetchLatestRelease({http.Client? client}) async {
  final c = client ?? http.Client();
  final rel = await _fetch(c, gitee: true, path: _listQuery) ??
      await _fetch(c, gitee: false, path: _listQuery) ??
      await _fetch(c, gitee: false, path: 'releases/latest');
  if (rel == null) {
    throw Exception('release check failed (gitee+github)');
  }
  return rel;
}

/// 打一次请求。非 200、网络异常、超时、解析不出带 APK 的条目 —— 一律回 null，
/// 由调用方换下一站。**不在这里抛**：先从 Gitee 落到 GitHub 是常态，
/// 抛异常会把「换站」变成「失败」。
Future<ReleaseInfo?> _fetch(
  http.Client c, {
  required bool gitee,
  required String path,
}) async {
  final url = gitee
      ? 'https://gitee.com/api/v5/repos/$_repo/$path'
      : 'https://api.github.com/repos/$_repo/$path';
  try {
    final r = await c
        .get(
          Uri.parse(url),
          headers: {
            'Accept': gitee ? 'application/json' : 'application/vnd.github+json',
          },
        )
        .timeout(_timeout);
    if (r.statusCode != 200) return null;
    return _pickRelease(jsonDecode(r.body));
  } on Exception {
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

/// 从 Gitee/GitHub 的 release JSON 里挑出 APK 资产。
/// 两站形状一致：tag_name / body / assets[]{name,browser_download_url,size}。
ReleaseInfo? _releaseFromJson(Object? body) {
  if (body is! Map) return null;
  final tag = (body['tag_name'] ?? '') as String;
  if (tag.isEmpty) return null;
  final assets = body['assets'];
  if (assets is! List) return null;
  for (final a in assets) {
    if (a is! Map) continue;
    final name = (a['name'] ?? '') as String;
    // 历史命名两套都放行：release.sh 的 host-Chat-v*.apk 与
    // sync-gitee-release.sh 的 dshchat-*_N-android.apk（注意 host-chat- 与
    // dshchat- 是两个不同前缀，都要显式匹配）。
    if (!name.endsWith('.apk')) continue;
    final lower = name.toLowerCase();
    if (!lower.startsWith('host-chat-') && !lower.startsWith('dshchat-')) {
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

/// a 是否比 b 新（语义化三段逐位比较）。
bool isNewerVersion(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}
