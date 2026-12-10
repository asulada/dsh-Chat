// 钉住的本轮提问卡：判据纯函数 + 卡片渲染。
//
// 判据口径（对照 asulada/dsh-chat 的 pickPinnedQuestion）：按行序给出候选，
// 返回最后一条**已完全滚出视口上沿**的提问；都没滚出去就返回 null（不冒卡片）。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/pinned_question.dart';
import 'package:dshchat/ui/scroll_follow.dart';

void main() {
  group('pickPinnedQuestion', () {
    test('一条都没滚出去：不钉', () {
      expect(
        pickPinnedQuestion(
          candidates: const [
            QuestionPinCandidate(key: 'u1', top: 100, bottom: 140),
          ],
          scrollOffset: 0,
        ),
        isNull,
      );
    });

    test('最后一条滚出上沿：钉它', () {
      expect(
        pickPinnedQuestion(
          candidates: const [
            QuestionPinCandidate(key: 'u1', top: 10, bottom: 50),
          ],
          scrollOffset: 60,
        ),
        'u1',
      );
    });

    test('半行还露在视口里不算滚出去', () {
      expect(
        pickPinnedQuestion(
          candidates: const [
            QuestionPinCandidate(key: 'u1', top: 10, bottom: 50),
          ],
          scrollOffset: 40,
        ),
        isNull,
      );
    });

    test('多条滚出去：钉离视口最近的那条（最后一条）', () {
      expect(
        pickPinnedQuestion(
          candidates: const [
            QuestionPinCandidate(key: 'u1', top: -100, bottom: -60),
            QuestionPinCandidate(key: 'u2', top: 0, bottom: 40),
            QuestionPinCandidate(key: 'u3', top: 400, bottom: 440),
          ],
          scrollOffset: 60,
        ),
        'u2',
      );
    });

    test('被回收的旧行（-inf）不会盖掉量得到的较新行', () {
      expect(
        pickPinnedQuestion(
          candidates: const [
            QuestionPinCandidate(
              key: 'u1',
              top: double.negativeInfinity,
              bottom: double.negativeInfinity,
            ),
            QuestionPinCandidate(key: 'u2', top: -5, bottom: -1),
          ],
          scrollOffset: 10,
        ),
        'u2',
      );
    });
  });

  group('isBlockOffscreen', () {
    test('整块在视口上方 / 下方都算看不见', () {
      expect(
        isBlockOffscreen(top: -120, height: 100, viewport: 600),
        isTrue,
      );
      expect(
        isBlockOffscreen(top: 600, height: 100, viewport: 600),
        isTrue,
      );
      expect(
        isBlockOffscreen(top: 100, height: 100, viewport: 600),
        isFalse,
      );
    });

    test('还没布局（viewport=0）当看得见', () {
      expect(isBlockOffscreen(top: 0, height: 100, viewport: 0), isFalse);
    });
  });

  group('PinnedQuestionCard', () {
    Future<void> pump(WidgetTester tester, {required bool expanded}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PinnedQuestionCard(
              text: '帮我把这段长文总结成三条要点，注意保留数字。',
              images: 2,
              colors: const DsColors(false),
              expanded: expanded,
              onToggle: () {},
            ),
          ),
        ),
      );
    }

    testWidgets('折叠态单行、带图片张数', (tester) async {
      await pump(tester, expanded: false);
      final text = tester.widget<Text>(find.textContaining('帮我把这段长文'));
      expect(text.maxLines, 1);
      expect(find.byIcon(Icons.expand_more), findsOneWidget);
      expect(find.byIcon(Icons.expand_less), findsNothing);
    });

    testWidgets('展开态显示全文与图片占位', (tester) async {
      await pump(tester, expanded: true);
      expect(find.textContaining('［图片 ×2］'), findsOneWidget);
      expect(find.byIcon(Icons.expand_less), findsOneWidget);
    });

    testWidgets('点卡片回调 onToggle', (tester) async {
      var toggled = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PinnedQuestionCard(
              text: '问题',
              colors: const DsColors(false),
              expanded: false,
              onToggle: () => toggled++,
            ),
          ),
        ),
      );
      await tester.tap(find.byType(PinnedQuestionCard));
      expect(toggled, 1);
    });
  });
}
