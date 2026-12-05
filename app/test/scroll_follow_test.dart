import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/ui/scroll_follow.dart';

void main() {
  // 构造一个最小可用的 ScrollMetrics，供通知断言使用。
  FixedScrollMetrics metrics({
    double minScrollExtent = 0,
    double maxScrollExtent = 1000,
    double pixels = 0,
    double viewportDimension = 600,
  }) {
    return FixedScrollMetrics(
      minScrollExtent: minScrollExtent,
      maxScrollExtent: maxScrollExtent,
      pixels: pixels,
      viewportDimension: viewportDimension,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1.0,
    );
  }

  group('shouldAutoFollow', () {
    test('只有粘性意图 + 有内容才跟随', () {
      expect(
        shouldAutoFollow(wantsBottom: true, hasItems: true, streaming: true),
        isTrue,
      );
      expect(
        shouldAutoFollow(wantsBottom: true, hasItems: true, streaming: false),
        isTrue,
      );
    });

    test('用户拖拽撤销意图后不再跟随（即使仍在底部）', () {
      // 关键回归：companion 曾用瞬时 isAtBottom 当守卫，流式一来就自锁；
      // 这里 hasItems/streaming 都为真，但 wantsBottom=false 必须拒绝。
      expect(
        shouldAutoFollow(wantsBottom: false, hasItems: true, streaming: true),
        isFalse,
      );
    });

    test('空列表不跟随', () {
      expect(
        shouldAutoFollow(wantsBottom: true, hasItems: false, streaming: false),
        isFalse,
      );
    });
  });

  group('shouldAnimateFollow', () {
    test('流式 jumpTo（动画追不上 token），非流式 animateTo', () {
      expect(shouldAnimateFollow(true), isFalse);
      expect(shouldAnimateFollow(false), isTrue);
    });
  });

  group('shouldShowFab', () {
    test('离开底部且非滚动中才显示', () {
      expect(shouldShowFab(atBottom: false, scrolling: false), isTrue);
      expect(shouldShowFab(atBottom: true, scrolling: false), isFalse);
      expect(shouldShowFab(atBottom: false, scrolling: true), isFalse);
      expect(shouldShowFab(atBottom: true, scrolling: true), isFalse);
    });
  });

  group('computeAtBottom', () {
    test('extentAfter 在容差内算贴底', () {
      expect(computeAtBottom(maxScrollExtent: 1000, pixels: 1000 - 24), isTrue);
      expect(
        computeAtBottom(maxScrollExtent: 1000, pixels: 1000 - 23.9),
        isTrue,
      );
    });

    test('超过容差不算贴底', () {
      expect(
        computeAtBottom(maxScrollExtent: 1000, pixels: 1000 - 24.1),
        isFalse,
      );
    });

    test('内容不足一屏（maxScrollExtent 为负/0）也算贴底', () {
      expect(computeAtBottom(maxScrollExtent: 0, pixels: 0), isTrue);
    });
  });

  group('freezeSnapshot', () {
    test('空表返回 null（companion 固化空表事故防线）', () {
      expect(freezeSnapshot<int>(<int>[]), isNull);
    });

    test('非空表返回不可修改的副本，源表后续改动不影响快照', () {
      final source = <int>[1, 2, 3];
      final snap = freezeSnapshot(source);
      expect(snap, isNotNull);
      expect(snap, equals(<int>[1, 2, 3]));
      source.add(4);
      expect(snap, equals(<int>[1, 2, 3]));
      expect(() => snap!.add(9), throwsUnsupportedError);
    });

    test('单条也有效', () {
      expect(freezeSnapshot<String>(['a']), equals(['a']));
    });
  });

  group('isUserScrollGesture', () {
    test('用户拖拽（dragDetails 非空）才撤销意图', () {
      final m = metrics();
      final start = ScrollStartNotification(
        metrics: m,
        context: _FakeContext(),
        dragDetails: DragStartDetails(),
      );
      final update = ScrollUpdateNotification(
        metrics: m,
        context: _FakeContext(),
        dragDetails: DragUpdateDetails(globalPosition: Offset.zero),
      );
      expect(isUserScrollGesture(start), isTrue);
      expect(isUserScrollGesture(update), isTrue);
    });

    test('程序滚动（dragDetails 为 null）不算用户手势', () {
      final m = metrics();
      final start = ScrollStartNotification(
        metrics: m,
        context: _FakeContext(),
      );
      final update = ScrollUpdateNotification(
        metrics: m,
        context: _FakeContext(),
      );
      expect(isUserScrollGesture(start), isFalse);
      expect(isUserScrollGesture(update), isFalse);
    });

    test('UserScrollNotification 在程序滚动也会发，绝不当用户手势', () {
      final m = metrics();
      final user = UserScrollNotification(
        metrics: m,
        context: _FakeContext(),
        direction: ScrollDirection.reverse,
      );
      expect(isUserScrollGesture(user), isFalse);
    });

    test('其它通知类型一律不算', () {
      final m = metrics();
      expect(
        isUserScrollGesture(
          ScrollEndNotification(metrics: m, context: _FakeContext()),
        ),
        isFalse,
      );
    });
  });

  group('kInitialWantsBottom', () {
    test('会话切换重置为真', () {
      expect(kInitialWantsBottom, isTrue);
    });
  });

  group('isBlockOffscreen（钉住提问卡的显隐判据）', () {
    test('整块在视口里 → 看得见', () {
      expect(isBlockOffscreen(top: 100, height: 40, viewport: 600), isFalse);
    });

    test('整块滑到视口上方去了 → 看不见（用户往上拉太远）', () {
      expect(isBlockOffscreen(top: -40, height: 40, viewport: 600), isTrue);
    });

    test('整块落在视口下方 → 看不见', () {
      expect(isBlockOffscreen(top: 600, height: 40, viewport: 600), isTrue);
    });

    test('贴着上沿还剩半行 → 仍算看得见（别在边界上抖）', () {
      expect(isBlockOffscreen(top: -20, height: 40, viewport: 600), isFalse);
    });

    test('还没布局（视口高 0）→ 当看得见，别先冒卡片', () {
      expect(isBlockOffscreen(top: 0, height: 40, viewport: 0), isFalse);
    });
  });

  group('pickPinnedQuestion（翻到哪一轮就钉哪一轮的提问）', () {
    // 候选位置是**内容坐标**：scrollOffset 就是视口上沿在内容里的位置。
    QuestionPinCandidate pin(String key, double top) =>
        QuestionPinCandidate(key: key, top: top, bottom: top + 40);

    test('没有提问行 → 不钉', () {
      expect(
        pickPinnedQuestion(candidates: const [], scrollOffset: 900),
        isNull,
      );
    });

    test('提问还在视口里 → 不钉', () {
      expect(
        pickPinnedQuestion(candidates: [pin('q2', 1000)], scrollOffset: 900),
        isNull,
      );
    });

    test('只有一条翻上去了 → 钉它', () {
      expect(
        pickPinnedQuestion(
          candidates: [pin('q1', 100), pin('q2', 1000)],
          scrollOffset: 900,
        ),
        'q1',
      );
    });

    test('往上翻历史：钉的是视口上方最近的那条，不是最新那条', () {
      expect(
        pickPinnedQuestion(
          candidates: [pin('q1', 100), pin('q2', 400), pin('q3', 1500)],
          scrollOffset: 900,
        ),
        'q2',
      );
    });

    test('还差半行才算翻上去 → 不钉（和 isBlockOffscreen 同口径）', () {
      expect(
        pickPinnedQuestion(candidates: [pin('q1', 880)], scrollOffset: 900),
        isNull,
      );
      expect(
        pickPinnedQuestion(candidates: [pin('q1', 860)], scrollOffset: 900),
        'q1',
      );
    });

    test('从没构建过的更早提问也算「在上方」（-∞ 占位）', () {
      // chat_list 里对「排在最前一条已构建提问之前、但没被量过」的行用 -∞ 占位：
      // 它必然在视口上方，不能让整张卡片因此消失（2026-12-03 用户反馈）。
      expect(
        pickPinnedQuestion(
          candidates: [
            QuestionPinCandidate(
              key: 'old',
              top: double.negativeInfinity,
              bottom: double.negativeInfinity,
            ),
            pin('q2', 1200),
          ],
          scrollOffset: 900,
        ),
        'old',
      );
    });
  });

  group('shouldRepinAfterSettle（解冻后补不补滚底）', () {
    test('想贴底、偏离了、内容长高了 → 补滚（流式正文追底）', () {
      expect(
        shouldRepinAfterSettle(
          wantsBottom: true,
          atBottom: false,
          extentWhenScrollStarted: 1000,
          extentNow: 1200,
        ),
        isTrue,
      );
    });

    test('内容没变 → 不补（那是输入框自滚，拽回去会一沉一浮）', () {
      expect(
        shouldRepinAfterSettle(
          wantsBottom: true,
          atBottom: false,
          extentWhenScrollStarted: 1000,
          extentNow: 1000,
        ),
        isFalse,
      );
    });

    test('内容变短 → 也不补', () {
      expect(
        shouldRepinAfterSettle(
          wantsBottom: true,
          atBottom: false,
          extentWhenScrollStarted: 1000,
          extentNow: 900,
        ),
        isFalse,
      );
    });

    test('已经到了底，或者用户不想贴底 → 不补', () {
      expect(
        shouldRepinAfterSettle(
          wantsBottom: true,
          atBottom: true,
          extentWhenScrollStarted: 1000,
          extentNow: 1200,
        ),
        isFalse,
      );
      expect(
        shouldRepinAfterSettle(
          wantsBottom: false,
          atBottom: false,
          extentWhenScrollStarted: 1000,
          extentNow: 1200,
        ),
        isFalse,
      );
    });
  });

}

/// 仅供构造通知用：ScrollNotification.context 是必填但判据不读它。
/// 用 implements + 自定义 noSuchMethod，让 Dart 为缺失成员生成转发器。
class _FakeContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
