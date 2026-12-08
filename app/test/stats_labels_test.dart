import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/ui/stats_labels.dart';

void main() {
  test('statLabel：已知键中文、未知键拆 camelCase', () {
    expect(statLabel('llmMs'), '模型耗时');
    expect(statLabel('cacheHitRate'), '缓存命中率');
    expect(statLabel('fooBarBaz'), 'Foo Bar Baz');
    expect(statLabel('turns'), '轮次');
  });

  test('statValue：毫秒转时长、Token 转 k/m、百分比原样', () {
    expect(statValue('llmMs', '850'), '850 ms');
    expect(statValue('llmMs', '12500'), '12.5 s');
    expect(statValue('totalTokens', '12345'), '12.3k');
    expect(statValue('outputTokens', '1234567'), '1.2m');
    expect(statValue('usedPercent', '42%'), '42%');
    expect(statValue('turns', '3'), '3');
    expect(statValue('hasGoal', '是'), '是');
  });

  test('formatStatDuration', () {
    expect(formatStatDuration(999), '999 ms');
    expect(formatStatDuration(95000), '1 分 35 秒');
    expect(formatStatDuration(3600000), '1 小时 0 分');
  });

  test('cacheHitRateOf：读/(读+未缓存) 优先，退读/输入', () {
    expect(
      cacheHitRateOf({'cacheReadTokens': '30', 'uncachedInputTokens': '70'}),
      30,
    );
    expect(cacheHitRateOf({'cacheReadTokens': '30', 'inputTokens': '100'}), 30);
    expect(cacheHitRateOf({'cacheReadTokens': '30'}), isNull);
    expect(cacheHitRateOf({'inputTokens': '100'}), isNull);
  });

  test('contextPercentOf 与 redundantStatKeys', () {
    final values = {
      'pressureTokens': '25000',
      'contextWindow': '100000',
      'outputTokens': '500',
      'decodeTokens': '500',
      'steps': '7',
      'ttftSteps': '7',
    };
    expect(contextPercentOf(values), 25);
    expect(
      redundantStatKeys(values),
      {'pressureTokens', 'decodeTokens', 'ttftSteps'},
    );
  });

  test('decorateStatRows 插派生行、去重复行、保持顺序', () {
    final rows = decorateStatRows(const [
      MapEntry('cacheReadTokens', '30'),
      MapEntry('uncachedInputTokens', '70'),
      MapEntry('pressureTokens', '25000'),
      MapEntry('contextWindow', '100000'),
      MapEntry('outputTokens', '500'),
      MapEntry('decodeTokens', '500'),
    ]);
    final keys = rows.map((r) => r.key).toList();
    expect(keys, [
      'cacheReadTokens',
      'cacheHitRate',
      'uncachedInputTokens',
      'usedPercent',
      'contextWindow',
      'outputTokens',
    ]);
    expect(rows.firstWhere((r) => r.key == 'cacheHitRate').value, '30%');
    expect(rows.firstWhere((r) => r.key == 'usedPercent').value, '25%');
  });
}
