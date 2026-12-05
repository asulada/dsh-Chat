/// device-tools 编排层测试：网关与原生通道都用假实现，不碰真机/网络。
///
/// 覆盖：
/// 1. 连接建立后 describe + 恰好一次 register；
/// 2. invoke 帧 → 原生 invoke → 回 device-tool-result 的完整链路；
/// 3. 写入类工具失败不重试；只读工具失败只重试一次；
/// 4. 断线不注销本地状态，重连后再次 register；
/// 5. 没有原生通道时不崩、不登记。
library;

import 'dart:async';

import 'package:dshchat/bridge/device_tools.dart';
import 'package:dshchat/bridge/device_tools_binder.dart';
import 'package:dshchat/bridge/device_tools_controller.dart';
import 'package:dshchat/bridge/device_tools_native.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('连接建立后 describe 并只登记一次', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);

    await harness.binder.start();
    harness.gateway.emitState(GatewayState.ready);
    await _flush();

    final registers = harness.gateway.registers;
    expect(registers, hasLength(1));
    expect(harness.native.describeCount, greaterThanOrEqualTo(1));

    final payload = registers.single.payload;
    final revision = payload['capabilityRevision'];
    expect(revision, isA<int>());
    expect(revision as int, greaterThanOrEqualTo(1));
    expect(payload['platform'], 'android');

    final modules = payload['modules'] as List<dynamic>;
    expect(modules, hasLength(DeviceToolModule.values.length));
    for (final row in modules) {
      final map = row as Map<String, dynamic>;
      expect(map['id'], isA<String>());
      expect(map['enabled'], isA<bool>());
      expect(map['available'], isA<bool>());
    }
    expect(harness.controller.isRegistered, isTrue);
    expect(harness.controller.connectionLeaseId, 'lease-1');
    expect(harness.binder.hasNativeChannel, isTrue);
  });

  test('invoke 帧 → 原生 invoke → 回 device-tool-result', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);

    await harness.binder.start();
    harness.gateway.emitState(GatewayState.ready);
    await _flush();

    harness.gateway.emitFrame('device-tool-invoke', <String, dynamic>{
      'version': 1,
      'invocationId': 'inv-1',
      'connectionLeaseId': 'lease-1',
      'sessionId': 'sess-1',
      'toolCallId': 'call-1',
      'capabilityRevision': 1,
      'tool': 'calendar.list',
      'arguments': <String, dynamic>{'days': 1},
      'timeoutMs': 5000,
    });
    await _flush();

    expect(harness.native.calls, hasLength(1));
    final call = harness.native.calls.single;
    expect(call.invocationId, 'inv-1');
    expect(call.tool, 'calendar.list');
    expect(call.arguments, <String, dynamic>{'days': 1});

    final results = harness.gateway.results;
    expect(results, hasLength(1));
    final result = results.single;
    expect(result['invocationId'], 'inv-1');
    expect(result['connectionLeaseId'], 'lease-1');
    expect(result['status'], 'success');
    expect(result['result'], <String, dynamic>{'echo': 'calendar.list'});
  });

  test('写入类工具失败不重试，只回一次失败结果', () async {
    final harness = _Harness(
      onInvoke: (attempt, call) => DeviceNativeResultEvent(
        invocationId: call.invocationId,
        success: false,
        errorCode: 'device_error',
        message: 'boom',
      ),
    );
    addTearDown(harness.dispose);

    await harness.binder.start();
    harness.gateway.emitState(GatewayState.ready);
    await _flush();

    harness.gateway.emitFrame(
      'device-tool-invoke',
      _invokeData(id: 'inv-write', tool: 'calendar.create'),
    );
    await _flush();

    expect(harness.native.calls, hasLength(1));
    final results = harness.gateway.results;
    expect(results, hasLength(1));
    expect(results.single['status'], 'error');
    final error = results.single['error'] as Map<String, dynamic>;
    expect(error['code'], 'device_error');
  });

  test('只读工具失败只重试一次，最终成功只回一条结果', () async {
    final harness = _Harness(
      onInvoke: (attempt, call) => DeviceNativeResultEvent(
        invocationId: call.invocationId,
        success: attempt >= 2,
        result: <String, dynamic>{'attempt': attempt},
        errorCode: attempt >= 2 ? null : 'device_error',
        message: attempt >= 2 ? '' : 'transient',
      ),
    );
    addTearDown(harness.dispose);

    await harness.binder.start();
    harness.gateway.emitState(GatewayState.ready);
    await _flush();

    harness.gateway.emitFrame(
      'device-tool-invoke',
      _invokeData(id: 'inv-read', tool: 'calendar.list'),
    );
    await _flush();

    expect(harness.native.calls, hasLength(2), reason: '只读失败应重试一次');
    final results = harness.gateway.results;
    expect(results, hasLength(1));
    expect(results.single['status'], 'success');
    expect(results.single['result'], <String, dynamic>{'attempt': 2});
  });

  test('断线不注销本地状态，重连后再次登记且 revision 递增', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);

    await harness.binder.start();
    harness.gateway.emitState(GatewayState.ready);
    await _flush();
    expect(harness.controller.isRegistered, isTrue);
    final first = harness.gateway.registers.single.payload;
    final firstRevision = first['capabilityRevision'] as int;

    harness.gateway.emitState(GatewayState.closed);
    await _flush();
    // 断线不清本地租约/模块状态（重连后由新登记覆盖）。
    expect(harness.controller.connectionLeaseId, 'lease-1');

    harness.gateway.emitState(GatewayState.ready);
    await _flush();

    final registers = harness.gateway.registers;
    expect(registers, hasLength(2));
    final secondRevision = registers.last.payload['capabilityRevision'] as int;
    expect(secondRevision, greaterThan(firstRevision));
    expect(harness.controller.connectionLeaseId, 'lease-2');
  });

  test('原生 describe 抛 MissingPluginException 时不崩、不登记', () async {
    final harness = _Harness(supported: false, throwsMissingPlugin: true);
    addTearDown(harness.dispose);

    await harness.binder.start();
    harness.gateway.emitState(GatewayState.ready);
    await _flush();

    expect(harness.binder.hasNativeChannel, isFalse);
    expect(harness.gateway.registers, isEmpty);
  });

  test('真实 DeviceToolsNative 在没有通道时降级为无能力', () async {
    final native = DeviceToolsNative();
    final desc = await native.describe();
    expect(desc.supported, isFalse);
    expect(await native.cancel('inv-x'), isFalse);
    expect(await native.requestPermission('calendar'), isFalse);
  });

  test('没有原生通道时不崩、不登记', () async {
    final harness = _Harness(supported: false);
    addTearDown(harness.dispose);

    await harness.binder.start();
    harness.gateway.emitState(GatewayState.ready);
    await _flush();

    expect(harness.binder.hasNativeChannel, isFalse);
    expect(harness.gateway.registers, isEmpty);
    expect(harness.gateway.results, isEmpty);

    // 即使桥误推 invoke，也只尝试一次、不回结果、不抛异常。
    harness.gateway.emitFrame(
      'device-tool-invoke',
      _invokeData(id: 'inv-none', tool: 'calendar.list'),
    );
    await _flush();
    expect(harness.native.calls, isEmpty);
    expect(harness.gateway.results, isEmpty);
  });
}

/// 让所有流事件、微任务与异步登记链跑完。
Future<void> _flush() => pumpEventQueue(times: 40);

Map<String, dynamic> _invokeData({required String id, required String tool}) =>
    <String, dynamic>{
      'version': 1,
      'invocationId': id,
      'connectionLeaseId': 'lease-1',
      'sessionId': 'sess-1',
      'toolCallId': 'call-$id',
      'capabilityRevision': 1,
      'tool': tool,
      'arguments': <String, dynamic>{},
      'timeoutMs': 5000,
    };

/// 一条 register 请求的留档（payload 是控制器组好的平铺帧体）。
class _RegisterCall {
  const _RegisterCall(this.type, this.payload);

  final String type;
  final Map<String, dynamic> payload;
}

/// 一次原生 invoke 的留档。
class _NativeCall {
  const _NativeCall({
    required this.invocationId,
    required this.tool,
    required this.arguments,
    required this.timeoutMs,
  });

  final String invocationId;
  final String tool;
  final Map<String, dynamic> arguments;
  final int timeoutMs;
}

typedef _InvokeHandler = DeviceNativeEvent Function(
  int attempt,
  _NativeCall call,
);

/// 假原生通道：默认立刻回成功结果，可注入失败/重试行为。
class _FakeNative implements DeviceToolsNativeChannel {
  _FakeNative({
    this.supported = true,
    this.throwsMissingPlugin = false,
    _InvokeHandler? onInvoke,
  }) : onInvoke =
           onInvoke ??
           ((attempt, call) => DeviceNativeResultEvent(
             invocationId: call.invocationId,
             success: true,
             result: <String, dynamic>{'echo': call.tool},
           ));

  bool supported;
  bool throwsMissingPlugin;
  _InvokeHandler onInvoke;

  final StreamController<DeviceNativeEvent> _events =
      StreamController<DeviceNativeEvent>.broadcast();

  final List<_NativeCall> calls = <_NativeCall>[];
  final List<String> cancelled = <String>[];
  final List<String> permissionRequests = <String>[];
  final Map<String, bool> permissionResults = <String, bool>{};
  int describeCount = 0;
  int _attempt = 0;

  @override
  Future<DeviceNativeDescription> describe() async {
    describeCount++;
    if (throwsMissingPlugin) throw MissingPluginException('no native');
    if (!supported) return const DeviceNativeDescription.unsupported();
    return DeviceNativeDescription(
      supported: true,
      platform: 'android',
      modules: <String, DeviceNativeModule>{
        for (final module in DeviceToolModule.values)
          module.wire: DeviceNativeModule(
            name: module.wire,
            available: true,
            tools: const <String>[],
            permission: 'granted',
          ),
      },
    );
  }

  @override
  Future<void> invoke({
    required String invocationId,
    required String tool,
    required Map<String, dynamic> arguments,
    required int timeoutMs,
  }) async {
    final call = _NativeCall(
      invocationId: invocationId,
      tool: tool,
      arguments: arguments,
      timeoutMs: timeoutMs,
    );
    calls.add(call);
    _attempt++;
    final event = onInvoke(_attempt, call);
    scheduleMicrotask(() => _events.add(event));
  }

  @override
  Future<bool> cancel(String invocationId) async {
    cancelled.add(invocationId);
    return true;
  }

  @override
  Future<bool> requestPermission(String module) async {
    permissionRequests.add(module);
    return permissionResults[module] ?? true;
  }

  @override
  Stream<DeviceNativeEvent> get events => _events.stream;

  Future<void> dispose() => _events.close();
}

/// 假网关：state/rawFrames 可控，request 直接回登记成功，sendRawFrame 留档。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1') {
    capabilities = <String>['device-tools-v1'];
  }

  final StreamController<GatewayState> _stateCtrl =
      StreamController<GatewayState>.broadcast();
  final StreamController<Map<String, dynamic>> _frameCtrl =
      StreamController<Map<String, dynamic>>.broadcast();

  final List<_RegisterCall> requests = <_RegisterCall>[];
  final List<Map<String, dynamic>> sentFrames = <Map<String, dynamic>>[];

  GatewayState _current = GatewayState.idle;
  int _leaseSeq = 0;

  @override
  Stream<GatewayState> get state => _stateCtrl.stream;

  @override
  GatewayState get currentState => _current;

  @override
  Stream<Map<String, dynamic>> get rawFrames => _frameCtrl.stream;

  @override
  bool hasCapability(String name) => name == 'device-tools-v1';

  void emitState(GatewayState state) {
    _current = state;
    _stateCtrl.add(state);
  }

  void emitFrame(String kind, Map<String, dynamic> data) {
    _frameCtrl.add(<String, dynamic>{'kind': kind, 'data': data});
  }

  List<_RegisterCall> get registers =>
      requests.where((r) => r.type == 'device-tools-register').toList();

  List<Map<String, dynamic>> get results => sentFrames
      .where((frame) => frame['type'] == 'device-tool-result')
      .toList();

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add(_RegisterCall(type, Map<String, dynamic>.from(payload)));
    final revision = payload['capabilityRevision'] is int
        ? payload['capabilityRevision'] as int
        : 1;
    final modules = payload['modules'] is List
        ? payload['modules'] as List<dynamic>
        : const <dynamic>[];
    return <String, dynamic>{
      'version': 1,
      'requestId': 'req-${requests.length}',
      'status': 'registered',
      'connectionLeaseId': 'lease-${++_leaseSeq}',
      'capabilityRevision': revision,
      'permissions': <String, bool>{
        for (final row in modules)
          if (row is Map && row['id'] is String)
            row['id'] as String: row['enabled'] == true,
      },
      'modules': modules,
    };
  }

  @override
  bool sendRawFrame(Map<String, dynamic> frame) {
    sentFrames.add(Map<String, dynamic>.from(frame));
    return true;
  }

  @override
  void dispose() {
    _stateCtrl.close();
    _frameCtrl.close();
    super.dispose();
  }
}

/// 一组假网关 + 假原生 + 真控制器/编排器。
class _Harness {
  _Harness({
    bool supported = true,
    bool throwsMissingPlugin = false,
    _InvokeHandler? onInvoke,
  }) : gateway = _FakeGateway(),
       native = _FakeNative(
         supported: supported,
         throwsMissingPlugin: throwsMissingPlugin,
         onInvoke: onInvoke,
       ) {
    controller = DeviceToolsController(gateway: gateway);
    binder = DeviceToolsBinder(
      gateway: gateway,
      controller: controller,
      native: native,
    );
  }

  final _FakeGateway gateway;
  final _FakeNative native;
  late final DeviceToolsController controller;
  late final DeviceToolsBinder binder;

  void dispose() {
    binder.dispose();
    controller.dispose();
    gateway.dispose();
    unawaited(native.dispose());
  }
}
