// 过程组折叠头的左对齐（2026-12-16 真机反馈：「调用工具怎么显示在中间？
// 点击展开后，又左对齐」）。
//
// 列表行框是 Center → ConstrainedBox(maxWidth) → Padding：列宽按内容收缩。
// 折叠时只剩组头，Row 若是 mainAxisSize.min，整列缩成字宽、被 Center 居中；
// 展开后 DsToolRow 撑满列宽，组头才回到左缘。组头必须始终占满正文列宽。

import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/process_group.dart';
import 'package:dshchat/ui/tool_glyph.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const double _pageWidth = 360;

Widget _host({required bool expanded}) {
  final group = ChatMessage(
    role: 'process',
    text: '',
    seq: 1,
    toolCalls: [
      ToolCallInfo(callId: 'c1', name: 'bash', phrases: const ['执行了命令']),
    ],
  );
  // 与 chat_list.dart 的 _buildRow 同构（Center + ConstrainedBox + 左右页边距）。
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: ConstrainedBox(
          key: const ValueKey('column'),
          constraints: const BoxConstraints(maxWidth: _pageWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpacing.screenPad),
            child: DsProcessGroup(
              group: group,
              colors: const DsColors(false),
              detail: WorkStepsDetail.detailed,
              expanded: expanded,
              onToggle: () {},
            ),
          ),
        ),
      ),
    ),
  );
}

double _headerLeft(WidgetTester tester) {
  final ink = find
      .ancestor(of: find.byType(ToolGlyph).first, matching: find.byType(InkWell))
      .first;
  return tester.getTopLeft(ink).dx;
}

void main() {
  const columnWidth = _pageWidth - DsSpacing.screenPad * 2;
  double headerEdge(WidgetTester tester) =>
      tester.getTopLeft(find.byKey(const ValueKey('column'))).dx +
      DsSpacing.screenPad;

  testWidgets('折叠的过程组头贴正文左缘，不被外层 Center 居中', (tester) async {
    await tester.pumpWidget(_host(expanded: false));
    final ink = find
        .ancestor(
          of: find.byType(ToolGlyph).first,
          matching: find.byType(InkWell),
        )
        .first;
    expect(_headerLeft(tester), headerEdge(tester));
    expect(tester.getSize(ink).width, columnWidth, reason: '组头要撑满正文列宽');
  });

  testWidgets('展开后组头与工具行同一左缘', (tester) async {
    await tester.pumpWidget(_host(expanded: true));
    expect(find.byType(DsToolRow), findsOneWidget);
    expect(_headerLeft(tester), headerEdge(tester));
  });
}
