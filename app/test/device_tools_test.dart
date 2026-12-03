/// 设备工具帧族（`device-tools-v1`）的 JSON 往返、解析容错与重试策略单测。
///
/// 事实来源：bridge `src/host/device-tools.ts` / `device-tool-validation.ts`。
/// 守三条契约：`tools == null` 时 toJson 省略该键（不写 = 旧版工具集）；
/// `DeviceToolOutcome.toJson()` 不含 tool（tool 是本地重试提示，混进帧会判
/// `invalid_result`）；`outcome_unknown` 与写入类工具失败都不得自动重试。
library;

import 'package:dshchat/bridge/device_tools.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一个固定 7 模块登记行，方便拼 Registration / Status 夹具。
const DeviceToolModuleState _calendarState = DeviceToolModuleState(
  id: 'calendar',
  enabled: true,
  available: true,
  tools: <String>['calendar.create', 'calendar.busy'],
);

/// 拼一个指定工具名的调用帧（其余字段取合法默认值）。
DeviceToolInvocation _invocationWithTool(String tool) => DeviceToolInvocation(
  invocationId: 'inv-1',
  connectionLeaseId: 'lease-1',
  sessionId: 's1',
  toolCallId: 'tc-1',
  capabilityRevision: 7,
  tool: tool,
  arguments: const <String, dynamic>{},
  timeoutMs: 120000,
  consentContext: const DeviceToolConsentContext(),
);

void main() {
  group('DeviceToolModule', () {
    test('7 个模块 id 与线值往返', () {
      expect(DeviceToolModule.values, hasLength(7));
      expect(DeviceToolModule.ids, <String>[
        'calendar',
        'reminders',
        'location',
        'photos',
        'music',
        'health',
        'alarms',
      ]);
      for (final module in DeviceToolModule.values) {
        expect(DeviceToolModule.fromWire(module.wire), module);
      }
    });

    test('未知 / 非字符串回 null（宽容解析，不判致命错误）', () {
      expect(DeviceToolModule.fromWire('future-module'), isNull);
      expect(DeviceToolModule.fromWire(null), isNull);
      expect(DeviceToolModule.fromWire(1), isNull);
    });
  });

  group('DeviceToolModuleState', () {
    test('tools 为 null 时 toJson 省略该键（不写 = 用旧版工具集）', () {
      const state = DeviceToolModuleState(
        id: 'calendar',
        enabled: true,
        available: true,
      );
      final json = state.toJson();
      expect(json.containsKey('tools'), isFalse);
      expect(json.keys.toSet(), <String>{'id', 'enabled', 'available'});

      final back = DeviceToolModuleState.fromJson(json);
      expect(back.tools, isNull);
      expect(back.toJson(), equals(json));
    });

    test('tools 有值时保留并往返（含空表：明确声明没有工具）', () {
      final state = _calendarState;
      final json = state.toJson();
      expect(json['tools'], <String>['calendar.create', 'calendar.busy']);
      final back = DeviceToolModuleState.fromJson(json);
      expect(back.tools, state.tools);
      expect(back.toJson(), equals(json));

      const empty = DeviceToolModuleState(
        id: 'music',
        enabled: false,
        available: false,
        tools: <String>[],
      );
      expect(empty.toJson().containsKey('tools'), isTrue);
      expect(empty.toJson()['tools'], isEmpty);
    });

    test('缺字段 / 类型错容错（bool 只认显式 true）', () {
      final state = DeviceToolModuleState.fromJson(<String, dynamic>{
        'id': 42,
        'enabled': 'yes',
        'available': false,
        'tools': 'calendar.create',
      });
      expect(state.id, isEmpty);
      expect(state.enabled, isFalse);
      expect(state.available, isFalse);
      expect(state.tools, isNull);
    });
  });

  group('DeviceToolRegistration', () {
    const registration = DeviceToolRegistration(
      capabilityRevision: 7,
      platform: 'android',
      modules: <DeviceToolModuleState>[_calendarState],
      permissionChanges: <String, bool>{'calendar': true, 'music': false},
    );

    test('构造 → toJson → fromJson 字段相等，version 恒为 1', () {
      final json = registration.toJson();
      expect(json['version'], 1);
      expect(json['capabilityRevision'], 7);
      expect(json['platform'], 'android');

      final back = DeviceToolRegistration.fromJson(json);
      expect(back.capabilityRevision, 7);
      expect(back.platform, 'android');
      expect(back.modules, hasLength(1));
      expect(back.modules.single.id, 'calendar');
      expect(
        back.permissionChanges,
        equals(<String, bool>{'calendar': true, 'music': false}),
      );
      expect(back.toJson(), equals(json));
    });

    test('platform 只认 android / ios，其余当不声明', () {
      expect(
        DeviceToolRegistration.fromJson(<String, dynamic>{'platform': 'ios'})
            .platform,
        'ios',
      );
      expect(
        DeviceToolRegistration.fromJson(<String, dynamic>{
          'platform': 'harmony',
        }).platform,
        isNull,
      );
    });

    test('缺省 capabilityRevision=1；permissionChanges 缺省与空表可区分', () {
      final missing = DeviceToolRegistration.fromJson(<String, dynamic>{});
      expect(missing.capabilityRevision, 1);
      expect(missing.platform, isNull);
      expect(missing.modules, isEmpty);
      expect(missing.permissionChanges, isNull);
      expect(missing.toJson().containsKey('permissionChanges'), isFalse);

      final empty = DeviceToolRegistration.fromJson(<String, dynamic>{
        'permissionChanges': <String, dynamic>{},
      });
      expect(empty.permissionChanges, isEmpty);
      expect(empty.toJson().containsKey('permissionChanges'), isTrue);
    });

    test('permissionChanges 过滤非 bool 值', () {
      final back = DeviceToolRegistration.fromJson(<String, dynamic>{
        'permissionChanges': <String, dynamic>{
          'calendar': true,
          'music': 'yes',
          'photos': false,
        },
      });
      expect(
        back.permissionChanges,
        equals(<String, bool>{'calendar': true, 'photos': false}),
      );
    });
  });

  group('DeviceToolStatus', () {
    const status = DeviceToolStatus(
      status: 'registered',
      connectionLeaseId: 'lease-1',
      capabilityRevision: 7,
      permissions: <String, bool>{'calendar': true},
      modules: <DeviceToolModuleState>[_calendarState],
    );

    test('构造 → toJson → fromJson 字段相等', () {
      final json = status.toJson();
      expect(json['version'], 1);
      expect(json['status'], 'registered');
      expect(json['connectionLeaseId'], 'lease-1');
      expect(json['capabilityRevision'], 7);

      final back = DeviceToolStatus.fromJson(json);
      expect(back.isRegistered, isTrue);
      expect(back.connectionLeaseId, 'lease-1');
      expect(back.capabilityRevision, 7);
      expect(back.permissions, equals(<String, bool>{'calendar': true}));
      expect(back.modules.single.id, 'calendar');
      expect(back.toJson(), equals(json));
    });

    test('宽容解析：未知 status 当未登记，缺 permissions 回空表', () {
      final back = DeviceToolStatus.fromJson(<String, dynamic>{
        'status': 'future-status',
        'modules': 'oops',
      });
      expect(back.status, 'not-registered');
      expect(back.isRegistered, isFalse);
      expect(back.connectionLeaseId, isNull);
      expect(back.capabilityRevision, isNull);
      expect(back.permissions, isEmpty);
      expect(back.modules, isEmpty);
    });
  });

  group('DeviceToolConsentContext', () {
    test('构造 → toJson → fromJson 字段相等', () {
      const context = DeviceToolConsentContext(
        providerId: 'p1',
        modelId: 'm1',
        sessionPersistence: false,
      );
      final back = DeviceToolConsentContext.fromJson(context.toJson());
      expect(back.providerId, 'p1');
      expect(back.modelId, 'm1');
      expect(back.sessionPersistence, isFalse);
      expect(back.toJson(), equals(context.toJson()));
    });

    test('缺省 sessionPersistence=true；非 bool 的 false 才算关闭', () {
      final back = DeviceToolConsentContext.fromJson(<String, dynamic>{
        'providerId': 42,
        'sessionPersistence': 'false',
      });
      expect(back.providerId, isNull);
      expect(back.modelId, isNull);
      expect(back.sessionPersistence, isTrue);
    });
  });

  group('DeviceToolInvocation', () {
    const invocation = DeviceToolInvocation(
      invocationId: 'inv-1',
      connectionLeaseId: 'lease-1',
      sessionId: 's1',
      toolCallId: 'tc-1',
      capabilityRevision: 7,
      tool: 'maps.open',
      arguments: <String, dynamic>{
        'latitude': 31.2,
        'longitude': 121.5,
        'name': '公司',
      },
      timeoutMs: 120000,
      consentContext: DeviceToolConsentContext(providerId: 'p1', modelId: 'm1'),
    );

    test('构造 → toJson → fromJson 字段相等，version=1', () {
      final json = invocation.toJson();
      expect(json['version'], 1);
      expect(json['invocationId'], 'inv-1');
      expect(json['connectionLeaseId'], 'lease-1');
      expect(json['tool'], 'maps.open');

      final back = DeviceToolInvocation.fromJson(json);
      expect(back.invocationId, 'inv-1');
      expect(back.connectionLeaseId, 'lease-1');
      expect(back.sessionId, 's1');
      expect(back.toolCallId, 'tc-1');
      expect(back.capabilityRevision, 7);
      expect(back.tool, 'maps.open');
      expect(back.timeoutMs, 120000);
      expect(back.arguments, equals(invocation.arguments));
      expect(back.consentContext.providerId, 'p1');
      expect(back.toJson(), equals(json));
    });

    test('工具名 → 模块：maps.* 归 location，其余取点号前缀', () {
      expect(invocation.module, 'location');
      expect(_invocationWithTool('maps.markers.create').module, 'location');
      expect(_invocationWithTool('calendar.create').module, 'calendar');
      expect(_invocationWithTool('alarms.open-create').module, 'alarms');
      expect(_invocationWithTool('ping').module, 'ping');
      expect(_invocationWithTool('').module, isEmpty);
    });

    test('缺字段 / 类型错容错', () {
      final back = DeviceToolInvocation.fromJson(<String, dynamic>{
        'capabilityRevision': '7',
        'arguments': 'oops',
        'timeoutMs': 1.9,
      });
      expect(back.invocationId, isEmpty);
      expect(back.connectionLeaseId, isEmpty);
      expect(back.capabilityRevision, 7); // 数字字符串也认
      expect(back.arguments, isEmpty);
      expect(back.timeoutMs, 1);
      expect(back.tool, isEmpty);
      expect(back.consentContext.sessionPersistence, isTrue);
    });
  });

  group('DeviceToolCancel', () {
    test('构造 → toJson → fromJson 字段相等，version=1', () {
      const cancel = DeviceToolCancel(
        invocationId: 'inv-1',
        connectionLeaseId: 'lease-1',
      );
      final json = cancel.toJson();
      expect(json['version'], 1);
      final back = DeviceToolCancel.fromJson(json);
      expect(back.invocationId, 'inv-1');
      expect(back.connectionLeaseId, 'lease-1');
      expect(back.toJson(), equals(json));
    });

    test('缺字段回空串（不抛）', () {
      final back = DeviceToolCancel.fromJson(<String, dynamic>{});
      expect(back.invocationId, isEmpty);
      expect(back.connectionLeaseId, isEmpty);
    });
  });

  group('DeviceToolError / DeviceToolOutcome', () {
    test('错误对象往返；缺 code 回 device_error', () {
      const error = DeviceToolError(
        code: 'permission_denied',
        message: '没有日历权限',
      );
      final back = DeviceToolError.fromJson(error.toJson());
      expect(back.code, error.code);
      expect(back.message, error.message);
      expect(back.toJson(), equals(error.toJson()));

      final fallback = DeviceToolError.fromJson(<String, dynamic>{});
      expect(fallback.code, 'device_error');
      expect(fallback.message, isEmpty);
    });

    test('成功结果往返，且 toJson 不含 tool', () {
      const outcome = DeviceToolOutcome.success(<String, dynamic>{
        'opened': true,
      }, tool: 'maps.open');
      final json = outcome.toJson();
      expect(json.containsKey('tool'), isFalse);
      expect(
        json,
        equals(<String, dynamic>{
          'status': 'success',
          'result': <String, dynamic>{'opened': true},
        }),
      );

      final back = DeviceToolOutcome.fromJson(json);
      expect(back.isSuccess, isTrue);
      expect(back.result, equals(<String, dynamic>{'opened': true}));
      // fromJson 不复原本地提示字段：tool 是协议外信息。
      expect(back.tool, isNull);
      expect(back.error, isNull);
      expect(back.toJson(), equals(json));
    });

    test('失败结果往返，且 toJson 不含 tool', () {
      const outcome = DeviceToolOutcome.failure(
        DeviceToolError(code: 'permission_denied', message: '没授权'),
        tool: 'calendar.create',
      );
      final json = outcome.toJson();
      expect(json.containsKey('tool'), isFalse);
      expect(
        json,
        equals(<String, dynamic>{
          'status': 'error',
          'error': <String, dynamic>{
            'code': 'permission_denied',
            'message': '没授权',
          },
        }),
      );

      final back = DeviceToolOutcome.fromJson(json);
      expect(back.isSuccess, isFalse);
      expect(back.errorCode, 'permission_denied');
      expect(back.result, isNull);
      expect(back.toJson(), equals(json));
    });

    test('缺 status 当失败；success 缺 result 回空表', () {
      final missing = DeviceToolOutcome.fromJson(<String, dynamic>{});
      expect(missing.isSuccess, isFalse);
      expect(missing.errorCode, 'device_error');

      final noResult = DeviceToolOutcome.fromJson(<String, dynamic>{
        'status': 'success',
      });
      expect(noResult.isSuccess, isTrue);
      expect(noResult.result, isEmpty);
    });

    test('outcome_unknown 判定只认 error.code', () {
      const unknown = DeviceToolOutcome.failure(
        DeviceToolError(code: 'outcome_unknown', message: '确认不了'),
      );
      expect(unknown.isOutcomeUnknown, isTrue);
      expect(unknown.errorCode, 'outcome_unknown');

      const other = DeviceToolOutcome.failure(
        DeviceToolError(code: 'device_error', message: 'x'),
      );
      expect(other.isOutcomeUnknown, isFalse);
    });
  });

  group('kDeviceToolWriteTools / DeviceToolOutcomePolicy', () {
    test('写入类工具共 13 项，与桥 WRITES 表逐项一致', () {
      const expected = <String>{
        'alarms.open-create',
        'alarms.create',
        'alarms.cancel',
        'calendar.create',
        'reminders.create',
        'music.play',
        'music.pause',
        'music.seek',
        'music.play-library',
        'maps.open',
        'maps.markers.create',
        'maps.markers.update',
        'maps.markers.delete',
      };
      expect(kDeviceToolWriteTools, hasLength(13));
      expect(kDeviceToolWriteTools, equals(expected));
      for (final tool in expected) {
        expect(DeviceToolOutcomePolicy.isWriteTool(tool), isTrue, reason: tool);
      }
      expect(DeviceToolOutcomePolicy.isWriteTool('calendar.busy'), isFalse);
      expect(DeviceToolOutcomePolicy.isWriteTool('maps.search'), isFalse);
    });

    test('outcome_unknown 不重试（即使工具是只读的）', () {
      final withReadTool = DeviceToolOutcome.failure(
        const DeviceToolError(code: 'outcome_unknown', message: ''),
        tool: 'calendar.busy',
      );
      expect(withReadTool.isOutcomeUnknown, isTrue);
      expect(DeviceToolOutcomePolicy.shouldAutoRetry(withReadTool), isFalse);

      // 连工具名都不知道时也走 outcome_unknown 分支，结论一样。
      final withoutTool = DeviceToolOutcome.fromJson(<String, dynamic>{
        'status': 'error',
        'error': <String, dynamic>{'code': 'outcome_unknown'},
      });
      expect(DeviceToolOutcomePolicy.shouldAutoRetry(withoutTool), isFalse);
    });

    test('写入类工具的任何失败都不重试', () {
      for (final tool in kDeviceToolWriteTools) {
        final outcome = DeviceToolOutcome.failure(
          const DeviceToolError(code: 'permission_denied', message: ''),
          tool: tool,
        );
        final retry = DeviceToolOutcomePolicy.shouldAutoRetry(outcome);
        expect(retry, isFalse, reason: tool);
      }
    });

    test('只读工具失败可以重试', () {
      const readTools = <String>[
        'calendar.busy',
        'calendar.list',
        'health.daily-summary',
        'maps.search',
        'music.state',
      ];
      for (final tool in readTools) {
        final outcome = DeviceToolOutcome.failure(
          const DeviceToolError(code: 'device_error', message: ''),
          tool: tool,
        );
        final retry = DeviceToolOutcomePolicy.shouldAutoRetry(outcome);
        expect(retry, isTrue, reason: tool);
      }
    });

    test('成功不重试（哪怕工具是只读的）', () {
      const outcome = DeviceToolOutcome.success(<String, dynamic>{
        'ok': true,
      }, tool: 'calendar.busy');
      expect(outcome.isSuccess, isTrue);
      expect(DeviceToolOutcomePolicy.shouldAutoRetry(outcome), isFalse);
    });

    test('tool 缺失时保守不重试', () {
      final outcome = DeviceToolOutcome.failure(
        const DeviceToolError(code: 'device_error', message: ''),
      );
      expect(outcome.tool, isNull);
      expect(DeviceToolOutcomePolicy.shouldAutoRetry(outcome), isFalse);
    });
  });

  test('登记应答不带 status 字段（桥实际形状）也判已登记', () {
    // dsh-remote-bridge 的 device-tools-registered 只回 connectionLeaseId /
    // permissionSync / permissions / statusQuery / modules，没有 status。
    final st = DeviceToolStatus.fromJson(<String, dynamic>{
      'version': 1,
      'connectionLeaseId': 'lease-1',
      'capabilityRevision': 3,
      'permissionSync': true,
      'permissions': {'location': true},
      'statusQuery': true,
      'modules': [
        {'id': 'location', 'enabled': true, 'available': true},
      ],
    });
    expect(st.isRegistered, isTrue);
    expect(st.connectionLeaseId, 'lease-1');
  });

  test('没有租约也没有 status → 未登记', () {
    final st = DeviceToolStatus.fromJson(<String, dynamic>{'version': 1});
    expect(st.isRegistered, isFalse);
  });
}
