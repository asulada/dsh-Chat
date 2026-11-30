/// AI 生成内容的显式标识（角标「AI」）。
///
/// 依据：鸿蒙 50104 §12.17 要求对文本等生成合成内容添加显式标识；《人工智能
/// 生成合成内容标识办法》要求提示可被用户明显感知。这里放在助手消息正文
/// 右上角，属「交互界面/文字周边」的显著位置，配 Tooltip 与 Semantics（读屏
/// 能读到完整说明），保证不是只有一个装饰性小字。
///
/// 标识样式写在用户协议里（lib/ui/legal_docs.dart 第四节），改样式要同步改文本。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';

/// 用户协议里承诺的标识文案；Tooltip 与读屏共用一份，避免两处漂移。
const String kAiOriginTooltip = '内容由人工智能生成，请注意核实';

/// 等待/空闲态的提示文案（会话页「活动」条在思考无输出、命令无结果、
/// 等待中的空档展示）。用词比角标 Tooltip 更直接：提醒用户此刻屏幕上的
/// 内容来自 AI，请注意甄别使用。
const String kAiGeneratedNotice = '内容由AI生成，请注意甄别使用';

class AiOriginMark extends StatelessWidget {
  const AiOriginMark({super.key, required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Semantics(
      label: kAiOriginTooltip,
      button: false,
      child: Tooltip(
        message: kAiOriginTooltip,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.aiMarkPadH,
            vertical: DsSpacing.aiMarkPadV,
          ),
          decoration: BoxDecoration(
            color: c.bgLayer1,
            borderRadius: BorderRadius.circular(DsSpacing.aiMarkRadius),
          ),
          child: Text(
            'AI',
            style: DsTypography.citation.copyWith(
              color: c.labelTertiary,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ),
    );
  }
}

/// 正文右上角的角标行：只有真的在展示内容时才占位（空消息不出角标）。
class AiOriginMarkRow extends StatelessWidget {
  const AiOriginMarkRow({
    super.key,
    required this.colors,
    required this.visible,
  });

  final DsColors colors;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Align(
        alignment: Alignment.centerRight,
        child: AiOriginMark(colors: colors),
      ),
    );
  }
}
