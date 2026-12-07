/// REST 读请求的限流退避（2026-12-07 真机「路径解析失败（HTTP 429）」）。
///
/// 桥对**每个对端地址**限 120 次 / 60 秒，且 `principal()` 里每条鉴权请求都扣配额
/// （`dsh-remote-bridge/src/host/auth.ts:265-268` 的 `requestsByPeer`，
/// 扣在 `auth.ts:316`；超限抛 `RATE_LIMITED` 429 带 `retryAfterMs`，
/// 见 `src/host/rate-limit.ts:23`）。正文图片一次进屏几十张，每张要
/// `roots/resolve` + `roots/{id}/content` 两次请求 —— 撞上 429 是常态，
/// 把 429 原样抛给卡片就成了「路径解析失败」，看着像路径错。
///
/// 这里只做一件事：**429 按服务端给的等待时长退避重试**，别的错误照原样抛。
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'gateway_events.dart';

/// 非 200 应答 → [RequestException]，429 时把服务端给的等待时长带出来。
///
/// 桥的 429 有两种带法，两个都认：`Retry-After` 头（秒，WS 握手那条路径用），
/// 以及错误体里的 `details.retryAfterMs`（`ApiError` 序列化后的形状）。
RequestException httpFailure(http.Response resp, {String? message}) => RequestException(
      'HTTP_${resp.statusCode}',
      message ?? '请求失败（HTTP ${resp.statusCode}）',
      statusCode: resp.statusCode,
      details: _retryDetails(resp),
    );

Map<String, dynamic>? _retryDetails(http.Response resp) {
  if (resp.statusCode != 429) return null;
  final header = resp.headers['retry-after'] ?? resp.headers['Retry-After'];
  final seconds = header == null ? null : int.tryParse(header.trim());
  if (seconds != null && seconds >= 0) {
    return {'retryAfterMs': seconds * 1000};
  }
  try {
    final body = jsonDecode(resp.body);
    if (body is Map) {
      final err = body['error'];
      final details = err is Map ? err['details'] : body['details'];
      if (details is Map && details['retryAfterMs'] is num) {
        return {'retryAfterMs': (details['retryAfterMs'] as num).toInt()};
      }
    }
  } on FormatException {
    // 不是 JSON（比如纯文本 429）：当作没有等待提示，走指数退避。
  }
  return null;
}

/// 跑 [attempt]；只在 `429 / RATE_LIMITED` 时等待重试，最多 [maxAttempts] 次。
///
/// 等待时长优先用服务端给的 `retryAfterMs`，没给就按 [backoff] 指数退避
/// （默认 1s → 2s → 4s，封顶 [maxBackoff]）。[sleep] 可注入，单测里不必真等。
Future<T> withRateLimitRetry<T>(
  Future<T> Function() attempt, {
  int maxAttempts = 3,
  Duration Function(int attempt)? backoff,
  Future<void> Function(Duration delay)? sleep,
}) async {
  final wait = backoff ?? _exponentialBackoff;
  final nap = sleep ?? Future<void>.delayed;
  for (var i = 0; ; i++) {
    try {
      return await attempt();
    } on RequestException catch (e) {
      if (!e.rateLimited || i + 1 >= maxAttempts) rethrow;
      final hint = e.retryAfterMs;
      final delay = hint == null
          ? wait(i)
          : Duration(milliseconds: hint > maxBackoff.inMilliseconds
              ? maxBackoff.inMilliseconds
              : hint);
      await nap(delay);
    }
  }
}

/// 一次退避的上限：再久就别让卡片挂在「取图中」上，宁可先给结论。
const Duration maxBackoff = Duration(seconds: 8);

Duration _exponentialBackoff(int attempt) {
  final ms = 1000 * (1 << (attempt > 3 ? 3 : attempt));
  return Duration(milliseconds: ms > maxBackoff.inMilliseconds ? maxBackoff.inMilliseconds : ms);
}
