/// 软键盘弹出时收起底部常驻条（2026-12-13 用户口径）：
/// 「软键盘弹出来，『回答由 AI 生成，仅供参考』整个栏目可不显示，
///  包括会话中的状态栏等等都可以隐藏，待软键盘收缩后出来。」
///
/// 键盘一占就是四成屏高，这些常驻条不参与输入、还把会话可视区挤得更窄，
/// 所以 `composer_build.dart` 的免责声明与 `chat_page.dart` 的活动条/目标条/
/// 排队条/任务条都按 `MediaQuery.viewInsets.bottom > 0` 收起，键盘一收自己回来。
///
/// 这里测最容易观测的那一条（免责声明）：键盘态由上层算好、以 `hideDisclaimer`
/// 传给 `Composer` —— **不能**在 Composer 里读 `MediaQuery.viewInsets`，
/// `Scaffold` 的 `resizeToAvoidBottomInset` 会把 body 的 bottom inset 去掉。
/// 所以用例直接走这个 flag：关→显示，开→收起，关→恢复。
library;

import 'package:dshchat/design/l10n.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpWithHide(WidgetTester tester, bool hide) async {
    tester.view.physicalSize = const Size(1080, 2440);
    tester.view.devicePixelRatio = 3.13;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          key: ValueKey<bool>(hide),
          data: MediaQueryData(
            size: const Size(346, 781),
            viewInsets: EdgeInsets.only(bottom: hide ? 900 : 0),
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Composer(
                hideDisclaimer: hide,
                colors: DsColors(true),
                onSend: (_) {},
                onSendWithImages: (_, _) {},
                onCancel: () {},
                onCommand: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('键盘弹出时免责声明收起，键盘收起后回来', (tester) async {
    final label = L10n.tr('composer.s63');

    await pumpWithHide(tester, false);
    expect(find.text(label), findsOneWidget, reason: '无键盘时应显示免责声明');

    await pumpWithHide(tester, true);
    expect(find.text(label), findsNothing, reason: '键盘弹出时应收起免责声明');

    await pumpWithHide(tester, false);
    expect(find.text(label), findsOneWidget, reason: '键盘收起后应恢复');
  });
}
