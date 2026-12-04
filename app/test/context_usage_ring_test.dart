// 输入条右侧的上下文环：新会话必须能显示出占用量（2026-12-04 真机反馈）。
//
// 现场：新建对话 → 发第一条 → 环一直是空的，直到退出重进这个会话才出现数字。
// 根因：环形只在 `sessionId` 变化或「轮末（streaming 由真变假）」时重拉用量，
// 而 `ComposerBar._trailing` 构造 `ComposerUsageRing` 时**没传 streaming**，
// `turnJustEnded` 永远算不出来。新会话的 sessionId 是发第一条时才有的，那一刻
// 首轮请求还没结束、桥还没写 `contextPressure`，`_value` 拿到 null 就再也不重拉。
//
// 这里守住两件事：轮末会重拉一次；同一会话内重建（streaming 不变）不重复打网络。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 只假 `request` 一层：`contextUsage` 是 `extension GatewayApi on GatewayClient`
/// 上的方法，子类覆盖不了它，只能从它转去的 `request` 层做手脚。
/// `pressure` 为 null 时模拟新会话「桥还没写 contextPressure 投影」。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  int calls = 0;
  Map<String, dynamic>? pressure;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    if (type != 'context-usage') return <String, dynamic>{};
    calls++;
    return <String, dynamic>{'contextPressure': pressure};
  }
}

Widget _host(GatewayClient gw, String? sid, {required bool streaming}) =>
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: ComposerUsageRing(
            colors: const DsColors(false),
            gateway: gw,
            sessionId: sid,
            streaming: streaming,
          ),
        ),
      ),
    );

void main() {
  testWidgets('新会话首轮无数据不画环，轮末拿到用量就画出来', (tester) async {
    final gw = _FakeGateway();

    // 首轮进行中：桥还没写 contextPressure。
    await tester.pumpWidget(_host(gw, 's1', streaming: true));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(gw.calls, 1);

    // 轮末：用量有了，streaming 由真变假 → 必须重拉。
    gw.pressure = <String, dynamic>{
      'pressureTokens': 1200,
      'projectedTokens': 1300,
      'contextWindow': 12000,
    };
    await tester.pumpWidget(_host(gw, 's1', streaming: false));
    await tester.pump();

    expect(find.text('10'), findsOneWidget);
    expect(gw.calls, 2);
  });

  testWidgets('streaming 不变的重建不重复请求', (tester) async {
    final gw = _FakeGateway()
      ..pressure = <String, dynamic>{
        'pressureTokens': 6000,
        'contextWindow': 12000,
      };

    await tester.pumpWidget(_host(gw, 's1', streaming: false));
    await tester.pump();
    expect(gw.calls, 1);
    expect(find.text('50'), findsOneWidget);

    // 同会话内 rebuild（不动 streaming）：不该再打一次网络。
    await tester.pumpWidget(_host(gw, 's1', streaming: false));
    await tester.pump();
    expect(gw.calls, 1);
  });

  testWidgets('还没有会话号时不请求、不占位', (tester) async {
    final gw = _FakeGateway();

    await tester.pumpWidget(_host(gw, null, streaming: false));
    await tester.pump();
    expect(gw.calls, 0);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // 会话建好（第一条消息发出）→ 拉一次。
    await tester.pumpWidget(_host(gw, 's9', streaming: true));
    await tester.pump();
    expect(gw.calls, 1);
  });
}
