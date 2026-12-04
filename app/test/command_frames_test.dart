/// 命令 / 主机 / 模型设置帧（`command_frames.dart`）的 JSON 往返与解析容错单测。
///
/// 守两类事实：
/// 1. 宪法 §7 的 round-trip：构造 → toJson → fromJson → 字段相等；
/// 2. 与桥同口径：model optionId 的 base64url 编码逐字节对齐 Node，
///    provider 未知字段留在 raw 里再原样输出。
///
/// 已知缺陷（本轮不改 lib/，留给 lead 修）：
/// - `models_view.dart:87-89` 等处用裸 `as List?` / `as Map` 强转，
///   组内 `models` 一旦不是数组会整帧抛 TypeError（本文件末尾用例把它钉住）。
library;

import 'dart:convert';

import 'package:dshchat/bridge/command_frames.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假网关：只记录请求帧、按预设回放应答，不建连。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<({String type, Map<String, dynamic> payload})> requests = [];
  Map<String, dynamic> reply = const <String, dynamic>{};
  Duration? lastTimeout;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type: type, payload: Map<String, dynamic>.from(payload)));
    return reply;
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) {
    lastTimeout = timeout;
    return request(type, payload);
  }
}

/// 与 `encodeModelOptionId` 独立实现的「同一算法」：方便造非法样本。
String _b64(Object? value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

/// 桥 `command-options` 里 model 二级菜单的一项。
Map<String, dynamic> _option(
  String id,
  String label, {
  String? detail,
  bool selected = false,
}) => <String, dynamic>{
  'id': id,
  'label': label,
  'detail': ?detail,
  'selected': selected,
};

Map<String, dynamic> _modelGroups() => <String, dynamic>{
  'groups': <dynamic>[
    <String, dynamic>{
      'id': 'deepseek',
      'name': 'DeepSeek',
      'models': <dynamic>[
        <String, dynamic>{
          'id': 'deepseek-chat',
          'name': 'DeepSeek Chat',
          'description': '通用对话',
          'reasoning': <String, dynamic>{
            'efforts': <dynamic>[
              <String, dynamic>{'id': 'low', 'name': '低'},
              <String, dynamic>{'id': 'high', 'name': '高'},
            ],
            'defaultEffort': 'low',
          },
        },
      ],
    },
  ],
  'failures': <dynamic>[
    <String, dynamic>{'provider': 'broken', 'message': '连不上'},
  ],
};

void main() {
  group('model optionId 编解码', () {
    test('金标准：["p","m"] 与 Node base64url 逐字节一致且无填充', () {
      // 计算命令（2026-12-03 本机实测）：
      //   printf '%s' '["p","m"]' | base64 | tr '+/' '-_' | tr -d '='
      // 输出:
      //   WyJwIiwibSJd
      // Node 对照:
      //   node -e 'console.log(Buffer.from(JSON.stringify(["p","m"]),
      //     "utf8").toString("base64url"))'
      // 输出:
      //   WyJwIiwibSJd
      expect(encodeModelOptionId('p', 'm'), 'WyJwIiwibSJd');
      expect(encodeModelOptionId('p', 'm'), isNot(contains('=')));
      expect(
        decodeModelOptionId('WyJwIiwibSJd'),
        const ModelOptionRef('p', 'm'),
      );
    });

    test('URL-safe 字母表：标准 base64 的 + 必须变成 -', () {
      // printf '%s' '[">","0"]' | base64 -> WyI+IiwiMCJd（含 +）
      // 去掉 '+/'→'-_' 后：WyI-IiwiMCJd
      expect(encodeModelOptionId('>', '0'), 'WyI-IiwiMCJd');
      expect(
        decodeModelOptionId('WyI-IiwiMCJd'),
        const ModelOptionRef('>', '0'),
      );
    });

    test('无填充：原始 base64 带 == 的样本编码后不带 =', () {
      // printf '%s' '["p","mm"]' | base64 -> WyJwIiwibW0iXQ==
      expect(encodeModelOptionId('p', 'mm'), 'WyJwIiwibW0iXQ');
      expect(
        decodeModelOptionId('WyJwIiwibW0iXQ'),
        const ModelOptionRef('p', 'mm'),
      );
    });

    test('非法 optionId 一律回 null，不抛异常', () {
      final samples = <String>[
        '',
        '!!!',
        'WyJwIiwibSJd=', // 多余 padding，补齐后长度非法
        'not-base64',
        _b64('just-a-string'), // 合法 base64，但不是 JSON 数组
        _b64(<dynamic>['p']), // 数组长度 1
        _b64(<dynamic>['p', 'm', 'x']), // 数组长度 3
        _b64(<dynamic>[1, 'm']), // 元素非字符串
        _b64(<dynamic>['p', true]), // 元素非字符串
        _b64(<dynamic>['', 'm']), // provider 空串
        _b64(<dynamic>['p', '']), // model 空串
        base64Url.encode(const <int>[0xff, 0xfe]), // 解出来不是 UTF-8
      ];
      for (final sample in samples) {
        expect(decodeModelOptionId(sample), isNull, reason: 'sample=$sample');
      }
    });

    test('ModelOptionRef 值语义与 toJson 形状', () {
      const ref = ModelOptionRef('p', 'm');
      expect(ref.toJson(), <String, dynamic>{'provider': 'p', 'model': 'm'});
      expect(ref, const ModelOptionRef('p', 'm'));
      expect(ref.hashCode, const ModelOptionRef('p', 'm').hashCode);
      expect(ref, isNot(const ModelOptionRef('p', 'other')));
    });

    test('CommandSubmenu.fromWire 只认 model / permission', () {
      expect(CommandSubmenu.fromWire('model'), CommandSubmenu.model);
      expect(CommandSubmenu.fromWire('permission'), CommandSubmenu.permission);
      expect(CommandSubmenu.fromWire('other'), isNull);
      expect(CommandSubmenu.fromWire(null), isNull);
    });
  });

  group('命令族解析', () {
    test('CommandOptionsReply：畸形成员跳过，不是整帧失败', () {
      final reply = CommandOptionsReply.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'command': 'model',
        'options': <dynamic>[
          _option('p:m', 'P / M', detail: 'P', selected: true),
          'garbage',
          null,
          <String, dynamic>{'id': 42, 'label': 7}, // map 但字段类型错
        ],
      });
      expect(reply.sessionId, 's1');
      expect(reply.command, 'model');
      // 非 map 成员（'garbage'、null）被跳过；是 map 但字段类型错的成员保留，
      // 非字符串字段按空串/默认值容错。
      expect(reply.options, hasLength(2));
      expect(reply.options.first.id, 'p:m');
      expect(reply.options.first.detail, 'P');
      expect(reply.options.first.selected, isTrue);
      expect(reply.options[1].id, '');
      expect(reply.options[1].label, '');
      expect(reply.options[1].selected, isFalse);
      expect(reply.options[1].detail, isNull);
      // 缺 options 时回空表而不是抛。
      expect(
        CommandOptionsReply.fromJson(<String, dynamic>{
          'sessionId': 's1',
          'command': 'model',
        }).options,
        isEmpty,
      );
    });

    test('CommandOption / CommandOptionsReply 往返', () {
      const option = CommandOption(
        id: 'p:m',
        label: 'P / M',
        detail: 'P',
        description: '模型',
        selected: true,
      );
      const reply = CommandOptionsReply(
        sessionId: 's1',
        command: 'model',
        options: <CommandOption>[option],
      );
      final back = CommandOptionsReply.fromJson(reply.toJson());
      expect(back.sessionId, reply.sessionId);
      expect(back.command, reply.command);
      expect(back.options.single.id, option.id);
      expect(back.options.single.label, option.label);
      expect(back.options.single.detail, option.detail);
      expect(back.options.single.description, option.description);
      expect(back.options.single.selected, isTrue);
      // 可空字段缺席时不写进 JSON。
      expect(
        const CommandOption(id: 'a', label: 'b').toJson(),
        <String, dynamic>{'id': 'a', 'label': 'b', 'selected': false},
      );
    });

    test('CommandSelection 往返；缺 selected 容错成空选项', () {
      const selection = CommandSelection(
        sessionId: 's1',
        command: 'permission',
        selected: CommandOption(id: 'ask', label: '询问', selected: true),
      );
      final back = CommandSelection.fromJson(selection.toJson());
      expect(back.sessionId, 's1');
      expect(back.command, 'permission');
      expect(back.selected.id, 'ask');
      expect(back.selected.label, '询问');
      expect(back.selected.selected, isTrue);

      final empty = CommandSelection.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'command': 'permission',
      });
      expect(empty.selected.id, '');
      expect(empty.selected.selected, isFalse);
    });

    test('CommandDescriptor 往返；可空字段缺席不写回', () {
      const descriptor = CommandDescriptor(
        name: '/model',
        description: '切换模型',
        input: 'text',
        definitionId: 'd1',
        builtin: true,
      );
      final back = CommandDescriptor.fromJson(descriptor.toJson());
      expect(back.name, '/model');
      expect(back.description, '切换模型');
      expect(back.input, 'text');
      expect(back.definitionId, 'd1');
      expect(back.builtin, isTrue);
      expect(
        const CommandDescriptor(name: '/help', description: '帮助').toJson(),
        <String, dynamic>{'name': '/help', 'description': '帮助'},
      );
    });

    test('CommandsCatalog：builtinTokens 是 {en,zh}，畸形成员跳过', () {
      final catalog = CommandsCatalog.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'commands': <dynamic>[
          <String, dynamic>{
            'name': '/model',
            'description': '切换模型',
            'definitionId': 'd1',
            'builtin': true,
          },
          <String, dynamic>{'name': '/help', 'description': '帮助'},
          'garbage',
        ],
        'builtinTokens': <String, dynamic>{
          'model': <String, dynamic>{'en': '/model', 'zh': '/模型'},
          'help': <String, dynamic>{'en': '/help', 'zh': '/帮助'},
          'broken': 'not-a-map',
          'empty': <String, dynamic>{'en': 1},
        },
      });
      expect(catalog.sessionId, 's1');
      expect(catalog.commands, hasLength(2));
      expect(catalog.commands.first.builtin, isTrue);
      expect(catalog.commands.last.definitionId, isNull);
      expect(catalog.builtinTokens, hasLength(3));
      expect(catalog.builtinTokens['model']!.en, '/model');
      expect(catalog.builtinTokens['model']!.zh, '/模型');
      expect(catalog.builtinTokens['empty']!.en, '');

      // 往返：命令与 builtinTokens 一起回来。
      final back = CommandsCatalog.fromJson(catalog.toJson());
      expect(back.toJson(), catalog.toJson());
      expect(back.builtinTokens['help']!.zh, '/帮助');
    });

    test('CommandExecution：result.kind=error 是业务失败', () {
      final failed = CommandExecution.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'commandId': 'c1',
        'result': <String, dynamic>{'kind': 'error', 'text': '权限不足'},
      });
      expect(failed.failed, isTrue);
      expect(failed.errorText, '权限不足');
      expect(failed.toJson()['result'], <String, dynamic>{
        'kind': 'error',
        'text': '权限不足',
      });

      final ok = CommandExecution.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'commandId': 'c1',
        'result': <String, dynamic>{'kind': 'ok'},
      });
      expect(ok.failed, isFalse);
      expect(ok.errorText, isNull);

      final back = CommandExecution.fromJson(failed.toJson());
      expect(back.sessionId, 's1');
      expect(back.commandId, 'c1');
      expect(back.failed, isTrue);
      expect(back.errorText, '权限不足');
    });

    test('PermissionReply 往返；result 原样保留', () {
      final reply = PermissionReply.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'set': 'ask',
        'commandId': 'c2',
        'result': <String, dynamic>{'kind': 'error', 'text': '未知权限'},
      });
      expect(reply.set, 'ask');
      expect(reply.failed, isTrue);
      expect(reply.errorText, '未知权限');
      final back = PermissionReply.fromJson(reply.toJson());
      expect(back.toJson(), reply.toJson());
    });
  });

  group('host / providers', () {
    test('HostInfo 往返（可空默认字段缺席不写回）', () {
      final info = HostInfo.fromJson(<String, dynamic>{
        'version': '2.10.0',
        'dshVersion': '0.9.1',
        'cwd': '/home/u/project',
        'attachedSessions': 2,
        'canOpenPath': false,
        'defaultProvider': 'deepseek',
        'defaultModel': 'deepseek-chat',
      });
      expect(info.attachedSessions, 2);
      expect(info.canOpenPath, isFalse);
      final back = HostInfo.fromJson(info.toJson());
      expect(back.toJson(), info.toJson());

      final bare = HostInfo.fromJson(<String, dynamic>{
        'attachedSessions': null,
      });
      expect(bare.version, '');
      expect(bare.attachedSessions, 0);
      expect(bare.toJson().containsKey('defaultProvider'), isFalse);
    });

    test('CustomProviderCapability：protocols 畸形成员跳过', () {
      final capability = CustomProviderCapability.fromJson(<String, dynamic>{
        'available': true,
        'protocols': <dynamic>['openai', '', 3, 'anthropic'],
        'revision': 4,
      });
      expect(capability.available, isTrue);
      expect(capability.protocols, <String>['openai', 'anthropic']);
      expect(capability.revision, 4);
      expect(
        CustomProviderCapability.fromJson(capability.toJson()).toJson(),
        capability.toJson(),
      );
    });

    test('ProviderEntry：未知内核字段保留在 raw 并再输出', () {
      final json = <String, dynamic>{
        'id': 'p1',
        'displayName': 'Provider 1',
        'active': true,
        'configurable': true,
        'configured': true,
        'removable': false,
        'defaultBaseURL': 'https://api.example.com',
        'baseURLEnv': 'P1_KEY',
        'settingsNs': 'providers:custom:p1',
        'credential': <String, dynamic>{
          'ref': 'p1',
          'configured': true,
          'writable': false,
        },
        'config': <String, dynamic>{'api': 'openai'},
        // 桥升级后新增的内核字段：客户端不认识也必须原样带回去。
        'futureKernelField': <String, dynamic>{'deep': true},
      };
      final entry = ProviderEntry.fromJson(json);
      expect(entry.displayName, 'Provider 1');
      expect(entry.credential!['writable'], isFalse);
      expect(entry.config!['api'], 'openai');
      expect(entry.toJson(), json);
      expect(entry.toJson()['futureKernelField'], <String, dynamic>{
        'deep': true,
      });
    });

    test('ProvidersSnapshot：往返保留 provider 的未知字段；revision 非 int 跳过', () {
      final json = <String, dynamic>{
        'writable': true,
        'revisionByNamespace': <String, dynamic>{
          'providers': 3,
          'models': 7,
          'broken': 'not-int',
          'missing': null,
        },
        'customProvider': <String, dynamic>{
          'available': true,
          'protocols': <dynamic>['openai'],
          'revision': 2,
        },
        'providers': <dynamic>[
          <String, dynamic>{
            'id': 'p1',
            'displayName': 'Provider 1',
            'active': true,
            'configurable': true,
            'configured': true,
            'removable': false,
            'futureKernelField': <String, dynamic>{'deep': true},
          },
          'garbage',
        ],
      };
      final snapshot = ProvidersSnapshot.fromJson(json);
      expect(snapshot.writable, isTrue);
      expect(snapshot.revisionByNamespace, <String, int>{
        'providers': 3,
        'models': 7,
      });
      expect(snapshot.providers, hasLength(1));

      final back = ProvidersSnapshot.fromJson(snapshot.toJson());
      expect(back.toJson(), snapshot.toJson());
      expect(back.providers.single.raw['futureKernelField'], <String, dynamic>{
        'deep': true,
      });
      expect(back.toJson()['providers'], isA<List<dynamic>>());
      expect(
        (back.toJson()['providers'] as List<dynamic>).single,
        containsPair('futureKernelField', <String, dynamic>{'deep': true}),
      );
    });
  });

  group('default-model / models', () {
    test('ModelCatalogReply（default-model）往返：没有 current / routable', () {
      final json = _modelGroups();
      final reply = ModelCatalogReply.fromJson(json);
      expect(reply.groups.single.id, 'deepseek');
      expect(reply.groups.single.models.single.id, 'deepseek-chat');
      expect(reply.groups.single.models.single.description, '通用对话');
      expect(reply.groups.single.models.single.reasoning!.defaultEffort, 'low');
      expect(reply.failures.single.provider, 'broken');
      // 目录帧只有 groups / failures，不得凭空长出会话字段。
      expect(reply.toJson().containsKey('current'), isFalse);
      expect(reply.toJson().containsKey('routable'), isFalse);
      expect(reply.toJson(), json);
    });

    test(
      'ModelsReply（models）往返：sessionId/current/routable/groups/failures',
      () {
        final json = <String, dynamic>{
          'sessionId': 's1',
          'current': <String, dynamic>{
            'provider': 'deepseek',
            'model': 'deepseek-chat',
            'reasoningEffort': 'high',
          },
          'routable': true,
          ..._modelGroups(),
        };
        final reply = ModelsReply.fromJson(json);
        expect(reply.sessionId, 's1');
        expect(reply.current.provider, 'deepseek');
        expect(reply.current.model, 'deepseek-chat');
        expect(reply.current.reasoningEffort, 'high');
        expect(reply.routable, isTrue);
        expect(reply.groups, hasLength(1));
        expect(reply.failures.single.message, '连不上');
        final back = ModelsReply.fromJson(reply.toJson());
        expect(back.toJson(), json);
      },
    );

    test('SentReply 往返：带 selected / 不带 selected', () {
      final json = <String, dynamic>{
        'type': 'select-model',
        'sessionId': 's1',
        'accepted': true,
        'selected': <String, dynamic>{
          'provider': 'deepseek',
          'model': 'deepseek-chat',
          'reasoningEffort': 'low',
        },
      };
      final reply = SentReply.fromJson(json);
      expect(reply.type, 'select-model');
      expect(reply.accepted, isTrue);
      expect(reply.selected!.model, 'deepseek-chat');
      expect(reply.toJson(), json);

      final noSelected = SentReply.fromJson(<String, dynamic>{
        'type': 'select-model',
        'sessionId': 's1',
        'accepted': false,
      });
      expect(noSelected.selected, isNull);
      expect(noSelected.toJson(), <String, dynamic>{
        'type': 'select-model',
        'sessionId': 's1',
        'accepted': false,
      });
    });
  });

  group('GatewayClient 扩展', () {
    test('commandOptions 发 command-options 帧并解析应答', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'sessionId': 's1',
          'command': 'permission',
          'options': <dynamic>[_option('ask', '询问', selected: true)],
        };
      final reply = await gw.commandOptions(
        sessionId: 's1',
        command: CommandSubmenu.permission,
      );
      expect(gw.requests.single.type, 'command-options');
      expect(gw.requests.single.payload, <String, dynamic>{
        'sessionId': 's1',
        'command': 'permission',
      });
      expect(reply.options.single.id, 'ask');
    });

    test('selectModelSent 走 12s 超时，空 reasoningEffort 不下发', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'type': 'select-model',
          'sessionId': 's1',
          'accepted': true,
          'selected': <String, dynamic>{'provider': 'p', 'model': 'm'},
        };
      final reply = await gw.selectModelSent(
        sessionId: 's1',
        provider: 'p',
        model: 'm',
        reasoningEffort: '',
      );
      expect(gw.lastTimeout, const Duration(seconds: 12));
      expect(gw.requests.single.type, 'select-model');
      expect(
        gw.requests.single.payload.containsKey('reasoningEffort'),
        isFalse,
      );
      expect(reply.accepted, isTrue);
      expect(reply.selected!.provider, 'p');
    });

    test('commandSelect 发 command-select 帧（optionId 用编码结果）', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'sessionId': 's1',
          'command': 'model',
          'selected': <String, dynamic>{
            'id': encodeModelOptionId('p', 'm'),
            'label': 'P / M',
            'selected': true,
          },
        };
      final selection = await gw.commandSelect(
        sessionId: 's1',
        command: CommandSubmenu.model,
        optionId: encodeModelOptionId('p', 'm'),
      );
      expect(gw.requests.single.type, 'command-select');
      expect(gw.requests.single.payload, <String, dynamic>{
        'sessionId': 's1',
        'command': 'model',
        'optionId': 'WyJwIiwibSJd',
      });
      expect(selection.selected.id, 'WyJwIiwibSJd');
      expect(
        decodeModelOptionId(selection.selected.id),
        const ModelOptionRef('p', 'm'),
      );
    });

    test('permissionSet 发 permission 帧（桥内部复用 /permission）', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'sessionId': 's1',
          'set': 'ask',
          'commandId': 'c2',
          'result': <String, dynamic>{'kind': 'ok'},
        };
      final reply = await gw.permissionSet(sessionId: 's1', name: 'ask');
      expect(gw.requests.single.type, 'permission');
      expect(gw.requests.single.payload, <String, dynamic>{
        'sessionId': 's1',
        'name': 'ask',
      });
      expect(reply.set, 'ask');
      expect(reply.failed, isFalse);
    });

    test('commandExecute 发 command-execute 帧', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'sessionId': 's1',
          'commandId': 'c1',
          'result': <String, dynamic>{'kind': 'ok', 'text': 'done'},
        };
      final execution = await gw.commandExecute(
        sessionId: 's1',
        line: '/model p:m',
      );
      expect(gw.requests.single.type, 'command-execute');
      expect(gw.requests.single.payload, <String, dynamic>{
        'sessionId': 's1',
        'line': '/model p:m',
      });
      expect(execution.commandId, 'c1');
      expect(execution.failed, isFalse);
    });

    test('commandsCatalog 发 commands 帧', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'sessionId': 's1',
          'commands': <dynamic>[
            <String, dynamic>{'name': '/model', 'description': '切换模型'},
          ],
          'builtinTokens': <String, dynamic>{},
        };
      final catalog = await gw.commandsCatalog('s1');
      expect(gw.requests.single.type, 'commands');
      expect(gw.requests.single.payload, <String, dynamic>{'sessionId': 's1'});
      expect(catalog.commands.single.name, '/model');
    });

    test('hostInfo 发空 payload 的 host 帧', () async {
      final gw = _FakeGateway()
        ..reply = <String, dynamic>{
          'version': '1.2.3',
          'dshVersion': '2.10.0',
          'cwd': '/srv/ws',
          'attachedSessions': 2,
          'canOpenPath': true,
        };
      final host = await gw.hostInfo();
      expect(gw.requests.single.type, 'host');
      expect(gw.requests.single.payload, isEmpty);
      expect(host.cwd, '/srv/ws');
      expect(host.attachedSessions, 2);
    });

    test(
      'providersSnapshot / defaultModelGroups / sessionModelsReply 的帧形状',
      () async {
        final gw = _FakeGateway();
        gw.reply = <String, dynamic>{
          'writable': true,
          'revisionByNamespace': <String, dynamic>{'settings': 1},
          'customProvider': <String, dynamic>{'supported': true},
          'providers': <dynamic>[],
        };
        await gw.providersSnapshot();
        expect(gw.requests.last.type, 'providers');
        expect(gw.requests.last.payload, isEmpty);

        gw.reply = _modelGroups();
        final catalog = await gw.defaultModelGroups();
        expect(gw.requests.last.type, 'default-model');
        expect(gw.requests.last.payload, isEmpty);
        expect(catalog.groups.single.id, 'deepseek');

        gw.reply = <String, dynamic>{
          ..._modelGroups(),
          'sessionId': 's1',
          'current': <String, dynamic>{'provider': 'deepseek', 'model': 'chat'},
          'routable': true,
        };
        final models = await gw.sessionModelsReply('s1');
        expect(gw.requests.last.type, 'models');
        expect(gw.requests.last.payload, <String, dynamic>{'sessionId': 's1'});
        expect(models.current.model, 'chat');
      },
    );
  });

  group('已知缺陷（lib/ 未改，lead 修）', () {
    test('模型组内 models 非数组会整帧抛 TypeError，不是容错跳过', () {
      // models_view.dart:87 `(j['models'] as List? ?? const [])` 是裸强转，
      // command_frames.dart 的 _groupsOf 只保证组本身是 Map。
      // 桥若回一个形状不对的组，客户端会整帧失败而不是丢该组。
      expect(
        () => ModelsReply.fromJson(<String, dynamic>{
          'sessionId': 's1',
          'current': <String, dynamic>{},
          'routable': true,
          'groups': <dynamic>[
            <String, dynamic>{'id': 'g', 'name': 'G', 'models': 'oops'},
          ],
        }),
        throwsA(isA<TypeError>()),
      );
    });
  });
}
