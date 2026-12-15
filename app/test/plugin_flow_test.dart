/// 插件主链回归：官方可选插件安装入口、更新进度帧（而不是轮询安装状态）。
library;

import 'dart:async';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/plugin_center.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/plugins_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Handler = Future<Map<String, dynamic>> Function(
  String type,
  Map<String, dynamic> payload,
);

class _FakeGateway extends GatewayClient {
  _FakeGateway(this._handler) : super(baseUrl: 'http://127.0.0.1:3090');

  final _Handler _handler;
  final List<String> frames = <String>[];
  final StreamController<Map<String, dynamic>> _raw =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get rawFrames => _raw.stream;

  void pushFrame(Map<String, dynamic> frame) => _raw.add(frame);

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) {
    frames.add(type);
    return _handler(type, payload);
  }
}

Future<void> _pumpPanel(WidgetTester tester, PluginCenter center) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:3090'));
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PluginsPanel(
            state: state,
            colors: const DsColors(false),
            center: center,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Map<String, dynamic> _bundle({
  String name = 'katex',
  bool installed = true,
  bool official = false,
  bool optional = false,
  Map<String, dynamic>? installTarget,
  String? update,
}) {
  final bundle = <String, dynamic>{
    'name': name,
    'title': name,
    'version': '1.0.0',
    'enabled': true,
    'installed': installed,
    'official': official,
    'optional': optional,
    'availability': installed ? 'installation' : 'profile',
    'rows': <Object?>[],
  };
  if (installTarget != null) bundle['installTarget'] = installTarget;
  if (update != null) bundle['update'] = update;
  return bundle;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('官方可选插件显示安装入口，并用 installTarget 预填 spec', (tester) async {
    final gateway = _FakeGateway((type, payload) async {
      if (type == 'plugin-catalog') {
        return <String, dynamic>{
          'ok': true,
          'value': <Object?>[
            _bundle(
              name: 'cot',
              installed: false,
              official: true,
              optional: true,
              installTarget: <String, dynamic>{
                'spec': 'dsh-plugin-cot',
                'version': '1.2.0',
              },
            ),
          ],
        };
      }
      if (type == 'plugin-inspect') {
        expect(payload['spec'], 'dsh-plugin-cot@1.2.0');
        return <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{
            'status': 'accepted',
            'name': 'dsh-plugin-cot',
            'version': '1.2.0',
          },
        };
      }
      return <String, dynamic>{
        'ok': false,
        'error': <String, dynamic>{'code': 'X'},
      };
    });
    gateway.capabilities = const <String>['plugin-management-v1'];

    final center = PluginCenter(gateway);
    await _pumpPanel(tester, center);

    expect(find.text('官方'), findsOneWidget);
    await tester.tap(find.text('安装'));
    await tester.pumpAndSettle();

    // 预检自动跑过：输入框里是带版本的 spec，请求也已发出。
    expect(gateway.frames, contains('plugin-inspect'));
    expect(find.text('dsh-plugin-cot@1.2.0'), findsOneWidget);
  });

  testWidgets('更新按进度帧展示步骤，结束后不再查安装状态', (tester) async {
    final finish = Completer<Map<String, dynamic>>();
    final gateway = _FakeGateway((type, payload) async {
      if (type == 'plugin-catalog') {
        return <String, dynamic>{
          'ok': true,
          'value': <Object?>[_bundle(update: 'registry')],
        };
      }
      if (type == 'plugin-versions') {
        return <String, dynamic>{
          'ok': true,
          'value': <String, dynamic>{
            'status': 'listed',
            'versions': <Object?>[
              <String, dynamic>{'version': '1.0.0'},
              <String, dynamic>{'version': '2.0.0'},
            ],
          },
        };
      }
      if (type == 'plugin-update') {
        return finish.future;
      }
      return <String, dynamic>{
        'ok': false,
        'error': <String, dynamic>{'code': 'X'},
      };
    });
    gateway.capabilities = const <String>[
      'plugin-management-v1',
      'plugin-updates-v1',
    ];

    final center = PluginCenter(gateway);
    await _pumpPanel(tester, center);

    await tester.tap(find.text('katex'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新'));
    await tester.pump();

    // 运行中：进度帧到之前是「正在更新…」，到之后换成步骤名。
    expect(find.text('正在更新…'), findsOneWidget);
    gateway.pushFrame(<String, dynamic>{
      'kind': 'plugin-update-state',
      'data': <String, dynamic>{'requestId': 'r1', 'step': 'installing'},
    });
    await tester.pump();
    expect(find.text('安装新版本'), findsOneWidget);

    finish.complete(<String, dynamic>{
      'ok': true,
      'value': <String, dynamic>{
        'from': '1.0.0',
        'to': '2.0.0',
        'step': 'install',
        'result': <String, dynamic>{'changed': true, 'application': 'applied'},
      },
    });
    await tester.pumpAndSettle();
    expect(find.text('已更新到 2.0.0'), findsOneWidget);

    // 旧实现会每 1.5s 查一次 plugin-install-status（id 对不上，必超时）。
    expect(gateway.frames, isNot(contains('plugin-install-status')));
  });
}
