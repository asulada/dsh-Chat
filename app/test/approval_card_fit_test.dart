/// 长命令审批卡不许把「拒绝 / 允许一次」裁掉（2026-12-13 用户反馈
/// 「bug工具审批 都没显示完整」：面板里只露出标题和半个按钮）。
///
/// 根因：审批卡的 `reason`/`detail`（桥侧截 1200 字）原样铺开，长命令把卡片
/// 撑到超过面板上限，底部按钮被面板的 `ConstrainedBox(maxHeight)` 裁掉；
/// 面板内滚动没人会去滚。现在两段正文都走 `DsClampedText`
/// （`DsSpacing.approvalDetailMaxHeight`）+ 「展开全文」，按钮永远在卡片里。
library;

import 'package:dshchat/bridge/questions.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/hitl_state.dart';
import 'package:dshchat/ui/question_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

PendingApproval _approval({required String detail}) => PendingApproval(
  approvalId: 'ap-1',
  sessionId: 's1',
  toolName: 'plugin_manager',
  risk: 'full-access',
  reason: '工具需要越权访问插件目录',
  detail: detail,
);

Widget _body(HitlState hitl, {required double bodyHeight}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      height: bodyHeight,
      child: LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            HitlPanel(
              maxHeight: box.maxHeight * DsSpacing.hitlPanelBodyFraction,
              state: hitl,
              sessionId: 's1',
              colors: const DsColors(false),
              onAnswer: (_, _) {},
              onDecide: (_, _) {},
            ),
            const Expanded(child: SizedBox.expand()),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('1200 字命令预览下，两个决定按钮都在面板可见范围内', (tester) async {
    tester.view.physicalSize = const Size(1080, 2440);
    tester.view.devicePixelRatio = 3.13;
    addTearDown(tester.view.reset);
    final long = List.generate(60, (i) => '命令参数 ${i + 1}: --flag=value$i').join(' ');
    final hitl = HitlState()..onApprovalRequested(_approval(detail: long));

    await tester.pumpWidget(_body(hitl, bodyHeight: 640));
    await tester.pump();

    expect(tester.takeException(), isNull);
    for (final label in ['拒绝', '允许一次']) {
      final finder = find.text(label);
      expect(finder, findsOneWidget, reason: '$label 必须存在');
      // 按钮落在面板矩形内 = 没被裁掉
      final panelRect = tester.getRect(find.byType(HitlPanel));
      final btnRect = tester.getRect(finder);
      expect(
        btnRect.bottom <= panelRect.bottom + 0.5,
        isTrue,
        reason: '$label 被面板裁掉了（btn.bottom=${btnRect.bottom} panel.bottom=${panelRect.bottom}）',
      );
    }
    // 超长正文收起，出现「展开全文」
    expect(find.text('展开全文'), findsOneWidget);
  });

  testWidgets('短命令不出现「展开全文」（不该白给一个展开按钮）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2440);
    tester.view.devicePixelRatio = 3.13;
    addTearDown(tester.view.reset);
    final hitl = HitlState()
      ..onApprovalRequested(_approval(detail: 'plugin_manager install foo'));

    await tester.pumpWidget(_body(hitl, bodyHeight: 640));
    await tester.pump();

    expect(find.text('展开全文'), findsNothing);
    expect(find.text('允许一次'), findsOneWidget);
  });
}
