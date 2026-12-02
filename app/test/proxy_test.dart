// 更新代理串的解析口径（bridge/proxy.dart）。
//
// 这层只做「用户怎么写 → dart:io 认什么」的翻译，不碰网络：
// `HttpClient.findProxy` 收的是 `PROXY host:port` / `SOCKS5 host:port`
// 这种指令串；用户手写的是 URL 形态（`http://127.0.0.1:7890`）。
import 'package:dshchat/bridge/proxy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('proxyDirective', () {
    test('http/https 走 PROXY', () {
      expect(proxyDirective('http://127.0.0.1:7890'), 'PROXY 127.0.0.1:7890');
      expect(proxyDirective('https://proxy.lan:8443'), 'PROXY proxy.lan:8443');
    });

    test('socks5 不下发指令（dart:io 认不出，会静默直连）', () {
      expect(proxyDirective('socks5://127.0.0.1:1080'), isNull);
      expect(proxyDirective('socks://127.0.0.1:1080'), isNull);
      expect(proxyIssue('socks5://127.0.0.1:1080'), contains('HTTP 端口'));
      expect(proxyIssue('http://127.0.0.1:7890'), isNull);
      expect(proxyIssue(''), isNull);
    });

    test('手写的 host:port 按 http 代理算', () {
      expect(proxyDirective('10.0.0.2:3128'), 'PROXY 10.0.0.2:3128');
      expect(proxyDirective(' 10.0.0.2:3128 '), 'PROXY 10.0.0.2:3128');
    });

    test('空串与只剩前缀都算直连', () {
      expect(proxyDirective(null), isNull);
      expect(proxyDirective(''), isNull);
      expect(proxyDirective('   '), isNull);
      // 只剩前缀（有没有 host 都不该拼出空指令）
      expect(proxyDirective('socks5://'), isNull);
      expect(proxyDirective('http://'), isNull);
    });
  });

  test('proxyConfigured / proxySummary', () {
    expect(proxyConfigured(''), isFalse);
    expect(proxyConfigured('socks5://'), isFalse);
    // 填了 socks 也算「配了」，只是会在检查/下载时被挡下并给出原因
    expect(proxyConfigured('socks5://1.2.3.4:1080'), isTrue);
    expect(proxySummary(''), contains('直连'));
    expect(proxySummary('socks5://1.2.3.4:1080'), 'socks5://1.2.3.4:1080');
  });
}
