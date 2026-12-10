// 跳转进度浮标（2026-12-11 用户反馈）：
// 「正文目录点击用户回答进行跳转，加载数据没有任何提示，过一段时间才跳过去」。
//
// 目录条目指向的那一轮可能还没进正文（更早的历史要按需翻页），
// `_jumpToEntry` 就一页页 `loadOlder()` 往前够，最坏 12 页、每页一次网络往返。
// 这期间正文一动不动、目录面板已经关掉，用户看到的就是「点了没反应」。
//
// 所以只要在翻页，就在正文顶上挂这块浮标：它只说两件事——还在翻、翻到第几页。

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';

/// 正文顶部的「正在向前翻页」浮标。
///
/// 不吃点击（外层套 `IgnorePointer`）：它只是状态提示，翻页中用户也不该
/// 误触到别的东西。
class JumpProgressHint extends StatelessWidget {
  const JumpProgressHint({super.key, required this.colors, required this.pages});

  final DsColors colors;

  /// 已经翻过去的页数（0 = 第一页还在路上）。
  final int pages;

  String get _label =>
      pages <= 0 ? '正在向前翻页，找这一轮…' : '正在向前翻页… 已翻 $pages 页';

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(DsSpacing.jumpHintRadius);
    return Semantics(
      // 读屏用户听得到「还在翻」，不必等浮标消失才知道点中了。
      liveRegion: true,
      label: _label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: DsSpacing.jumpHintMaxWidth),
        child: Container(
          // 描边与阴影挂外层、纯色面交给 Material：与钉住的提问卡同一套做法。
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: colors.borderL2),
            boxShadow: [
              BoxShadow(
                color: colors.shadow,
                blurRadius: 12,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Material(
            color: colors.inputFill,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.questionPinPadH,
                vertical: DsSpacing.questionPinPadV,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: DsSpacing.jumpHintSpinnerSize,
                    height: DsSpacing.jumpHintSpinnerSize,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.brand,
                    ),
                  ),
                  const SizedBox(width: DsSpacing.actionIconGap),
                  Flexible(
                    child: Text(
                      _label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DsTypography.small.copyWith(
                        color: colors.labelSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
