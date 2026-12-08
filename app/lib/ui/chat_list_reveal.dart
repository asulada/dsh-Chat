// 列表内输入框的「把光标滚进视口」请求，改由列表自己接管。
//
// 背景（2026-12-08 真机「正文里选择项的自定义输入框还是被遮挡了」）：
// 提问卡排在 `ChatList` 的 trailing 槽里跟消息一起滚，输入框拿到焦点／
// 键盘弹起／每次光标变化时，`EditableText` 会走
// `RenderEditable.showOnScreen(rect:)` → `RenderViewportBase.showInViewport`
// → `viewport.getOffsetToReveal(descendant, …)`。
//
// 这套 reveal 计算是在**普通**滚动视图上推出来的；本列表是
// `CustomScrollView(center:, anchor:)` 的两段结构，实测同一份几何它会算反：
// 输入框明明完整落在视口里，`getOffsetToReveal` 却给出 lead 为正、
// trailing 为负的一对值，于是框架把正文往下推一百多 dp，输入框正好落到
// 输入条底下（被渐隐带和输入条一起盖住）。
//
// 所以别再跟视角的计算较劲——在输入框和 viewport 之间插一层，把请求截下来，
// 换成列表自己的口径：贴底。滚到底时 trailing 的最后一块正好停在渐隐带之上，
// 输入框自然露出来（与 `ChatList._onFocusChanged` 同一个语义）。
//
// 为什么不做「焦点期间帧帧补贴底」：那会和用户拖拽打架（用户往上翻，
// 每帧都被拽回底部）。只在框架主动要 reveal 的那一下跳一次，拖拽路径
// 根本不调 showOnScreen，互不影响。

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// 把子树里发出的 `showOnScreen` 请求换掉：一旦命中就调 [onReveal]，
/// 不再向上传递给滚动视图。
class ListRevealSink extends SingleChildRenderObjectWidget {
  const ListRevealSink({super.key, required this.onReveal, super.child});

  /// 收到 reveal 请求时做什么（通常是「滚到底」）。
  final VoidCallback onReveal;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderListRevealSink(onReveal);

  @override
  void updateRenderObject(
      BuildContext context, RenderListRevealSink renderObject) {
    renderObject.onReveal = onReveal;
  }
}

/// [ListRevealSink] 的渲染体：只做一件事——把 `showOnScreen` 换掉。
class RenderListRevealSink extends RenderProxyBox {
  RenderListRevealSink(this.onReveal);

  VoidCallback onReveal;

  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    // 不再 super.showOnScreen(...)：那个请求会一路抛到外层 viewport，
    // 触发一次算错位置的隐式滚动。
    onReveal();
  }
}
