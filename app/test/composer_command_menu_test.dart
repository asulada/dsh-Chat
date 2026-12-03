/// 斜杠面板二级菜单（`/model`、`/permission`）的接线单测。
///
/// 守四条事实：
/// 1. 有能力位时 `/model` 面板换成 `command-options` 的可选项列表；
/// 2. 选中后发 `command-select`，optionId 必须是桥编码后的值（不是 label）；
/// 3. 普通命令 `/foo` 仍走整行直发（`onCommand('/foo')`），不触发选项帧；
/// 4. `commands-v1` 缺失时不出子菜单、不发选项帧，`/model` 仍走旧本地动作。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/command_frames.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 假网关：只记录请求帧、按帧类型回放应答，不建连。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<({String type, Map<String, dynamic> payload})> requests = [];
  final Map<String, Map<String, dynamic>> replies = {};

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type: type, payload: Map<String, dynamic>.from(payload)));
    return replies[type] ?? const <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);
}

const _modelA = 'provider-a';
const _modelB = 'provider-b';
final _optionA = encodeModelOptionId(_modelA, 'model-1');
final _optionB = encodeModelOptionId(_modelB, 'model-2');

Map<String, dynamic> _modelOptionsReply() => <String, dynamic>{
  'sessionId': 's1',
  'command': 'model',
  'options': <Map<String, dynamic>>[
    {
      'id': _optionA,
      'label': '模型甲',
      'detail': '分组一',
      'description': '描述甲',
      'selected': true,
    },
    {
      'id': _optionB,
      'label': '模型乙',
      'detail': '分组二',
      'description': '描述乙',
      'selected': false,
    },
  ],
};

Map<String, dynamic> _commandsReply(List<String> names) => <String, dynamic>{
  'sessionId': 's1',
  'commands': <Map<String, dynamic>>[
    for (final name in names)
      {'name': name, 'description': '$name 说明'},
  ],
  'builtinTokens': <String, dynamic>{},
};

Widget _app(Composer composer) =>
    MaterialApp(home: Scaffold(body: composer));

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  // 选项列表的 150ms 防抖 + AnimatedSize 收尾。
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  testWidgets('能力位齐时 /model 面板换成选项列表', (tester) async {
    final gw = _FakeGateway()
      ..capabilities = [DsCapabilities.commands]
      ..supportedFrames = ['commands'];
    gw.replies['commands'] = _commandsReply(['compact']);
    gw.replies['command-options'] = _modelOptionsReply();

    await tester.pumpWidget(
      _app(
        Composer(
          colors: const DsColors(false),
          onSend: (_) {},
          onSendWithImages: (_, _) {},
          onCancel: () {},
          onCommand: (_) {},
          sessionId: 's1',
          gateway: gw,
        ),
      ),
    );
    await tester.pump();

    await _type(tester, '/model');

    expect(find.text('模型甲'), findsOneWidget);
    expect(find.text('模型乙'), findsOneWidget);
    final options = gw.requests.where((r) => r.type == 'command-options');
    expect(options, hasLength(1));
    expect(options.single.payload['command'], 'model');
    expect(options.single.payload['sessionId'], 's1');
  });

  testWidgets('一级面板点 /model 行也进二级菜单（不再开旧模型面板）', (tester) async {
    final gw = _FakeGateway()
      ..capabilities = [DsCapabilities.commands]
      ..supportedFrames = ['commands'];
    gw.replies['commands'] = _commandsReply(['compact']);
    gw.replies['command-options'] = _modelOptionsReply();
    final appCommands = <String>[];

    await tester.pumpWidget(
      _app(
        Composer(
          colors: const DsColors(false),
          onSend: (_) {},
          onSendWithImages: (_, _) {},
          onCancel: () {},
          onCommand: (_) {},
          onAppCommand: appCommands.add,
          sessionId: 's1',
          gateway: gw,
        ),
      ),
    );
    await tester.pump();
    await _type(tester, '/');

    final modelRow = find.text('模型  /model', findRichText: true);
    expect(modelRow, findsOneWidget);
    await tester.tap(modelRow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(appCommands, isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '/model ',
    );
    expect(find.text('模型甲'), findsOneWidget);
  });

  testWidgets('选中后发 command-select，optionId 用编码值', (tester) async {
    final gw = _FakeGateway()
      ..capabilities = [DsCapabilities.commands]
      ..supportedFrames = ['commands'];
    gw.replies['commands'] = _commandsReply(['compact']);
    gw.replies['command-options'] = _modelOptionsReply();
    gw.replies['command-select'] = <String, dynamic>{
      'sessionId': 's1',
      'command': 'model',
      'selected': {
        'id': _optionA,
        'label': '模型甲',
        'detail': '分组一',
        'selected': true,
      },
    };

    await tester.pumpWidget(
      _app(
        Composer(
          colors: const DsColors(false),
          onSend: (_) {},
          onSendWithImages: (_, _) {},
          onCancel: () {},
          onCommand: (_) {},
          sessionId: 's1',
          gateway: gw,
        ),
      ),
    );
    await tester.pump();
    await _type(tester, '/model');

    await tester.tap(find.text('模型甲'));
    await _settle(tester);

    final selects = gw.requests.where((r) => r.type == 'command-select');
    expect(selects, hasLength(1));
    expect(selects.single.payload['command'], 'model');
    // 关键：发的是 base64url 编码后的 optionId，不是界面上的 label。
    expect(selects.single.payload['optionId'], _optionA);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('已切到 模型甲'), findsOneWidget);
  });

  testWidgets('继续输入按 query 防抖重查，并在本地过滤', (tester) async {
    final gw = _FakeGateway()
      ..capabilities = [DsCapabilities.commands]
      ..supportedFrames = ['commands'];
    gw.replies['commands'] = _commandsReply(['compact']);
    gw.replies['command-options'] = _modelOptionsReply();

    await tester.pumpWidget(
      _app(
        Composer(
          colors: const DsColors(false),
          onSend: (_) {},
          onSendWithImages: (_, _) {},
          onCancel: () {},
          onCommand: (_) {},
          sessionId: 's1',
          gateway: gw,
        ),
      ),
    );
    await tester.pump();
    await _type(tester, '/model');

    // 150ms 内连打两次：只应多发一次（后一次覆盖前一次）。
    await tester.enterText(find.byType(TextField), '/model 甲');
    await tester.pump(const Duration(milliseconds: 40));
    await tester.enterText(find.byType(TextField), '/model 甲乙');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    var options = gw.requests.where((r) => r.type == 'command-options');
    expect(options, hasLength(2));
    expect(options.last.payload['query'], '甲乙');

    // 换成能匹配到「模型甲」的词：本地过滤立刻只剩一行。
    await _type(tester, '/model 甲');
    options = gw.requests.where((r) => r.type == 'command-options');
    expect(options, hasLength(3));
    expect(options.last.payload['query'], '甲');
    expect(find.text('模型甲'), findsOneWidget);
    expect(find.text('模型乙'), findsNothing);
  });

  testWidgets('/permission 走同一条子菜单链路，optionId 是档位值', (tester) async {
    final gw = _FakeGateway()
      ..capabilities = [DsCapabilities.commands]
      ..supportedFrames = ['commands'];
    gw.replies['commands'] = _commandsReply(['compact']);
    gw.replies['command-options'] = <String, dynamic>{
      'sessionId': 's1',
      'command': 'permission',
      'options': <Map<String, dynamic>>[
        {
          'id': 'read-only',
          'label': '只读',
          'description': '只能看',
          'selected': false,
        },
        {
          'id': 'workspace-write',
          'label': '可写',
          'description': '能改工作区',
          'selected': true,
        },
      ],
    };
    gw.replies['command-select'] = <String, dynamic>{
      'sessionId': 's1',
      'command': 'permission',
      'selected': {'id': 'read-only', 'label': '只读', 'selected': true},
    };

    await tester.pumpWidget(
      _app(
        Composer(
          colors: const DsColors(false),
          onSend: (_) {},
          onSendWithImages: (_, _) {},
          onCancel: () {},
          onCommand: (_) {},
          sessionId: 's1',
          gateway: gw,
        ),
      ),
    );
    await tester.pump();
    await _type(tester, '/permission');

    expect(find.text('只读'), findsOneWidget);
    final options = gw.requests.where((r) => r.type == 'command-options');
    expect(options.single.payload['command'], 'permission');

    await tester.tap(find.text('只读'));
    await _settle(tester);

    final selects = gw.requests.where((r) => r.type == 'command-select');
    expect(selects.single.payload['command'], 'permission');
    // permission 的 optionId 是档位 value，不做 base64。
    expect(selects.single.payload['optionId'], 'read-only');
  });

  testWidgets('/foo 维持整行直发，不触发选项帧', (tester) async {
    final gw = _FakeGateway()
      ..capabilities = [DsCapabilities.commands]
      ..supportedFrames = ['commands'];
    gw.replies['commands'] = _commandsReply(['foo']);
    final lines = <String>[];

    await tester.pumpWidget(
      _app(
        Composer(
          colors: const DsColors(false),
          onSend: (_) {},
          onSendWithImages: (_, _) {},
          onCancel: () {},
          onCommand: lines.add,
          sessionId: 's1',
          gateway: gw,
        ),
      ),
    );
    await tester.pump();
    await _type(tester, '/foo');

    await tester.tap(find.byIcon(Icons.arrow_upward));
    await _settle(tester);

    expect(lines, ['/foo']);
    expect(gw.requests.where((r) => r.type == 'command-options'), isEmpty);
    expect(gw.requests.where((r) => r.type == 'command-select'), isEmpty);
  });

  testWidgets('commands-v1 缺失时不出子菜单、/model 仍走本地动作', (tester) async {
    final gw = _FakeGateway();
    final appCommands = <String>[];

    await tester.pumpWidget(
      _app(
        Composer(
          colors: const DsColors(false),
          onSend: (_) {},
          onSendWithImages: (_, _) {},
          onCancel: () {},
          onCommand: (_) {},
          onAppCommand: appCommands.add,
          sessionId: 's1',
          gateway: gw,
        ),
      ),
    );
    await tester.pump();

    await _type(tester, '/model');

    expect(find.text('模型甲'), findsNothing);
    expect(gw.requests.where((r) => r.type == 'command-options'), isEmpty);

    await tester.tap(find.byIcon(Icons.arrow_upward));
    await _settle(tester);
    expect(appCommands, ['model']);
  });
}
