part of 'plugin_center.dart';

// 从 plugin_center.dart 拆出（宪法 §7 控行数）：内核返回值的 App 侧投影
// （PluginBundle / PluginEntry / PluginDetail）与宽容解析的小工具。
// 都是纯数据，不持有状态；`part of` 保住私有 helper 的同库可见性。
typedef PluginKernelCall = Future<KernelCallResult> Function(
  String endpoint,
  Map<String, dynamic>? args,
);

/// 一个已安装的插件包（对内核 `BundleInfo` 的 App 侧投影）。
///
/// 内核字段随版本演进，这里全部按可选解析：缺字段只影响展示，不影响列表。
class PluginBundle {
  const PluginBundle({
    required this.id,
    required this.name,
    this.title = '',
    this.version = '',
    this.description = '',
    this.enabled = false,
    this.installed = false,
    this.official = false,
    this.availability = '',
    this.readOnlyReason = '',
    this.errorText = '',
    this.entries = const <PluginEntry>[],
    this.permissions = const <String>[],
  });

  /// 内核里的 `name`（也是 `readBundleDetail` / `setBundleEnabled` 的 `name`）。
  final String id;

  /// 包名（通常与 [id] 相同，保留独立字段以便内核扩展）。
  final String name;

  /// 本地化标题；缺省时为空，展示用 [displayTitle]。
  final String title;
  final String version;
  final String description;
  final bool enabled;
  final bool installed;
  final bool official;

  /// `installation` / `profile` / `missing`，未知时为空。
  final String availability;

  /// `management-required` / `unaddressable`，未知时为空。
  final String readOnlyReason;

  /// 内核返回的管理错误（`ManagementError.diagnostic`），无错误时为空。
  final String errorText;

  /// 插件提供的入口（内核 `rows`）。
  final List<PluginEntry> entries;

  /// 如果插件清单里带权限声明就展示；当前内核不保证提供。
  final List<String> permissions;

  /// 列表/标题里给人看的名字：标题 → 包名 → id。
  String get displayTitle {
    if (title.isNotEmpty) return title;
    if (name.isNotEmpty) return name;
    return id;
  }

  /// 是否有可展示的权限声明。
  bool get hasPermissions => permissions.isNotEmpty;

  /// 是否允许在主机的插件管理里切换（只读插件或管理受限时为 false）。
  bool get manageable =>
      readOnlyReason.isEmpty && errorText.isEmpty && availability != 'missing';

  PluginBundle copyWith({bool? enabled}) => PluginBundle(
    id: id,
    name: name,
    title: title,
    version: version,
    description: description,
    enabled: enabled ?? this.enabled,
    installed: installed,
    official: official,
    availability: availability,
    readOnlyReason: readOnlyReason,
    errorText: errorText,
    entries: entries,
    permissions: permissions,
  );

  /// 容错解析，字段名兼容 `id` / `name` / `bundleName` 与本地化 `meta`。
  factory PluginBundle.fromJson(Map<String, dynamic> json) {
    final meta = _mapValue(json['meta']);
    final rows = json['rows'];
    final entries = <PluginEntry>[];
    if (rows is List) {
      for (final rawRow in rows) {
        final row = _mapValue(rawRow);
        if (row == null) continue;
        final entry = PluginEntry.fromJson(row);
        if (entry.label.isNotEmpty) entries.add(entry);
      }
    }

    final readOnlyReason = _stringValue(json['readOnlyReason']);
    final error = _mapValue(json['error']);
    final permissions = <String>[
      ..._stringList(json['permissions']),
      ..._stringList(json['scopes']),
    ];

    final id = _firstNonEmpty(<Object?>[
      json['id'],
      json['name'],
      json['bundleName'],
      json['package'],
    ]);
    final name = _firstNonEmpty(<Object?>[
      json['name'],
      json['id'],
      json['bundleName'],
    ]);

    return PluginBundle(
      id: id,
      name: name,
      title: _localized(json['title']).isNotEmpty
          ? _localized(json['title'])
          : _localized(meta?['title']),
      version: _stringValue(json['version']),
      description: _localized(meta?['description']).isNotEmpty
          ? _localized(meta?['description'])
          : _stringValue(json['description']),
      enabled: _boolValue(json['enabled']) ?? false,
      installed: _boolValue(json['installed']) ?? false,
      official: _boolValue(json['official']) ?? false,
      availability: _stringValue(json['availability']),
      readOnlyReason: readOnlyReason,
      errorText: error == null
          ? ''
          : (_stringValue(error['diagnostic']).isNotEmpty
                ? _stringValue(error['diagnostic'])
                : _stringValue(error['code'])),
      entries: List<PluginEntry>.unmodifiable(entries),
      permissions: List<String>.unmodifiable(permissions.toSet()),
    );
  }
}

/// 插件入口（内核 `BundleRowInfo` 的 UI 侧投影）。
class PluginEntry {
  const PluginEntry({
    this.rowId = '',
    this.moduleName = '',
    this.entryId = '',
    this.title = '',
  });

  final String rowId;
  final String moduleName;
  final String entryId;
  final String title;

  String get label {
    if (title.isNotEmpty) return title;
    if (moduleName.isNotEmpty) return moduleName;
    if (entryId.isNotEmpty) return entryId;
    return rowId;
  }

  factory PluginEntry.fromJson(Map<String, dynamic> json) {
    final meta = _mapValue(json['meta']);
    return PluginEntry(
      rowId: _stringValue(json['rowId']),
      moduleName: _stringValue(json['moduleName']),
      entryId: _stringValue(json['entryId']),
      title: _localized(meta?['title']),
    );
  }
}

/// 插件说明文档（内核 `BundleDetail`）：找到有 markdown，没找到 `found=false`。
class PluginDetail {
  const PluginDetail({
    required this.found,
    this.origin = '',
    this.path = '',
    this.markdown = '',
  });

  const PluginDetail.none() : this(found: false);

  final bool found;

  /// `locale` / `readme`。
  final String origin;
  final String path;
  final String markdown;

  bool get hasMarkdown => found && markdown.trim().isNotEmpty;

  factory PluginDetail.fromJson(Object? value) {
    final map = _mapValue(value);
    if (map == null) return const PluginDetail.none();
    final status = _stringValue(map['status']);
    final markdown = _stringValue(map['markdown']);
    if (status == 'found' || (status.isEmpty && markdown.isNotEmpty)) {
      return PluginDetail(
        found: true,
        origin: _stringValue(map['origin']),
        path: _stringValue(map['path']),
        markdown: markdown,
      );
    }
    return const PluginDetail.none();
  }
}

Map<String, dynamic>? _mapValue(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String _stringValue(Object? value) => value is String ? value.trim() : '';

String _firstNonEmpty(List<Object?> values) {
  for (final value in values) {
    final text = _stringValue(value);
    if (text.isNotEmpty) return text;
  }
  return '';
}

bool? _boolValue(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    switch (value.trim().toLowerCase()) {
      case 'true':
      case '1':
      case 'yes':
      case 'on':
        return true;
      case 'false':
      case '0':
      case 'no':
      case 'off':
        return false;
    }
  }
  return null;
}

List<String> _stringList(Object? value) {
  if (value is! List) return const <String>[];
  final out = <String>[];
  for (final item in value) {
    final text = _stringValue(item);
    if (text.isNotEmpty) out.add(text);
  }
  return out;
}

/// 本地化文本：字符串原样用；map 先中文，再英文，再任取一个字符串。
String _localized(Object? value) {
  if (value is String) return value.trim();
  if (value is! Map) return '';
  for (final preferred in const <String>['zh-cn', 'zh-hans', 'zh', 'en']) {
    for (final entry in value.entries) {
      if (entry.key.toString().toLowerCase() != preferred) continue;
      final text = _stringValue(entry.value);
      if (text.isNotEmpty) return text;
    }
  }
  for (final entry in value.entries) {
    final text = _stringValue(entry.value);
    if (text.isNotEmpty) return text;
  }
  return '';
}
