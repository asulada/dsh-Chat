part of 'tokens.dart';

/// DS Bot 身份色（2026-12-16，docs/design-tokens.md §4.y）。
///
/// 照搬上游 DS Bot 的 ink 数据契约（`ds-bot/src/shared/inks.js` 的 INKS/
/// LEGACY_INKS + `theme-palette.js` 的 resolveInkColor）：name→浅/深一对色,
/// `#rrggbb` 原样使用, 重命名过的旧 id 先映射到新名, 未知/缺席回落到 gray。
/// 这是**数据契约**（桥下发的 bot.color 就是这些 id）, 不是官方资产复制。
///
/// 单独拆 part 而不塞 tokens.dart：后者已含 DsPalette/DsColors/DsTypography,
/// 再塞色表会逼近宪法 §7 的 500 行硬限; 引用方只 import `design/tokens.dart`。
abstract final class DsInks {
  /// name → [浅色值, 深色值]。与上游 INKS 逐值一致, 保证同一 bot 在两端同色。
  static const Map<String, List<Color>> palette = {
    'deepseek': [Color(0xFF4D6BFE), Color(0xFF6A84FF)],
    'charcoal': [Color(0xFF141416), Color(0xFFF1F2F4)],
    'graphite': [Color(0xFF2D2D2D), Color(0xFFD6D6DA)],
    'rose': [Color(0xFFEC2F6B), Color(0xFFFF5A7A)],
    'sky': [Color(0xFF0AA8D6), Color(0xFF2EE6E0)],
    'tangerine': [Color(0xFFFF6900), Color(0xFFFF8A2E)],
    'cobalt': [Color(0xFF082DFF), Color(0xFF5C78FF)],
    'black': [Color(0xFF000000), Color(0xFFFFFFFF)],
    'brown': [Color(0xFF9A6B44), Color(0xFF7C5332)],
    'red': [Color(0xFFFF3E51), Color(0xFFE02135)],
    'orange': [Color(0xFFFF6B1A), Color(0xFFFF5E00)],
    'yellow': [Color(0xFFFFB020), Color(0xFFF59E0B)],
    'green': [Color(0xFF10B981), Color(0xFF059669)],
    'cyan': [Color(0xFF06B6D4), Color(0xFF0891B2)],
    'blue': [Color(0xFF2563EB), Color(0xFF3B82F6)],
    'violet': [Color(0xFF8B5CF6), Color(0xFF7C3AED)],
    'magenta': [Color(0xFFF43F85), Color(0xFFE11D74)],
    'gray': [Color(0xFF8A8F98), Color(0xFF6E737B)],
    'aurora': [Color(0xFF00B8D4), Color(0xFF2EE6E0)],
  };

  /// 重命名过的旧 id → 新 id（上游 LEGACY_INKS）。
  static const Map<String, String> legacy = {
    'kimi': 'charcoal',
    'zai': 'graphite',
    'minimax': 'rose',
    'stepfun': 'sky',
    'mimo': 'tangerine',
    'qwen': 'cobalt',
  };

  static final RegExp _hex = RegExp(r'^#[0-9a-fA-F]{6}$');

  /// true = `#rrggbb`。
  static bool isHex(String? color) =>
      color != null && _hex.hasMatch(color);

  /// color 归一化后的 ink 名：自己是 ink → 自身；是 legacy → 新名；否则 gray。
  static String inkName(String? color) {
    if (color == null) return 'gray';
    if (palette.containsKey(color)) return color;
    final renamed = legacy[color];
    if (renamed != null && palette.containsKey(renamed)) return renamed;
    return 'gray';
  }

  /// 把一个 bot/作者 color 解析成当前主题下的实际色值。
  /// `#rrggbb` 原样；命名色按明暗取档；未知/空回落 gray。
  static Color resolve(String? color, {required bool dark}) {
    if (isHex(color)) {
      return Color(int.parse(color!.substring(1), radix: 16) | 0xFF000000);
    }
    final pair = palette[inkName(color)]!;
    return pair[dark ? 1 : 0];
  }
}

/// 让 DsColors 直接解析 bot/作者色，UI 层不碰裸色值。
extension DsInkColors on DsColors {
  Color inkOf(String? color) => DsInks.resolve(color, dark: dark);
}
