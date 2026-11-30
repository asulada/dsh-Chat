import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/release_changes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('有变更时逐条显示标题', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReleaseChangesSection(
            colors: const DsColors(false),
            changes: const ['feat(ui): 粘性收起条', 'fix(ui): 免责提示贴底'],
          ),
        ),
      ),
    );
    expect(find.text('本次更新'), findsOneWidget);
    expect(find.text('feat(ui): 粘性收起条'), findsOneWidget);
    expect(find.text('fix(ui): 免责提示贴底'), findsOneWidget);
  });

  testWidgets('清单为空时整个区块不渲染', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReleaseChangesSection(
            colors: const DsColors(false),
            changes: const [],
          ),
        ),
      ),
    );
    expect(find.text('本次更新'), findsNothing);
  });

  testWidgets('超过上限只显示前若干条', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReleaseChangesSection(
            colors: const DsColors(false),
            changes: const ['a', 'b', 'c'],
            maxItems: 2,
          ),
        ),
      ),
    );
    expect(find.text('a'), findsOneWidget);
    expect(find.text('b'), findsOneWidget);
    expect(find.text('c'), findsNothing);
  });
}
