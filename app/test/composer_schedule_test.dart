// 定时任务入口收进输入条右侧（2026-11-29 用户要求）。
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('定时任务时钟在输入条右侧，且可点击', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Composer(
            colors: const DsColors(false),
            onSend: (_) {},
            onSendWithImages: (_, _) {},
            onCancel: () {},
            onCommand: (_) {},
            sessionId: 's1',
            showSchedule: true,
            onOpenSchedule: () => taps++,
          ),
        ),
      ),
    );
    await tester.pump();

    final icon = find.byIcon(Icons.schedule_outlined);
    expect(icon, findsOneWidget);
    final field = find.byType(TextField);
    expect(
      tester.getCenter(icon).dx,
      greaterThan(tester.getRect(field).right - 24),
    );
    await tester.tap(icon);
    await tester.pump();
    expect(taps, 1);
  });
}
