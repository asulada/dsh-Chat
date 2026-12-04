/// 设置页「读取诊断日志」的诚实性：剪贴板被系统截断时必须说出来。
///
/// 2026-12-04 真机反馈：ColorOS 上整份复制只留几十行，界面却报「已复制」。
/// 现在写完就立刻读回来对账，少的行数直接写在提示里。
library;

import 'dart:io';

import 'package:dshchat/bridge/dlog.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/settings_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('剪贴板只收下前面几行时，提示里明说几行、并指向分享', (tester) async {
    SharedPreferences.setMockInitialValues({});
    appSettings.setDiagLog(true);

    // 同步 IO：testWidgets 的时钟是假的，await 真文件操作会一直等不到。
    final dir = Directory.systemTemp.createTempSync('dshlog');
    DshLog.init('${dir.path}/dsh.log');
    for (var i = 0; i < 40; i++) {
      DshLog.w('line $i ${'x' * 20}');
    }

    var written = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          written = (call.arguments as Map<Object?, Object?>)['text'] as String;
          return null;
        case 'Clipboard.getData':
          // 模拟 ROM 上限：只留前三行
          return <String, Object>{
            'text': written.split('\n').take(3).join('\n'),
          };
      }
      return null;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          colors: DsColors(false),
          gateway: null,
          onDisconnect: () async {},
        ),
      ),
    );
    final row = find.text('读取诊断日志');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump();

    expect(find.textContaining('只收下前 3 行'), findsOneWidget);
    expect(find.textContaining('分享日志文件'), findsWidgets);
    expect(tester.takeException(), isNull);

    dir.deleteSync(recursive: true);
  });
}
