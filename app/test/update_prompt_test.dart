import 'package:dshchat/bridge/release_check.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/update_prompt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  ReleaseInfo rel(String tag) => ReleaseInfo(
        tag: tag,
        apkUrl: 'https://example.invalid/a.apk',
        apkName: 'a.apk',
      );

  testWidgets('更新弹窗显示「本次更新」变更清单', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: UpdatePromptDialog(
          latest: rel('v1.0.42'),
          localVersion: '1.0.41+43',
          colors: const DsColors(false),
          changes: const ['feat(ui): 粘性收起条', 'fix(ui): 免责提示贴底'],
        ),
      ),
    );
    expect(find.text('发现新版本 v1.0.42'), findsOneWidget);
    expect(find.text('本次更新'), findsOneWidget);
    expect(find.text('feat(ui): 粘性收起条'), findsOneWidget);
    expect(find.text('fix(ui): 免责提示贴底'), findsOneWidget);
  });

  testWidgets('没有变更清单时不显示该区块', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: UpdatePromptDialog(
          latest: rel('v1.0.42'),
          localVersion: '1.0.41+43',
          colors: const DsColors(false),
        ),
      ),
    );
    expect(find.text('本次更新'), findsNothing);
  });
}
