/// 命令 / 主机 / 模型设置面的 WS 帧客户端封装（纯协议层，不碰 UI）。
///
/// 三个帧族（事实来源逐条标注）：
/// - `commands-v1`：`commands` / `command-execute` / `command-options` /
///   `command-select` / `permission`（bridge `src/host/ws-commands.ts`）；
/// - `host`（bridge `src/host/ws-host.ts:30-67`）；
/// - `providers` / `default-model`（`src/host/ws-settings.ts:44-84`）与
///   `models` / `select-model`（`src/host/ws-models.ts:45-82`）。
///
/// 与 `gateway_api.dart` 的分工：那边保留既有 raw 方法，本文件只加**类型化**
/// 解析与不同名的方法，便于逐步迁移。
///
/// 注意：`save-default-model` **故意不实现**。WS 侧直接回
/// `NOT_IMPLEMENTED`（`src/host/ws-models.ts:37-39`），提示「改用 REST」；
/// 但 REST 侧并没有等价的「写默认模型」端点——`POST /api/v1/settings/providers`
/// 是**新建自定义 provider**（openapi `createCustomProvider`），
/// `PATCH /settings/providers/{id}` 只改 provider 自身字段（`ProviderPatch`），
/// 两者都不写全局默认模型（`ProviderSettings` 也没有 default 字段）。
/// 也就是说这个能力目前**服务端根本没实现**，客户端发帧只会拿到 NOT_IMPLEMENTED，
/// 走 REST 也无处可去。已实现的是「按会话选模型」（`session-models` /
/// `select-model`），足够覆盖客户端的真实需求；等桥上补了写端点再接。
library;
import 'dart:convert';
import 'capabilities.dart';
import 'gateway.dart';
import 'models_view.dart';
/// 命令目录能力位（bridge `src/host/capabilities.ts`，逐字一致）。
const String commandsFrameCapability = DsCapabilities.commands;
/// Provider 设置能力位（bridge `src/host/capabilities.ts`）。
const String providerSettingsFrameCapability = DsCapabilities.providerSettings;
// ───────────────────────── 通用宽容解析 ─────────────────────────
String _str(Object? v) => v is String ? v : '';
String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _intOf(Object? v) => v is int ? v : v is num ? v.toInt() : null;
bool _boolOf(Object? v) => v == true;
bool? _boolOrNull(Object? v) => v is bool ? v : null;
Map<String, dynamic>? _mapOf(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : null;
List<dynamic> _listOf(Object? v) => v is List ? v : const [];
Iterable<Map<String, dynamic>> _maps(Object? v) sync* {
  for (final entry in _listOf(v)) {
    final map = _mapOf(entry);
    if (map != null) yield map;
  }
}
// ───────────────────────── 命令族 ─────────────────────────
/// `command-options` / `command-select` 支持的二级菜单（`ws-commands.ts:191-228`）。
enum CommandSubmenu {
  model('model'),
  permission('permission');
  const CommandSubmenu(this.wire);
  final String wire;
  static CommandSubmenu? fromWire(Object? v) => switch (v) {
    'model' => CommandSubmenu.model,
    'permission' => CommandSubmenu.permission,
    _ => null,
  };
}
/// model 选项 id 解出的 `[provider, model]`。
class ModelOptionRef {
  const ModelOptionRef(this.provider, this.model);
  final String provider; final String model;
  Map<String, dynamic> toJson() =>
      <String, dynamic>{'provider': provider, 'model': model};
  @override
  bool operator ==(Object other) =>
      other is ModelOptionRef &&
      other.provider == provider &&
      other.model == model;
  @override
  int get hashCode => Object.hash(provider, model);
}
/// model 选项 id 编码：`base64url(JSON([provider, model]))`，**无 padding**。
///
/// 与 `ws-commands.ts:243-246` 的
/// `Buffer.from(JSON.stringify([provider, model]),'utf8').toString('base64url')`
/// 逐字节一致；opaque 给客户端原样回传。
String encodeModelOptionId(String provider, String model) =>
    base64Url.encode(utf8.encode(jsonEncode([provider, model]))).replaceAll('=', '');
/// 解 model 选项 id；形状不合法返回 null（对齐 `ws-commands.ts:249-257`：
/// JSON 数组长度 2，且两个元素都是非空字符串）。
ModelOptionRef? decodeModelOptionId(String optionId) {
  try {
    final value = jsonDecode(utf8.decode(base64Url.decode(_padBase64(optionId))));
    if (value is! List || value.length != 2) return null;
    final provider = value[0];
    final model = value[1];
    if (provider is! String || provider.isEmpty) return null;
    if (model is! String || model.isEmpty) return null;
    return ModelOptionRef(provider, model);
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}
/// Node 的 base64url 不带 padding，Dart 解码要求 4 的倍数。
String _padBase64(String value) {
  final remainder = value.length % 4;
  return remainder == 0 ? value : value + '=' * (4 - remainder);
}
/// 二级菜单一项（`ws-commands.ts:26-32` 的 `SubmenuOption`）。
class CommandOption {
  const CommandOption({required this.id, required this.label, this.detail,
      this.description, this.selected = false});
  factory CommandOption.fromJson(Map<String, dynamic> json) => CommandOption(
      id: _str(json['id']), label: _str(json['label']),
      detail: _strOrNull(json['detail']),
      description: _strOrNull(json['description']),
      selected: _boolOf(json['selected']));
  final String id; final String label;
  /// model 选项是 provider 组名；permission 通常没有。
  final String? detail; final String? description;
  final bool selected;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id, 'label': label, if (detail != null) 'detail': detail,
    if (description != null) 'description': description, 'selected': selected,
  };
}
/// `command-options` 应答（`ws-commands.ts:105-122`）。
class CommandOptionsReply {
  const CommandOptionsReply({required this.sessionId, required this.command,
      required this.options});
  factory CommandOptionsReply.fromJson(Map<String, dynamic> json) =>
      CommandOptionsReply(
        sessionId: _str(json['sessionId']), command: _str(json['command']),
        options: <CommandOption>[
          for (final map in _maps(json['options'])) CommandOption.fromJson(map),
        ],
      );
  final String sessionId; final String command;
  final List<CommandOption> options;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId, 'command': command,
    'options': <Map<String, dynamic>>[for (final o in options) o.toJson()],
  };
}
/// `command-selected` 应答，`selected` 是本轮生效项（`ws-commands.ts:126-167`）。
class CommandSelection {
  const CommandSelection({required this.sessionId, required this.command,
      required this.selected});
  factory CommandSelection.fromJson(Map<String, dynamic> json) =>
      CommandSelection(
        sessionId: _str(json['sessionId']), command: _str(json['command']),
        selected: CommandOption.fromJson(
            _mapOf(json['selected']) ?? const <String, dynamic>{}),
      );
  final String sessionId; final String command;
  final CommandOption selected;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId, 'command': command, 'selected': selected.toJson(),
  };
}
/// `commands` 里的一条命令（`ws-commands.ts:61-85`）。
class CommandDescriptor {
  const CommandDescriptor({required this.name, required this.description,
      this.input, this.definitionId, this.builtin});
  factory CommandDescriptor.fromJson(Map<String, dynamic> json) =>
      CommandDescriptor(
        name: _str(json['name']), description: _str(json['description']),
        input: _strOrNull(json['input']),
        definitionId: _strOrNull(json['definitionId']),
        builtin: _boolOrNull(json['builtin']),
      );
  final String name; final String description;
  final String? input; final String? definitionId;
  final bool? builtin;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name, 'description': description, if (input != null) 'input': input,
    if (definitionId != null) 'definitionId': definitionId,
    if (builtin != null) 'builtin': builtin,
  };
}
/// `builtinTokens` 一项：同一 first-party 命令的 en/zh 拼写
/// （bridge `src/host/chat-contracts.ts:262-269`）。
class BuiltinCommandToken {
  const BuiltinCommandToken({required this.en, required this.zh});
  factory BuiltinCommandToken.fromJson(Map<String, dynamic> json) =>
      BuiltinCommandToken(en: _str(json['en']), zh: _str(json['zh']));
  final String en; final String zh;
  Map<String, dynamic> toJson() => <String, dynamic>{'en': en, 'zh': zh};
}
/// `commands` 应答（`ws-commands.ts:61-85`）。
class CommandsCatalog {
  const CommandsCatalog({required this.sessionId, required this.commands,
      required this.builtinTokens});
  factory CommandsCatalog.fromJson(Map<String, dynamic> json) {
    final tokens = <String, BuiltinCommandToken>{};
    final rawTokens = _mapOf(json['builtinTokens']);
    if (rawTokens != null) {
      for (final entry in rawTokens.entries) {
        final map = _mapOf(entry.value);
        if (map != null) tokens[entry.key] = BuiltinCommandToken.fromJson(map);
      }
    }
    return CommandsCatalog(
      sessionId: _str(json['sessionId']),
      commands: <CommandDescriptor>[
        for (final map in _maps(json['commands'])) CommandDescriptor.fromJson(map),
      ],
      builtinTokens: tokens,
    );
  }
  final String sessionId; final List<CommandDescriptor> commands;
  final Map<String, BuiltinCommandToken> builtinTokens;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId,
    'commands': <Map<String, dynamic>>[for (final c in commands) c.toJson()],
    'builtinTokens': <String, dynamic>{
      for (final e in builtinTokens.entries) e.key: e.value.toJson(),
    },
  };
}
/// `command-executed` 应答（`ws-commands.ts:89-101`）。
///
/// `result.kind == 'error'` 是**业务失败**（传输成功），展示 `result.text`。
class CommandExecution {
  const CommandExecution({required this.sessionId, required this.commandId,
      required this.result});
  factory CommandExecution.fromJson(Map<String, dynamic> json) =>
      CommandExecution(
        sessionId: _str(json['sessionId']),
        commandId: _str(json['commandId']),
        result: _mapOf(json['result']) ?? const <String, dynamic>{},
      );
  final String sessionId; final String commandId;
  final Map<String, dynamic> result;
  bool get failed => result['kind'] == 'error';
  String? get errorText => failed ? _strOrNull(result['text']) : null;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId, 'commandId': commandId, 'result': result,
  };
}
/// `permission` 应答（`ws-commands.ts:171-189`）：走官方 `/permission 名称`。
class PermissionReply {
  const PermissionReply({required this.sessionId, required this.set,
      required this.commandId, required this.result});
  factory PermissionReply.fromJson(Map<String, dynamic> json) => PermissionReply(
    sessionId: _str(json['sessionId']), set: _str(json['set']),
    commandId: _str(json['commandId']),
    result: _mapOf(json['result']) ?? const <String, dynamic>{},
  );
  final String sessionId; final String set;
  final String commandId; final Map<String, dynamic> result;
  bool get failed => result['kind'] == 'error';
  String? get errorText => failed ? _strOrNull(result['text']) : null;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId, 'set': set, 'commandId': commandId,
    'result': result,
  };
}
// ───────────────────────── host / providers / models ─────────────────────────
/// `host` 应答（`src/host/ws-host.ts:45-58`）。`canOpenPath` 本桥恒为 false。
class HostInfo {
  const HostInfo({required this.version, required this.dshVersion,
      required this.cwd, required this.attachedSessions, required this.canOpenPath,
      this.defaultProvider, this.defaultModel});
  factory HostInfo.fromJson(Map<String, dynamic> json) => HostInfo(
    version: _str(json['version']), dshVersion: _str(json['dshVersion']),
    cwd: _str(json['cwd']),
    attachedSessions: _intOf(json['attachedSessions']) ?? 0,
    canOpenPath: _boolOf(json['canOpenPath']),
    defaultProvider: _strOrNull(json['defaultProvider']),
    defaultModel: _strOrNull(json['defaultModel']),
  );
  final String version; final String dshVersion;
  final String cwd; final int attachedSessions;
  final bool canOpenPath; final String? defaultProvider;
  final String? defaultModel;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': version, 'dshVersion': dshVersion, 'cwd': cwd,
    'attachedSessions': attachedSessions, 'canOpenPath': canOpenPath,
    if (defaultProvider != null) 'defaultProvider': defaultProvider,
    if (defaultModel != null) 'defaultModel': defaultModel,
  };
}
/// `customProvider` 能力块（`src/host/settings-adapter.ts:258-262`）。
class CustomProviderCapability {
  const CustomProviderCapability({required this.available,
      required this.protocols, this.revision});
  factory CustomProviderCapability.fromJson(Map<String, dynamic> json) =>
      CustomProviderCapability(
        available: _boolOf(json['available']),
        protocols: <String>[
          for (final p in _listOf(json['protocols']))
            if (p is String && p.isNotEmpty) p,
        ],
        revision: _intOf(json['revision']),
      );
  final bool available; final List<String> protocols;
  final int? revision;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'available': available, 'protocols': protocols,
    if (revision != null) 'revision': revision,
  };
}
/// `providers[]` 一项（`src/host/settings-adapter.ts:263-281`）。
///
/// 已知字段显式声明；未知的内核字段保留在 [raw]，序列化原样回写，桥升级不丢字段。
class ProviderEntry {
  const ProviderEntry({required this.raw, required this.id,
      required this.displayName, required this.active,
      required this.configurable, required this.configured,
      required this.removable, this.defaultBaseURL, this.baseURLEnv,
      this.settingsNs, this.credential, this.config});
  factory ProviderEntry.fromJson(Map<String, dynamic> json) => ProviderEntry(
    raw: Map<String, dynamic>.from(json), id: _str(json['id']),
    displayName: _str(json['displayName']), active: _boolOf(json['active']),
    configurable: _boolOf(json['configurable']),
    configured: _boolOf(json['configured']),
    removable: _boolOf(json['removable']),
    defaultBaseURL: _strOrNull(json['defaultBaseURL']),
    baseURLEnv: _strOrNull(json['baseURLEnv']),
    settingsNs: _strOrNull(json['settingsNs']),
    credential: _mapOf(json['credential']), config: _mapOf(json['config']),
  );
  final Map<String, dynamic> raw; final String id;
  final String displayName; final bool active;
  final bool configurable; final bool configured;
  final bool removable; final String? defaultBaseURL;
  final String? baseURLEnv; final String? settingsNs;
  /// `{ref, configured, writable}`，形状未固化，保留 Map。
  final Map<String, dynamic>? credential;
  /// `projectConfig()` 输出（displayName/api/baseURL/models/...）。
  final Map<String, dynamic>? config;
  Map<String, dynamic> toJson() => Map<String, dynamic>.from(raw);
}
/// `providers` 应答：**原样** `settings.listProviders()` 对象
/// （`src/host/ws-settings.ts:59-67`、`src/host/settings-adapter.ts:224-283`）。
class ProvidersSnapshot {
  const ProvidersSnapshot({required this.writable, required this.revisionByNamespace,
      required this.customProvider, required this.providers});
  factory ProvidersSnapshot.fromJson(Map<String, dynamic> json) {
    final revisions = <String, int>{};
    final rawRevisions = _mapOf(json['revisionByNamespace']);
    if (rawRevisions != null) {
      for (final e in rawRevisions.entries) {
        final revision = _intOf(e.value);
        if (revision != null) revisions[e.key] = revision;
      }
    }
    return ProvidersSnapshot(
      writable: _boolOf(json['writable']),
      revisionByNamespace: revisions,
      customProvider: CustomProviderCapability.fromJson(
          _mapOf(json['customProvider']) ?? const <String, dynamic>{}),
      providers: <ProviderEntry>[
        for (final map in _maps(json['providers'])) ProviderEntry.fromJson(map),
      ],
    );
  }
  final bool writable; final Map<String, int> revisionByNamespace;
  final CustomProviderCapability customProvider; final List<ProviderEntry> providers;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'writable': writable, 'revisionByNamespace': revisionByNamespace,
    'customProvider': customProvider.toJson(),
    'providers': <Map<String, dynamic>>[for (final p in providers) p.toJson()],
  };
}
/// 全局模型目录：`default-model` 应答 `{groups, failures}`
/// （`src/host/ws-settings.ts:46-55`），**没有** `current` / `routable`。
class ModelCatalogReply {
  const ModelCatalogReply({required this.groups, required this.failures});
  factory ModelCatalogReply.fromJson(Map<String, dynamic> json) =>
      ModelCatalogReply(groups: _groupsOf(json['groups']),
          failures: _failuresOf(json['failures']));
  final List<ModelProviderGroup> groups; final List<ModelFailure> failures;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'groups': _groupsToJson(groups), 'failures': _failuresToJson(failures),
  };
}
/// 会话模型目录：`models` 应答
/// `{sessionId, current, routable, groups, failures}`（`ws-models.ts:47-60`）。
class ModelsReply {
  const ModelsReply({required this.sessionId, required this.current,
      required this.routable, required this.groups, required this.failures});
  factory ModelsReply.fromJson(Map<String, dynamic> json) => ModelsReply(
    sessionId: _str(json['sessionId']),
    current: ModelSelection.fromJson(
        _mapOf(json['current']) ?? const <String, dynamic>{}),
    routable: _boolOf(json['routable']),
    groups: _groupsOf(json['groups']), failures: _failuresOf(json['failures']),
  );
  final String sessionId; final ModelSelection current;
  final bool routable; final List<ModelProviderGroup> groups;
  final List<ModelFailure> failures;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId, 'current': current.toJson(), 'routable': routable,
    'groups': _groupsToJson(groups), 'failures': _failuresToJson(failures),
  };
}
/// `select-model` 的 `sent` 应答（`ws-models.ts:64-82`）。
///
/// 五个生产者共享 `kind:'sent'`，必须看 `data.type == 'select-model'`。
/// 语义 **fire-and-forget**：切换已提交，`selected` 只供本端乐观更新。
class SentReply {
  const SentReply({required this.type, required this.sessionId,
      required this.accepted, this.selected});
  factory SentReply.fromJson(Map<String, dynamic> json) {
    final selected = _mapOf(json['selected']);
    return SentReply(
      type: _str(json['type']), sessionId: _str(json['sessionId']),
      accepted: _boolOf(json['accepted']),
      selected: selected == null ? null : ModelSelection.fromJson(selected),
    );
  }
  final String type; final String sessionId;
  final bool accepted; final ModelSelection? selected;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': type, 'sessionId': sessionId, 'accepted': accepted,
    if (selected != null) 'selected': selected!.toJson(),
  };
}
List<ModelProviderGroup> _groupsOf(Object? value) => <ModelProviderGroup>[
  for (final map in _maps(value)) ModelProviderGroup.fromJson(map),
];
List<ModelFailure> _failuresOf(Object? value) => <ModelFailure>[
  for (final map in _maps(value)) ModelFailure.fromJson(map),
];
List<Map<String, dynamic>> _groupsToJson(List<ModelProviderGroup> groups) => [
  for (final g in groups)
    <String, dynamic>{
      'id': g.id, 'name': g.name,
      'models': <Map<String, dynamic>>[for (final m in g.models) m.toJson()],
    },
];
List<Map<String, dynamic>> _failuresToJson(List<ModelFailure> failures) => [
  for (final f in failures)
    <String, dynamic>{'provider': f.provider, 'message': f.message},
];
// ───────────────────────── GatewayClient 扩展 ─────────────────────────
/// 命令 / 主机 / 模型帧的类型化入口（方法名与 `gateway_api.dart` 不重名）。
extension GatewayCommandFrames on GatewayClient {
  /// 二级菜单选项（`command-options`，`ws-commands.ts:105-122`）。
  /// 只支持 model / permission，其它命令桥侧回 `bad-request`。
  Future<CommandOptionsReply> commandOptions({
    required String sessionId,
    required CommandSubmenu command,
  }) async => CommandOptionsReply.fromJson(await request('command-options',
      <String, dynamic>{'sessionId': sessionId, 'command': command.wire}));
  /// 提交二级菜单选项（`command-select`，`ws-commands.ts:126-167`）。
  /// model 的 optionId 用 [encodeModelOptionId] 生成。
  Future<CommandSelection> commandSelect({
    required String sessionId,
    required CommandSubmenu command,
    required String optionId,
  }) async => CommandSelection.fromJson(await request('command-select',
      <String, dynamic>{'sessionId': sessionId, 'command': command.wire,
        'optionId': optionId}));
  /// 执行整行斜杠命令（`command-execute`，`ws-commands.ts:89-101`）。
  /// 业务失败在 `result.kind == 'error'`，不是传输错误。
  Future<CommandExecution> commandExecute({
    required String sessionId,
    required String line,
  }) async => CommandExecution.fromJson(await request('command-execute',
      <String, dynamic>{'sessionId': sessionId, 'line': line}));
  /// 会话命令目录（`commands`，`ws-commands.ts:61-85`）。
  Future<CommandsCatalog> commandsCatalog(String sessionId) async =>
      CommandsCatalog.fromJson(await request(
          'commands', <String, dynamic>{'sessionId': sessionId}));
  /// 切换会话权限档位（`permission`，`ws-commands.ts:171-189`）；
  /// 桥内部复用 `/permission 名称`，不触发模型。
  Future<PermissionReply> permissionSet({
    required String sessionId,
    required String name,
  }) async => PermissionReply.fromJson(await request('permission',
      <String, dynamic>{'sessionId': sessionId, 'name': name}));
  /// 主机信息快照（`host`，`src/host/ws-host.ts:30-67`）。
  Future<HostInfo> hostInfo() async =>
      HostInfo.fromJson(await request('host', const <String, dynamic>{}));
  /// 可配置 Provider 清单（`providers`，`src/host/ws-settings.ts:59-67`）；
  /// 需 `settings.read` scope 与 [providerSettingsFrameCapability]。
  Future<ProvidersSnapshot> providersSnapshot() async => ProvidersSnapshot.fromJson(
      await request('providers', const <String, dynamic>{}));
  /// 全局模型目录（`default-model`，`src/host/ws-settings.ts:46-55`）；
  /// 不带 sessionId，新建会话时也能列模型；需 `settings.read`。
  Future<ModelCatalogReply> defaultModelGroups() async => ModelCatalogReply.fromJson(
      await request('default-model', const <String, dynamic>{}));
  /// 会话模型目录（`models`，`src/host/ws-models.ts:47-60`）；
  /// `sessionId` 必填，缺了桥侧回 `MISSING_PARAMS`。
  Future<ModelsReply> sessionModelsReply(String sessionId) async =>
      ModelsReply.fromJson(await request(
          'models', <String, dynamic>{'sessionId': sessionId}));
  /// 提交会话模型选择（`select-model`，`src/host/ws-models.ts:64-82`）。
  ///
  /// 应答 kind 是 `sent`（共享 kind，看 `data.type` 判别）；**fire-and-forget**，
  /// 调用方只看 [SentReply.accepted]，不必等 `models` 刷新。桥侧失败走不带
  /// requestId 的 error 帧，超时给 12s，避免真机「切换中」卡 30s。
  Future<SentReply> selectModelSent({
    required String sessionId,
    required String provider,
    required String model,
    String? reasoningEffort,
    Duration timeout = const Duration(seconds: 12),
  }) async => SentReply.fromJson(await requestWithTimeout('select-model',
      <String, dynamic>{'sessionId': sessionId, 'provider': provider,
        'model': model,
        if (reasoningEffort != null && reasoningEffort.isNotEmpty)
          'reasoningEffort': reasoningEffort}, timeout));
}
