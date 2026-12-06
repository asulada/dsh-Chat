/// 服务端统计中文化的单测（2026-12-02）：用户反馈统计页「用的都是英文」。
///
/// 键名来自内核投影、不在本仓契约里，这张表按真机实测的键校准（18 轮那次
/// 会话：turns/steps/llmMs/toolMs/ttftMs/ttftSteps/decodeMs/decodeTokens、
/// uncachedInputTokens/outputTokens/cacheReadTokens/cacheWriteTokens、
/// pressureTokens/projectedTokens/contextWindow）。
///
/// 数值口径同日按用户要求改过：时间只用「秒 / 分 / 时」（最多两位小数），
/// Token 与上下文窗口用 k / m（千、百万，最多两位小数）。
library;

import 'package:dshchat/ui/stats_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('已知键翻成中文（按真机实测的三个分组）', () {
    expect(statLabel('turns'), '轮次');
    expect(statLabel('steps'), '步数');
    expect(statLabel('llmMs'), '模型耗时');
    expect(statLabel('ttftMs'), '首 Token 等待');
    expect(statLabel('decodeTokens'), '解码 Token');
    expect(statLabel('uncachedInputTokens'), '未命中缓存的输入 Token');
    expect(statLabel('cacheReadTokens'), '缓存读取 Token');
    expect(statLabel('pressureTokens'), '上次请求占用');
    expect(statLabel('contextWindow'), '上下文窗口');
    expect(statLabel('usedPercent'), '占用率');
    expect(statLabel('cacheHitRate'), '缓存命中率');
  });

  test('未知键拆词，不是原样一串 camelCase', () {
    expect(statLabel('unknownKey'), 'Unknown Key');
    expect(statLabel('some_new_field'), 'Some new field');
  });

  test('毫秒说人话：秒 / 分+秒 / 时+分+秒，最多两位小数', () {
    expect(formatStatDuration(2397361), '39 分 57.36 秒');
    expect(formatStatDuration(890241), '14 分 50.24 秒');
    expect(formatStatDuration(1598740), '26 分 38.74 秒');
    expect(formatStatDuration(1500), '1.5 秒');
    expect(formatStatDuration(850), '0.85 秒');
    expect(formatStatDuration(12000), '12 秒');
    expect(formatStatDuration(3600000 + 5 * 60000), '1 时 5 分 0 秒');
  });

  test('Token 用 k / m，别的整数原样，非数字原样', () {
    expect(statValue('uncachedInputTokens', '842034'), '842.03k');
    expect(statValue('outputTokens', '263382'), '263.38k');
    expect(statValue('cacheReadTokens', '46968320'), '46.97m');
    expect(statValue('contextWindow', '1000000'), '1m');
    expect(statValue('cacheWriteTokens', '0'), '0');
    expect(statValue('steps', '465'), '465');
    expect(statValue('llmMs', '2397361'), '39 分 57.36 秒');
    expect(statValue('model', 'deepseek-chat'), 'deepseek-chat');
    expect(statValue('usedPercent', '12.17%'), '12.17%');
  });

  test('上下文占用率：算得出才给', () {
    expect(
      contextPercentOf({'pressureTokens': '121688', 'contextWindow': '1000000'}),
      '12.17%',
    );
    expect(contextPercentOf({'pressureTokens': '1000000'}), isNull);
    expect(
      contextPercentOf({'pressureTokens': '1', 'contextWindow': '0'}),
      isNull,
    );
  });

  test('输入 Token 缓存命中率：算得出才给，紧跟缓存读取', () {
    expect(
      cacheHitRateOf({
        'cacheReadTokens': '46968320',
        'uncachedInputTokens': '842034',
      }),
      '98.24%',
    );
    // 老内核没有 uncachedInputTokens：退回 inputTokens 当分母。
    expect(cacheHitRateOf({'cacheReadTokens': '90', 'inputTokens': '100'}), '90.00%');
    // 缺分母、分母为 0 都不显示这一行。
    expect(cacheHitRateOf({'cacheReadTokens': '5'}), isNull);
    expect(
      cacheHitRateOf({'cacheReadTokens': '0', 'uncachedInputTokens': '0'}),
      isNull,
    );
    final groups = serverStatGroups({
      'tokenUsage': {
        'cacheReadTokens': 46968320,
        'uncachedInputTokens': 842034,
        'outputTokens': 263382,
      },
    });
    final keys = groups['Token 用量']!.map((e) => e.key).toList();
    expect(keys, ['cacheReadTokens', 'cacheHitRate', 'uncachedInputTokens', 'outputTokens']);
    expect(groups['Token 用量']![1].value, '98.24%');
  });

  test('重复项只在值相等时才藏', () {
    expect(
      redundantStatKeys({
        'decodeTokens': '263382',
        'outputTokens': '263382',
        'ttftSteps': '465',
        'steps': '465',
      }),
      {'decodeTokens', 'ttftSteps'},
    );
    expect(
      redundantStatKeys({
        'decodeTokens': '1',
        'outputTokens': '2',
        'ttftSteps': '3',
        'steps': '4',
      }),
      isEmpty,
    );
  });

  test('整页：三个分组、重复项消失、占用率紧跟上次请求占用', () {
    final groups = serverStatGroups({
      'sessionStats': {
        'turns': 18,
        'steps': 465,
        'llmMs': 2397361,
        'decodeTokens': 263382,
        'ttftSteps': 465,
      },
      'tokenUsage': {'outputTokens': 263382, 'cacheReadTokens': 46968320},
      'contextPressure': {
        'pressureTokens': 121688,
        'contextWindow': 1000000,
      },
    });
    expect(groups.keys, ['服务端统计', 'Token 用量', '上下文占用']);
    expect(groups['服务端统计']!.map((e) => e.key), ['turns', 'steps', 'llmMs']);
    expect(
      groups['上下文占用']!.map((e) => e.key),
      ['pressureTokens', 'usedPercent', 'contextWindow'],
    );
    expect(groups['上下文占用']![1].value, '12.17%');
  });
}
