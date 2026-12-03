/// 本次更新的变更清单（从 Gitee / GitHub 的提交记录里取）。
///
/// 事实来源：
/// - 上一版 tag：Gitee `GET /api/v5/repos/{repo}/releases`（分页按版本升序），
///   取「小于本次 tag 的最大版本」作为对比基线。
/// - 提交清单：Gitee `GET /api/v5/repos/{repo}/compare/{base}...{head}`；
///   GitHub `GET /repos/{repo}/compare/{base}...{head}`（Gitee 不可达时兜底）。
///   两边形状一致：`commits[].commit.message`（首行是标题）。
///
/// 拿不到就返回空列表：更新提示照常显示，只是没有变更明细，不算失败。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

const String _giteeRepo = 'westanke/dsh-Chat';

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
Future<String?> _previousTag(http.Client client, String latestTag) async {
  final target = _parts(latestTag);
  if (target == null) return null;
  String? best;
  List<int>? bestParts;
  for (var page = 1; page <= 3; page++) {
    final resp = await client
        .get(
          Uri.parse(
            'https://gitee.com/api/v5/repos/$_giteeRepo/releases?page=$page&per_page=50',
          ),
          headers: const {'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) break;
    final body = jsonDecode(utf8.decode(resp.bodyBytes));
    if (body is! List) break;
    for (final r in body) {
      if (r is! Map) continue;
      final tag = (r['tag_name'] ?? '').toString();
      final p = _parts(tag);
      if (p == null) continue;
      if (!_less(p, target)) continue;
      if (bestParts == null || _less(bestParts, p)) {
        bestParts = p;
        best = tag;
      }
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
  try {
    final resp = await client
        .get(
          Uri.parse(
            'https://gitee.com/api/v5/repos/$_giteeRepo/compare/$base...$head',
          ),
          headers: const {'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode == 200) {
      final msgs = _messagesOf(jsonDecode(utf8.decode(resp.bodyBytes)));
      if (msgs.isNotEmpty) return msgs;
    }
  } on Exception {
    // 落到 GitHub。
  }
  final resp = await client
      .get(
        Uri.parse('https://api.github.com/repos/$_giteeRepo/compare/$base...$head'),
        headers: const {'Accept': 'application/vnd.github+json'},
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

/// `v1.0.42` → [1,0,42]；非法返回 null。
List<int>? _parts(String tag) {
  final t = tag.startsWith('v') ? tag.substring(1) : tag;
  final parts = t.split('.');
  if (parts.length < 2) return null;
  final out = <int>[];
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null) return null;
    out.add(n);
  }
  return out;
}

/// a 是否比 b 小（按段比较）。
bool _less(List<int> a, List<int> b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return a.length < b.length;
}
