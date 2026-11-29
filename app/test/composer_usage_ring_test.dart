// 上下文环内显示占比（2026-11-29 用户要求）。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) {
    if (type == 'context-usage') {
      return Future.value({
        'contextPressure': {
          'pressureTokens': 170000,
          'contextWindow': 1000000,
        },
      });
    }
    return super.request(type, payload);
  }
}

void main() {
  testWidgets('百分比显示在圆环内，不再另起文字', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ComposerUsageRing(
              colors: const DsColors(false),
              gateway: _FakeGateway(),
              sessionId: 's1',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('17'), findsOneWidget);
    expect(find.text('17%'), findsNothing);
    expect(find.text('上下文'), findsNothing);
  });
}
