import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:dshchat/bridge/gateway_events.dart';
import 'package:dshchat/bridge/gateway_retry.dart';

/// 桥限流那条 429（`RATE_LIMITED`）：`details.retryAfterMs` 可以带，也可以不带。
RequestException rateLimited({int? retryAfterMs}) => RequestException(
      'HTTP_429',
      '路径解析失败（HTTP 429）',
      statusCode: 429,
      details: retryAfterMs == null ? null : {'retryAfterMs': retryAfterMs},
    );

void main() {
  group('withRateLimitRetry：429 退避（2026-12-07 真机「路径解析失败（HTTP 429）」）', () {
    test('第一次 429、第二次成功：等待后重试', () async {
      var calls = 0;
      final naps = <Duration>[];
      final value = await withRateLimitRetry(() async {
        calls++;
        if (calls == 1) throw rateLimited();
        return 'ok';
      }, sleep: (d) async => naps.add(d));

      expect(value, 'ok');
      expect(calls, 2);
      expect(naps, [const Duration(seconds: 1)], reason: '没给 retryAfterMs 就指数退避');
    });

    test('按服务端 retryAfterMs 等，而不是自己的退避', () async {
      var calls = 0;
      final naps = <Duration>[];
      await withRateLimitRetry(() async {
        calls++;
        if (calls == 1) throw rateLimited(retryAfterMs: 1500);
        return 1;
      }, sleep: (d) async => naps.add(d));
      expect(naps, [const Duration(milliseconds: 1500)]);
    });

    test('retryAfterMs 离谱时封顶 maxBackoff', () async {
      var calls = 0;
      final naps = <Duration>[];
      await withRateLimitRetry(() async {
        calls++;
        if (calls == 1) throw rateLimited(retryAfterMs: 60000);
        return 1;
      }, sleep: (d) async => naps.add(d));
      expect(naps, [maxBackoff], reason: '别让卡片挂在取图中等一分钟');
    });

    test('退避次数用尽就把 429 抛出去（卡片才能落到可见结论）', () async {
      var calls = 0;
      final naps = <Duration>[];
      await expectLater(
        withRateLimitRetry(() async {
          calls++;
          throw rateLimited();
        }, sleep: (d) async => naps.add(d)),
        throwsA(isA<RequestException>().having((e) => e.rateLimited, 'rateLimited', true)),
      );
      expect(calls, 3, reason: '默认 3 次尝试');
      expect(naps, [const Duration(seconds: 1), const Duration(seconds: 2)]);
    });

    test('非 429 不重试（路径错重试也没用）', () async {
      var calls = 0;
      final naps = <Duration>[];
      await expectLater(
        withRateLimitRetry(() async {
          calls++;
          throw RequestException('FILE_404', '文件不存在或不在授权目录内', statusCode: 404);
        }, sleep: (d) async => naps.add(d)),
        throwsA(isA<RequestException>().having((e) => e.code, 'code', 'FILE_404')),
      );
      expect(calls, 1);
      expect(naps, isEmpty);
    });
  });

  group('httpFailure：把 429 的等待提示带出来', () {
    test('Retry-After 头（秒）→ retryAfterMs', () {
      final err = httpFailure(
        http.Response('rate limited', 429, headers: {'retry-after': '5'}),
      );
      expect(err.code, 'HTTP_429');
      expect(err.statusCode, 429);
      expect(err.rateLimited, isTrue);
      expect(err.retryAfterMs, 5000);
      expect(err.retryAfterSeconds, 5);
    });

    test('错误体 details.retryAfterMs', () {
      final err = httpFailure(
        http.Response(
          '{"error":{"code":"RATE_LIMITED","details":{"retryAfterMs":250}}}',
          429,
        ),
      );
      expect(err.retryAfterMs, 250);
    });

    test('纯文本 429 没有等待提示', () {
      final err = httpFailure(http.Response('too many', 429));
      expect(err.rateLimited, isTrue);
      expect(err.retryAfterMs, isNull);
    });

    test('非 429 不解析 details，按调用方给的文案', () {
      final err = httpFailure(http.Response('boom', 500), message: '路径解析失败（HTTP 500）');
      expect(err.code, 'HTTP_500');
      expect(err.message, '路径解析失败（HTTP 500）');
      expect(err.rateLimited, isFalse);
      expect(err.details, isNull);
    });
  });
}
