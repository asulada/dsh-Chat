import 'package:dshchat/bridge/release_check.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/update_prompt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('versionPartsOf：三段解析，脏值补 0', () {
    expect(versionPartsOf('1.0.27+28'), [1, 0, 27]);
    expect(versionPartsOf('2'), [2, 0, 0]);
    expect(versionPartsOf('x.y.z'), [0, 0, 0]);
    // 本仓 tag 形态：预发布段与构建号都不进三段
    expect(versionPartsOf('1.0.38-asulada.2+40'), [1, 0, 38]);
  });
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

  test('asulada 后缀：同基座抬 N 要提示，基座回退不提示降级', () {
    // 1.0.38-asulada.2 比装着的 asulada.1 新 → 弹
    expect(
      shouldPromptUpdate(
        localVersion: '1.0.38-asulada.1+40',
        latest: _rel('v1.0.38-asulada.2'),
      ),
      isTrue,
    );
    // 装的就是最新那个 asulada.N → 不弹
    expect(
      shouldPromptUpdate(
        localVersion: '1.0.38-asulada.2+41',
        latest: _rel('v1.0.38-asulada.2'),
      ),
      isFalse,
    );
    // 老装机独立版本线 2.0.0，远端是 1.0.x-asulada.N → 不提示降级
    expect(
      shouldPromptUpdate(
        localVersion: '2.0.0+39',
        latest: _rel('v1.0.38-asulada.9'),
      ),
      isFalse,
    );
  });
}
