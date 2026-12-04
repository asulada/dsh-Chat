/// 桥（dsh-remote-bridge）的版本信息：运行中的版本 vs 已发布的最新版本。
///
/// 事实来源（bridge 仓）：
/// - 运行版本：`GET /api/v1/healthz` → `{ ok, version, pluginVersion }`
///   （src/host/router.ts:239，PLUGIN_VERSION 见 src/shared/version.ts）。
/// - 已发布版本：`asulada/dsh-remote-bridge` 的 GitHub latest release 的 `tag_name`
///   （形如 `v2.20.0-asulada.2`）。只问 GitHub：本仓配套的桥发布线在 GitHub，
///   `westanke/dsh-remote-bridge`（Gitee 主站）是上游线，与客户端不是同一发布方。
///
/// 这里只取版本号做对比，不下载、不升级——桥跑在主机侧，客户端没法替它升级，
/// 所以提醒文案只说明「主机上的桥可以更新」。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'release_check.dart';

/// 桥的发布方（fork 的桥仓）。上游是 `westanke/dsh-remote-bridge`。
const String _repo = 'asulada/dsh-remote-bridge';
const String _githubLatest =
    'https://api.github.com/repos/$_repo/releases/latest';

/// 读取当前连接的桥的运行版本（如 `2.19.0`）。
///
/// 读不到返回 null（离线、地址不可达、老桥没这字段）——调用方按「未知」展示，
/// 不当成 0.0.0 去比较（否则会误报「有新版」）。
Future<String?> fetchRunningBridgeVersion(
  String baseUrl, {
  http.Client? client,
}) async {
  final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return null;
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final resp = await c
        .get(Uri.parse('$base/api/v1/healthz'))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return null;
    final body = jsonDecode(utf8.decode(resp.bodyBytes));
    if (body is! Map) return null;
    final v = (body['pluginVersion'] ?? '').toString().trim();
    return v.isEmpty ? null : v;
  } on Exception {
    return null;
  } finally {
    if (own) c.close();
  }
}

/// 已发布的最新桥版本（如 `2.19.0`）；拉不到返回 null。
Future<String?> fetchLatestBridgeVersion({http.Client? client}) async {
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final gh = await c
        .get(
          Uri.parse(_githubLatest),
          headers: const {
            'Accept': 'application/vnd.github+json',
            // GitHub 要求带 UA；Dart 默认那个 `Dart/x (dart:io)` 不保证被放行。
            'User-Agent': 'dshchat-bridge-check',
          },
        )
        .timeout(const Duration(seconds: 8));
    if (gh.statusCode != 200) return null;
    return _tagOf(jsonDecode(utf8.decode(gh.bodyBytes)));
  } on Exception {
    return null;
  } finally {
    if (own) c.close();
  }
}

/// release JSON 里的 `tag_name`（去 v 前缀）。
String? _tagOf(Object? body) {
  if (body is! Map) return null;
  final tag = (body['tag_name'] ?? '').toString().trim();
  if (tag.isEmpty) return null;
  return tag.startsWith('v') ? tag.substring(1) : tag;
}

/// 版本号三段（脏值按段补 0）。
List<int> bridgeVersionParts(String version) {
  final core = version.split('+').first.trim();
  final parts = core.split('.');
  return [
    for (var i = 0; i < 3; i++)
      i < parts.length ? int.tryParse(parts[i]) ?? 0 : 0,
  ];
}

/// 已发布的版本是否比运行中的版本新。
bool isBridgeOutdated({
  required String running,
  required String latest,
}) {
  if (running.trim().isEmpty || latest.trim().isEmpty) return false;
  // 判新旧的唯一口径是 release_check.dart 的 [compareVersions]（连 `-asulada.N`
  // 预发布段一起比）。上游这里原调 `isNewerVersion(parts, parts)`，本仓不保留那条
  // 重复实现，统一走这里。
  return compareVersions(latest, running) > 0;
}
