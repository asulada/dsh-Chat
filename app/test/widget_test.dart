// 冒烟测试：同意门 → 连接页。
//
// 2026-11-29 起首次启动先过隐私政策/用户协议门（ui/consent_gate.dart），
// 所以「启动即连接页」必须先给本地写入同意标记；未同意时应停在同意页。
import 'package:dshchat/main.dart';
import 'package:dshchat/ui/legal_docs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('已同意时启动直达连接页', (tester) async {
    SharedPreferences.setMockInitialValues({'legal_consent_version': kLegalVersion});
    await tester.pumpWidget(const DshChatApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('连接到 DSH Bridge'), findsOneWidget);
  });

  testWidgets('未同意时先停在同意页，点同意后才进连接页', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const DshChatApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 同意前不得出现连接页（否则等于无同意就进入业务并可能联网）。
    expect(find.text('连接到 DSH Bridge'), findsNothing);
    expect(find.text('欢迎使用 DSH Chat'), findsOneWidget);
    expect(find.text('同意并继续'), findsOneWidget);

    await tester.tap(find.text('同意并继续'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('连接到 DSH Bridge'), findsOneWidget);
  });
}
