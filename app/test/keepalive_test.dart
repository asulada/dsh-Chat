/// 生成期间的临时保活（2026-12-12 用户要求：「Android/鸿蒙临时前台服务，
/// iOS 先说明做不到」）。
///
/// 口径：只在 `ChatState.streaming` 为真时挂前台服务/长时任务，收尾立刻撤。
/// 本用例守住三件事：
/// 1. 进流式挂上、出流式撤掉（且幂等，不重复打通道）；
/// 2. 会话页销毁时不会把服务留给下一个页面；
/// 3. iOS 等无原生实现的平台压根不打通道（`MissingPluginException` 也不能冒出来）。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/keepalive.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _channel = MethodChannel('dsh/keepalive');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<bool> calls;

  void mockChannel() {
    calls = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          if (call.method != 'setActive') return null;
          final args = call.arguments as Map<Object?, Object?>;
          final active = args['active'] == true;
          calls.add(active);
          return active;
        });
  }

  setUp(() {
    mockChannel();
    DshKeepAlive.resetForTest();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    DshKeepAlive.resetForTest();
    debugDefaultTargetPlatformOverride = null;
  });

  test('进流式挂保活、收尾撤掉，重复通知不重复打通道', () async {
    final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
    addTearDown(state.dispose);

    state.streaming = true;
    state.notifyUi();
    await pumpEventQueue();
    expect(calls, <bool>[true], reason: '进流式应挂上前台服务');
    expect(DshKeepAlive.active, isTrue);

    // 流式期间每次 delta 都会 notifyUi：不许每次再打一遍通道。
    state.notifyUi();
    state.notifyUi();
    await pumpEventQueue();
    expect(calls, <bool>[true], reason: '同一目标状态要幂等');

    state.streaming = false;
    state.notifyUi();
    await pumpEventQueue();
    expect(calls, <bool>[true, false], reason: '收尾应撤掉前台服务');
    expect(DshKeepAlive.active, isFalse);
  });

  test('会话页销毁时撤掉仍挂着的保活', () async {
    final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
    state.streaming = true;
    state.notifyUi();
    await pumpEventQueue();
    expect(DshKeepAlive.active, isTrue);

    state.dispose();
    await pumpEventQueue();
    expect(calls.last, isFalse, reason: '别把前台服务留给下一个页面');
    expect(DshKeepAlive.active, isFalse);
  });

  test('iOS 等无实现平台不打通道', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(DshKeepAlive.supported, isFalse);

    final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
    addTearDown(state.dispose);
    state.streaming = true;
    state.notifyUi();
    await pumpEventQueue();
    expect(calls, isEmpty, reason: 'iOS 没有前台服务实现，不能打通道');
  });
}
