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

/// 设置页按分类折叠：诊断项在「诊断与关于」分类里，先展开它。
Future<void> _openDiag(WidgetTester tester) async {
  final header = find.text('诊断与关于');
  await tester.ensureVisible(header);
  await tester.pumpAndSettle();
  await tester.tap(header);
  await tester.pumpAndSettle();
}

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
    await _openDiag(tester);
    final row = find.text('读取诊断日志');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump();

    expect(find.textContaining('只收下前 3 行'), findsOneWidget);
    expect(find.textContaining('分享日志文件'), findsWidgets);
    expect(tester.takeException(), isNull);

    dir.deleteSync(recursive: true);
  });

  testWidgets('清理诊断日志：先确认再清空，提示里给出前后大小', (tester) async {
    SharedPreferences.setMockInitialValues({});
    appSettings.setDiagLog(true);

    final dir = Directory.systemTemp.createTempSync('dshlog_clear');
    DshLog.init('${dir.path}/dsh.log');
    for (var i = 0; i < 30; i++) {
      DshLog.w('line $i ${'z' * 40}');
    }
    expect(DshLog.byteCount(), greaterThan(1000));

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          colors: DsColors(false),
          gateway: null,
          onDisconnect: () async {},
        ),
      ),
    );
    await _openDiag(tester);
    final row = find.text('清理诊断日志');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 一按就清会把「正要发给开发者看的现场」抹掉，所以必须先问。
    expect(find.text('清理诊断日志？'), findsOneWidget);
    expect(DshLog.byteCount(), greaterThan(1000), reason: '确认之前不许动文件');

    await tester.tap(find.text('清空'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(DshLog.byteCount(), lessThan(200), reason: '清空后只剩会话分隔');
    expect(find.textContaining('诊断日志已清空'), findsOneWidget);
    expect(tester.takeException(), isNull);

    dir.deleteSync(recursive: true);
  });

  testWidgets('清理诊断日志：点取消什么都不做', (tester) async {
    SharedPreferences.setMockInitialValues({});
    appSettings.setDiagLog(true);

    final dir = Directory.systemTemp.createTempSync('dshlog_cancel');
    DshLog.init('${dir.path}/dsh.log');
    DshLog.w('keep me please');
    final before = DshLog.byteCount();
    expect(before, greaterThan(0));

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          colors: DsColors(false),
          gateway: null,
          onDisconnect: () async {},
        ),
      ),
    );
    await _openDiag(tester);
    final row = find.text('清理诊断日志');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(DshLog.byteCount(), before);
    expect(DshLog.tailText(), contains('keep me please'));
    expect(tester.takeException(), isNull);

    dir.deleteSync(recursive: true);
  });
}
