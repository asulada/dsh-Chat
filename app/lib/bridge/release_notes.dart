/// 本次更新的变更清单（从 GitHub 的提交记录里取）。
///
/// 事实来源（本仓 `asulada/dsh-Chat` 的 GitHub 发布线；上游 `westanke/dsh-Chat`
/// 主要发在 Gitee，与客户端不是同一发布方，这里不问）：
/// - 上一版 tag：`GET /repos/{repo}/releases`（按创建时间倒序分页），
///   取「版本小于本次 tag 的最大者」作为对比基线，版本按 [compareVersions] 比
///   （含 `-asulada.N` 预发布段，所以 fork tag 也能找到基线）。
/// - 提交清单：`GET /repos/{repo}/compare/{base}...{head}` →
///   `commits[].commit.message`（首行是标题）。
///
/// 拿不到就返回空列表：更新提示照常显示，只是没有变更明细，不算失败。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'release_check.dart';

/// 本仓的 GitHub 坐标。
const String _repo = 'asulada/dsh-Chat';
const String _api = 'https://api.github.com/repos/$_repo';

/// GitHub 强制要求 UA；Dart 默认那个 `Dart/x (dart:io)` 不保证被放行。
const Map<String, String> _ghHeaders = {
  'Accept': 'application/vnd.github+json',
  'User-Agent': 'dshchat-release-notes',
};

/// 取本次更新的变更条目（提交标题，去重，最多 [limit] 条）。
///
/// [latestTag] 形如 `v1.0.42`；[fromTag] 为空时自动找上一版作为基线。
Future<List<String>> fetchReleaseChanges(
  String latestTag, {
  String? fromTag,
  http.Client? client,
  int limit = 8,
}) async {
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final base = fromTag ?? await _previousTag(c, latestTag);
    if (base == null || base == latestTag) return const [];
    final messages = await _compareMessages(c, base, latestTag);
    final out = <String>[];
    for (final m in messages) {
      final title = m.trim();
      if (title.isEmpty) continue;
      if (out.contains(title)) continue;
      out.add(title);
      if (out.length >= limit) break;
    }
    return out;
  } on Exception {
    return const [];
  } finally {
    if (own) c.close();
  }
}

/// 上一版 tag（版本号小于 [latestTag] 的最大者）；没有则 null。
///
/// 列表按创建时间倒序，所以不能取首项，要扫完全部分页再按版本比。
Future<String?> _previousTag(http.Client client, String latestTag) async {
  String? best;
  for (var page = 1; page <= 3; page++) {
    final resp = await client
        .get(
          Uri.parse('$_api/releases?per_page=50&page=$page'),
          headers: _ghHeaders,
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) break;
    final body = jsonDecode(utf8.decode(resp.bodyBytes));
    if (body is! List) break;
    for (final r in body) {
      if (r is! Map) continue;
      final tag = (r['tag_name'] ?? '').toString();
      if (tag.isEmpty) continue;
      if (compareVersions(tag, latestTag) >= 0) continue;
      if (best == null || compareVersions(tag, best) > 0) best = tag;
    }
    if (body.length < 50) break;
  }
  return best;
}

/// 比较两个 tag 之间的提交标题列表。
Future<List<String>> _compareMessages(
  http.Client client,
  String base,
  String head,
) async {
  final resp = await client
      .get(
        Uri.parse('$_api/compare/$base...$head'),
        headers: _ghHeaders,
      )
      .timeout(const Duration(seconds: 10));
  if (resp.statusCode != 200) return const [];
  return _messagesOf(jsonDecode(utf8.decode(resp.bodyBytes)));
}

/// 两站形状一致：`commits[].commit.message`。
List<String> _messagesOf(Object? body) {
  if (body is! Map) return const [];
  final commits = body['commits'];
  if (commits is! List) return const [];
  final out = <String>[];
  for (final item in commits) {
    if (item is! Map) continue;
    final commit = item['commit'];
    if (commit is! Map) continue;
    final message = (commit['message'] ?? '').toString();
    final first = message.split('\n').first.trim();
    if (first.isNotEmpty) out.add(first);
  }
  return out;
}
