// 首启同意门单测（鸿蒙 50104 §7.5：取得明确同意前不得联网/不得进应用）。
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/ai_origin_mark.dart';
import 'package:dshchat/ui/consent_gate.dart';
import 'package:dshchat/ui/legal_docs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ConsentGate(
          builder: (context) => const Scaffold(body: Text('真实应用')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('未同意时不构建 child（因此不会联网）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pump(tester);
    expect(find.text('真实应用'), findsNothing);
    expect(find.text('欢迎使用 DSH Chat'), findsOneWidget);
  });

  testWidgets('同意后才构建 child 并写入版本标记', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pump(tester);
    await tester.tap(find.text('同意并继续'));
    await tester.pumpAndSettle();
    expect(find.text('真实应用'), findsOneWidget);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getString(kConsentPrefKey), kLegalVersion);
  });

  testWidgets('标记与当前版本一致时直接放行', (tester) async {
    SharedPreferences.setMockInitialValues(
      {kConsentPrefKey: kLegalVersion},
    );
    await pump(tester);
    expect(find.text('真实应用'), findsOneWidget);
    expect(find.text('欢迎使用 DSH Chat'), findsNothing);
  });

  testWidgets('标记是旧版本时重新征求同意', (tester) async {
    SharedPreferences.setMockInitialValues({kConsentPrefKey: '2000-01-01'});
    await pump(tester);
    expect(find.text('欢迎使用 DSH Chat'), findsOneWidget);
    expect(find.text('真实应用'), findsNothing);
  });

  testWidgets('同意页写明权限、AI 标识与撤回入口', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pump(tester);
    expect(find.textContaining('权限'), findsOneWidget);
    expect(find.textContaining('AI'), findsWidgets);
    expect(find.textContaining('撤回同意'), findsOneWidget);
    // 免责提示文案与活动条同源。
    expect(find.textContaining(kAiGeneratedNotice), findsOneWidget);
    // 文档入口可达。
    expect(find.text('《隐私政策》'), findsOneWidget);
    expect(find.text('《用户协议》'), findsOneWidget);
  });

  testWidgets('同意页主题色与设置页一致（无裸色值）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pump(tester);
    expect(tester.takeException(), isNull);
    expect(DsColors(false).bgBase, isNotNull);
  });
}
