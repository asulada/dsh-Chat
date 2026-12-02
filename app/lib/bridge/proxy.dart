/// 更新检查与 APK 下载共用的代理口径（2026-12-02）。
///
/// 存的是用户输入的原样字符串（带协议前缀），如 `socks5://127.0.0.1:7890`。
/// dart:io 的 `HttpClient` 默认 `findProxy == null`，即**直连**——它既不读
/// Android 的系统 Wi-Fi 代理，也不读 `http_proxy`/`https_proxy` 环境变量，
/// 所以 App 内要自己给出这条指令；这就是「手机开了代理，检查更新照样连不上」
/// 的原因。
///
/// 支持的写法：
/// - `http://host:port` / `https://host:port` → `PROXY host:port`
/// - 裸 `host:port` → 按 `PROXY` 处理（老手常这么填）
/// 空串或纯空白 → null（直连）。
///
/// **socks5 不在这里支持**：dart:io 的 `HttpClient` 只解析 `PROXY host:port`
/// 与 `DIRECT` 两种指令（sdk `lib/_http/http_impl.dart` 的 `_ProxyConfiguration`），
/// 写 `SOCKS5 ...` 它认不出来，会静默退化成直连——比报错更难查。
/// 所以填 socks 时由 [proxyIssue] 明确告诉用户「用代理软件的 HTTP 端口」。
library;

import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// 这个配置在 dart:io 上到底能不能用：能用返回 null，不能用返回一句人话。
///
/// 目前只有一种情况：填了 socks5/socks —— dart:io 不支持（见文件头）。
String? proxyIssue(String? raw) {
  final text = (raw ?? '').trim().toLowerCase();
  final socks = text.startsWith('socks5://') || text.startsWith('socks://');
  if (!socks) return null;
  // 只剩前缀等于什么都没填（下拉框选了 socks 但地址空着）。
  if (text.split('://').last.trim().isEmpty) return null;
  return 'dart:io 不支持 socks5，请填代理软件的 HTTP 端口（如 127.0.0.1:7890）';
}

String? proxyDirective(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return null;
  if (proxyIssue(text) != null) return null;
  final lower = text.toLowerCase();
  // socks 前缀一律不下发（含只剩前缀的空值）——理由见文件头。
  if (lower.startsWith('socks5://') || lower.startsWith('socks://')) {
    return null;
  }
  if (lower.startsWith('http://')) {
    final host = text.substring('http://'.length).trim();
    return host.isEmpty ? null : 'PROXY $host';
  }
  if (lower.startsWith('https://')) {
    final host = text.substring('https://'.length).trim();
    return host.isEmpty ? null : 'PROXY $host';
  }
  return 'PROXY $text';
}

/// 配了代理没有（界面文案用）。
bool proxyConfigured(String? raw) =>
    proxyDirective(raw) != null || proxyIssue(raw) != null;

/// 设置页那一行的副标题：没配就说「直连」，配了就原样显示。
String proxySummary(String? raw) {
  final text = (raw ?? '').trim();
  return text.isEmpty ? '直连（不读系统代理）' : text;
}

/// 建一个带代理的 `HttpClient`：没配代理时就是普通直连客户端。
HttpClient httpClientFor(String? proxy, {Duration? timeout}) {
  final client = HttpClient()
    ..connectionTimeout = timeout ?? const Duration(seconds: 15);
  final directive = proxyDirective(proxy);
  if (directive != null) client.findProxy = (_) => directive;
  return client;
}

/// 同上，包成 `package:http` 的 Client（[fetchLatestRelease] 用的形态）。
/// 调用方负责 `close()`。
http.Client httpPackageClientFor(String? proxy, {Duration? timeout}) =>
    IOClient(httpClientFor(proxy, timeout: timeout));
