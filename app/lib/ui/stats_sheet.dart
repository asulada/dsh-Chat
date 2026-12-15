/// 会话统计 Sheet（对照 companion ChatStatsSheet.kt）：
/// 一半指标由已加载消息本地计算（零网络请求），另一半来自桥的
/// `session-stats` 帧（服务端投影：sessionStats / tokenUsage / contextPressure）。
/// 桥太老没有这一帧时（UNKNOWN_TYPE）只显示本地那半，不报错——能力探测失败
/// 不该变成一次「出错了」的弹窗。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/models.dart';
import '../design/tokens.dart';
import 'chat_state.dart';
import 'window_class.dart';

/// 纯函数：由消息列表计算统计（便于单测）。
Map<String, int> chatStatsOf(List<ChatMessage> messages) {
  var users = 0;
  var assistants = 0;
  var processes = 0;
  var errors = 0;
  var tools = 0;
  var thinks = 0;
  for (final m in messages) {
    if (m.role == 'user') {
      users++;
    } else if (m.role == 'assistant') {
      assistants++;
    } else if (m.role == 'process') {
      processes++;
    } else if (m.role == 'error') {
      errors++;
    }
    tools += m.toolCalls.length;
    if (m.reasoning.isNotEmpty) thinks++;
  }
  return <String, int>{
    L10n.tr('ui-schedule.s1'): messages.length,
    L10n.tr('ui-schedule.s2'): users,
    L10n.tr('ui-schedule.s3'): assistants,
    L10n.tr('ui-schedule.s4'): processes,
    L10n.tr('ui-schedule.s5'): errors,
    L10n.tr('ui-schedule.s6'): tools,
    L10n.tr('ui-schedule.s7'): thinks,
  };
}

/// 服务端统计的三个容器（桥的 `session-stats` 帧）与它们的显示标题。
Map<String, String> get _serverGroups => <String, String>{
  'sessionStats': L10n.tr('ui-schedule.s8'),
  'tokenUsage': L10n.tr('ui-schedule.s9'),
  'contextPressure': L10n.tr('ui-schedule.s10'),
};


/// 服务端统计的键 → 中文标签（2026-12-02：用户反馈「服务端统计用的都是
/// 英文，不是中文」）。
///
/// 键名不在本仓的协议契约里（`docs/project/API.md` 只写「读投影
/// `sessionStats`/`tokenUsage`/`contextPressure`」），所以下表按真机实测的
/// 键校准；将来内核新增字段时，没命中的键会按 camelCase 拆词兜底显示。
const Map<String, String> statLabels = <String, String>{
  // 服务端统计（sessionStats）
  'turns': '轮次',
  'steps': '步数',
  'llmMs': '模型耗时',
  'toolMs': '工具耗时',
  'ttftMs': '首 Token 等待',
  'ttftSteps': '首 Token 步数',
  'decodeMs': '解码耗时',
  'decodeTokens': '解码 Token',
  // Token 用量（tokenUsage）
  'uncachedInputTokens': '未命中缓存的输入 Token',
  'inputTokens': '输入 Token',
  'outputTokens': '输出 Token',
  'totalTokens': 'Token 合计',
  'cacheReadTokens': '缓存读取 Token',
  'cacheWriteTokens': '缓存写入 Token',
  'cacheHitRate': '缓存命中率',
  'reasoningTokens': '思考 Token',
  // 上下文占用（contextPressure）
  'pressureTokens': '上次请求占用',
  'projectedTokens': '下次请求估算',
  'contextWindow': '上下文窗口',
  'usedPercent': '占用率',
};

/// 取一个键的中文标签；表里没有就拆词显示原始键。
String statLabel(String key) => statLabels[key] ?? _humanizeStatKey(key);

String _humanizeStatKey(String key) {
  final spaced = key
      .replaceAllMapped(RegExp(r'(?<=[a-z0-9])(?=[A-Z])'), (_) => ' ')
      .replaceAll('_', ' ')
      .trim();
  if (spaced.isEmpty) return key;
  return spaced[0].toUpperCase() + spaced.substring(1);
}

/// 数值的显示口径（2026-12-02 按用户要求校准）：
/// - `…Ms` 是毫秒 → 说人话，只用到「秒 / 分 / 时」
/// - Token 类与 `contextWindow` → `12.34k` / `46.97m`（千、百万，最多两位小数）
/// - 小计数（轮次、步数…）→ 原样整数
/// - 非数字原样返回
String statValue(String key, String text) {
  final value = int.tryParse(text);
  if (value == null) return text;
  if (key.endsWith('Ms')) return formatStatDuration(value);
  if (key.contains('Tokens') || key == 'contextWindow') {
    return formatTokenCount(value);
  }
  return '$value';
}

/// 秒以上只用「秒 / 分 / 时」：`12.34 秒`、`3 分 12.34 秒`、`1 时 3 分 12 秒`。
String formatStatDuration(int ms) {
  final total = ms / 1000;
  if (total < 60) return '${_trimNumber(total)} 秒';
  final minutes = total / 60;
  if (minutes < 60) {
    final m = minutes.floor();
    return '$m 分 ${_trimNumber(total - m * 60)} 秒';
  }
  final hours = minutes ~/ 60;
  final m = (minutes - hours * 60).floor();
  final s = total - hours * 3600 - m * 60;
  return '$hours 时 $m 分 ${_trimNumber(s)} 秒';
}

/// Token 大数：`842034` → `842.03k`、`46968320` → `46.97m`、`1000000` → `1m`。
String formatTokenCount(int value) {
  final abs = value.abs();
  if (abs < 1000) return '$value';
  if (abs < 1000000) return '${_trimNumber(value / 1000)}k';
  return '${_trimNumber(value / 1000000)}m';
}

/// 最多两位小数，去掉无意义的尾零（`12.30` → `12.3`、`1.00` → `1`）。
String _trimNumber(double value) {
  final fixed = value.toStringAsFixed(2);
  if (!fixed.contains('.')) return fixed;
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// 纯函数：把服务端统计拍平成「分组标题 → 若干 key/value 行」。
///
/// 只取**标量叶子**，Map/List/null 一律跳过：桥把内核字段原样透传，
/// 键名与语义不在本仓的契约里：已知键经 [statLabels] 翻成中文，未知键按
/// camelCase 拆词显示原键（2026-12-02：用户反馈服务端统计「用的都是英文」），
Map<String, List<MapEntry<String, String>>> serverStatGroups(
  Map<String, dynamic>? stats,
) {
  final out = <String, List<MapEntry<String, String>>>{};
  if (stats == null) return out;

  // 第一遍：把三组的标量叶子摊成一张键值表。跨组判断「同一份信息」和
  // 「占用率」都得看到全量，所以不能一边遍历一边输出。
  final flat = <String, String>{};
  for (final group in _serverGroups.entries) {
    final raw = stats[group.key];
    if (raw is! Map) continue;
    for (final e in raw.entries) {
      final text = _scalarText(e.value);
      if (text != null) flat['${e.key}'] = text;
    }
  }
  final skip = redundantStatKeys(flat);
  final percent = contextPercentOf(flat);

  // 第二遍：按组输出，跳过重复项，占用率紧跟「上次请求占用」。
  for (final group in _serverGroups.entries) {
    final raw = stats[group.key];
    if (raw is! Map) continue;
    final rows = <MapEntry<String, String>>[];
    for (final e in raw.entries) {
      final key = '${e.key}';
      if (skip.contains(key)) continue;
      final text = _scalarText(e.value);
      if (text == null) continue;
      rows.add(MapEntry<String, String>(key, text));
      if (key == 'pressureTokens' && percent != null) {
        rows.add(MapEntry<String, String>('usedPercent', percent));
      }
      if (key == 'cacheReadTokens') {
        final rate = cacheHitRateOf(flat);
        if (rate != null) {
          rows.add(MapEntry<String, String>('cacheHitRate', rate));
        }
      }
    }
    if (rows.isNotEmpty) out[group.value] = rows;
  }
  return out;
}

/// 标量叶子 → 显示文本；Map/List/null 返回 null（调用方跳过）。
String? _scalarText(Object? v) => switch (v) {
  int() => '$v',
  double() => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(2),
  bool() => v ? '是' : '否',
  String() => v,
  _ => null,
};

/// 冗余项：同一份信息在两组里各出现一次时，只留主要的那个。
///
/// 真机实测（2026-12-02）：`decodeTokens` 与 `outputTokens` 恒等、
/// `ttftSteps` 与 `steps` 恒等，两个数并排只会让人以为哪里算错了。
/// **只在值确实相等时才藏**：将来内核把两者算得不一样，它会自己冒出来。
Set<String> redundantStatKeys(Map<String, String> flat) {
  final skip = <String>{};
  if (flat['decodeTokens'] != null &&
      flat['decodeTokens'] == flat['outputTokens']) {
    skip.add('decodeTokens');
  }
  if (flat['ttftSteps'] != null && flat['ttftSteps'] == flat['steps']) {
    skip.add('ttftSteps');
  }
  return skip;
}

/// 上下文占用率：`121688` / `1000000` → `12.17%`；缺数或窗口为 0 返回 null。
String? contextPercentOf(Map<String, String> flat) {
  final used = double.tryParse(flat['pressureTokens'] ?? '');
  final total = double.tryParse(flat['contextWindow'] ?? '');
  if (used == null || total == null || total <= 0) return null;
  return '${(used / total * 100).toStringAsFixed(2)}%';
}

/// 输入 Token 的缓存命中率（2026-12-06 用户要求：「统计页要有输入 token 命中率」）。
///
/// 分母优先用 `缓存读取 + 未命中缓存的输入`（两者都是内核直出的分项，加得起
/// 才是「输入总量」）；老内核没有 `uncachedInputTokens` 时退回 `inputTokens`
/// （那版把缓存读取算在内），再没有就不显示这一行。
String? cacheHitRateOf(Map<String, String> flat) {
  final read = double.tryParse(flat['cacheReadTokens'] ?? '');
  if (read == null || read < 0) return null;
  final uncached = double.tryParse(flat['uncachedInputTokens'] ?? '');
  final input = double.tryParse(flat['inputTokens'] ?? '');
  final total = uncached != null ? read + uncached : input;
  if (total == null || total <= 0) return null;
  return '${(read / total * 100).toStringAsFixed(2)}%';
}

/// 从当前会话消息 + 服务端投影计算统计并弹出底部 Sheet。
void showChatStatsSheet(
  BuildContext context,
  ChatState state,
  DsColors colors,
) {
  final c = colors;
  // 打开就拉一次服务端统计；失败静默（老桥没这一帧是常态，不是错误）。
  unawaited(state.loadServerStats());
  showModalBottomSheet<void>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: c.bgLayer1,
    builder: (context) => AnimatedBuilder(
      animation: state,
      builder: (context, _) => StatsBody(state: state, colors: c),
    ),
  );
}

class StatsBody extends StatefulWidget {
  const StatsBody({super.key, required this.state, required this.colors});

  final ChatState state;
  final DsColors colors;

  @override
  State<StatsBody> createState() => _StatsBodyState();
}

class _StatsBodyState extends State<StatsBody> {
  /// 是否已经为 [_forId] 这个会话拉过 `session-stats`（只拉一次，别在 rebuild 里打转）。
  bool _requested = false;

  /// 上次拉取对应的会话 id：切了会话就允许重新拉。
  String? _forId;

  @override
  void initState() {
    super.initState();
    _ensureStats();
  }

  @override
  void didUpdateWidget(StatsBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureStats();
  }

  /// 打开面板（或会话 id 迟到）时补一次拉取。
  ///
  /// 面板收进 TAB 容器后（`session_tabs_sheet` 直接建 `StatsBody`），原来那句
  /// 「打开就拉一次」留在了已无调用方的 `showChatStatsSheet` 里，于是统计页
  /// **从不发请求**，永远写「服务端统计不可用」。这里把拉取补回渲染路径，
  /// 并且只在拿到非空 sessionId 之后才发，避免发一个必然失败的请求。
  void _ensureStats() {
    final id = widget.state.sessionId;
    if (id != _forId) {
      _forId = id;
      _requested = false;
    }
    if (_requested || widget.state.serverStats != null) return;
    if (id == null || id.isEmpty) return;
    _requested = true;
    unawaited(widget.state.loadServerStats());
  }

  @override
  Widget build(BuildContext context) {
    _ensureStats();
    final c = widget.colors;
    final local = chatStatsOf(widget.state.messages);
    final server = serverStatGroups(widget.state.serverStats);
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpacing.screenPad,
            DsSpacing.blockGap,
            DsSpacing.screenPad,
            DsSpacing.blockGap,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                L10n.tr('ui-schedule.s13'),
                style: DsTypography.h4.copyWith(color: c.labelPrimary),
              ),
              const SizedBox(height: DsSpacing.liGap),
              Text(
                L10n.tr('ui-schedule.s14') + L10n.tr('ui-schedule.s15'),
                style: DsTypography.small.copyWith(color: c.labelSecondary),
              ),
              for (final group in server.entries) ...[
                const SizedBox(height: DsSpacing.blockGap),
                _GroupTitle(title: group.key, colors: c),
                for (final row in group.value)
                  _StatRow(
                    label: statLabel(row.key),
                    value: statValue(row.key, row.value),
                    colors: c,
                  ),
              ],
              const SizedBox(height: DsSpacing.blockGap),
              _GroupTitle(title: L10n.tr('ui-schedule.s16'), colors: c),
              for (final entry in local.entries)
                _StatRow(
                  label: entry.key,
                  value: '${entry.value}',
                  colors: c,
                ),
              if (widget.state.serverStats == null)
                Padding(
                  padding: const EdgeInsets.only(top: DsSpacing.liGap),
                  child: Text(
                    L10n.tr('ui-schedule.s17'),
                    style: DsTypography.small.copyWith(color: c.labelTertiary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle({required this.title, required this.colors});

  final String title;
  final DsColors colors;

  @override
  Widget build(BuildContext context) => Text(
    title,
    style: DsTypography.smallStrong.copyWith(color: colors.labelPrimary),
  );
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.label,
    required this.value,
    required this.colors,
  });

  final String label;
  final String value;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.liGap),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
          ),
          const SizedBox(width: DsSpacing.liGap),
          Text(
            value,
            style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
          ),
        ],
      ),
    );
  }
}
