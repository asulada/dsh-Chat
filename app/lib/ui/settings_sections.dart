part of 'settings_page.dart';

// ---------- 连接（只读） ----------

class _ConnectionSection extends StatelessWidget {
  const _ConnectionSection({required this.colors, required this.gateway});

  final DsColors colors;
  final GatewayClient? gateway;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final gw = gateway;
    final base = gw?.baseUrl ?? DshCredentials.baseUrl ?? '';
    final device = gw?.device;
    final deviceName = _deviceName(device);
    final deviceId = _asString(device?['id']);
    final scopes = _scopes(device);
    return _Section(
      colors: c,
      title: L10n.tr('settings.s1'),
      children: [
        if (gw == null)
          _InfoRow(
            colors: c,
            icon: Icons.cloud_off_outlined,
            title: L10n.tr('settings.s2'),
            subtitle: L10n.tr('settings.s3'),
          )
        else ...[
          StreamBuilder<GatewayState>(
            stream: gw.state,
            initialData: gw.currentState,
            builder: (context, snap) => _InfoRow(
              colors: c,
              icon: Icons.cloud_done_outlined,
              title: _stateLabel(snap.data ?? gw.currentState),
              subtitle: base.isEmpty ? L10n.tr('settings.s4') : base,
            ),
          ),
          if (base.startsWith('http://'))
            _WarningBanner(colors: c, text: L10n.tr('settings.s5')),
          _InfoRow(
            colors: c,
            icon: Icons.phone_android_outlined,
            title: deviceName.isEmpty ? 'DSH Bridge' : deviceName,
            subtitle: deviceId.isEmpty ? L10n.tr('settings.s6') : deviceId,
          ),
          _BridgeVersionRow(colors: c, baseUrl: base, gateway: gw),
          _SwitchRow(
            colors: c,
            title: L10n.tr('settings.s216'),
            description: L10n.tr('settings.s217'),
            value: appSettings.clientBrief,
            onChanged: appSettings.setClientBrief,
          ),
          if (scopes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpacing.settingsCardPadH,
                vertical: DsSpacing.settingsCardPadV,
              ),
              child: Wrap(
                spacing: DsSpacing.settingsChipGap,
                runSpacing: DsSpacing.settingsChipGap,
                children: [
                  for (final s in scopes) _ScopeChip(colors: c, label: s),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.settingsCardPadH,
              vertical: DsSpacing.settingsCardPadV,
            ),
            child: Text(
              L10n.tr('settings.s7') +
                  L10n.tr('settings.s8') +
                  L10n.tr('settings.s9'),
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ),
        ],
      ],
    );
  }

  static String _deviceName(Map<String, dynamic>? device) =>
      _asString(device?['name']);

  static String _asString(Object? value) => value is String ? value.trim() : '';

  static List<String> _scopes(Map<String, dynamic>? device) {
    final raw = device?['scopes'];
    if (raw is List) {
      return List<String>.unmodifiable(raw.map((e) => e.toString()));
    }
    return const <String>[];
  }

  static String _stateLabel(GatewayState s) => switch (s) {
    GatewayState.idle => L10n.tr('settings.s2'),
    GatewayState.connecting => L10n.tr('settings.s10'),
    GatewayState.ready => L10n.tr('settings.s11'),
    GatewayState.closed => L10n.tr('settings.s12'),
    GatewayState.authFailed => L10n.tr('settings.s13'),
  };
}

// ---------- 语言 ----------

class _LanguageSection extends StatelessWidget {
  const _LanguageSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return _Section(
      colors: colors,
      title: L10n.tr('lang.section'),
      children: [DsLanguageSegmented(colors: colors)],
    );
  }
}

// ---------- 外观 ----------

class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final follows = appSettings.fontFollowsSystem;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s14'),
      children: [
        _SegmentedRow<AppThemeMode>(
          colors: c,
          label: L10n.tr('settings.s15'),
          values: AppThemeMode.values,
          selected: appSettings.themeMode,
          labels: {
            AppThemeMode.system: L10n.tr('settings.s16'),
            AppThemeMode.light: L10n.tr('settings.s17'),
            AppThemeMode.dark: L10n.tr('settings.s18'),
          },
          onChanged: appSettings.setThemeMode,
        ),
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s19'),
          description: L10n.tr('settings.s20'),
          value: follows,
          onChanged: appSettings.setFontFollowsSystem,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsCardPadH,
            vertical: DsSpacing.settingsCardPadV,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      L10n.tr('settings.s21'),
                      style: DsTypography.base.copyWith(color: c.labelPrimary),
                    ),
                  ),
                  Text(
                    '${appSettings.fontScale.toStringAsFixed(1)}×',
                    style: DsTypography.smallStrong.copyWith(color: c.brand),
                  ),
                ],
              ),
              Slider(
                value: appSettings.fontScale,
                min: 0.8,
                max: 1.5,
                divisions: 7, // 0.8 / 0.9 / … / 1.5，与 companion 的 8 落点一致
                label: appSettings.fontScale.toStringAsFixed(1),
                activeColor: c.brand,
                inactiveColor: c.inputBorder,
                onChanged: follows ? null : appSettings.setFontScale,
              ),
              Text(
                L10n.tr('settings.s22'),
                style: DsTypography.caption.copyWith(color: c.labelTertiary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------- 通用（对照官方 App「通用设置」）----------

class _GeneralSection extends StatelessWidget {
  const _GeneralSection({required this.colors, required this.gateway});

  final DsColors colors;
  final GatewayClient? gateway;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final detail = appSettings.workStepsDetail;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s23'),
      children: [
        _SegmentedRow<WorkStepsDetail>(
          colors: c,
          label: L10n.tr('settings.s24'),
          description: L10n.tr('settings.s25'),
          values: WorkStepsDetail.values,
          selected: detail,
          labels: {
            WorkStepsDetail.concise: L10n.tr('settings.s26'),
            WorkStepsDetail.standard: L10n.tr('settings.s27'),
            WorkStepsDetail.detailed: L10n.tr('settings.s28'),
            WorkStepsDetail.verbose: L10n.tr('settings.s29'),
          },
          onChanged: appSettings.setWorkStepsDetail,
        ),
        _SegmentedRow<CollapseTiming>(
          colors: c,
          label: L10n.tr('settings.s30'),
          description: L10n.tr('settings.s31'),
          values: CollapseTiming.values,
          selected: appSettings.collapseTiming,
          labels: {
            CollapseTiming.completion: L10n.tr('settings.s32'),
            CollapseTiming.nextInput: L10n.tr('settings.s33'),
          },
          onChanged: appSettings.setCollapseTiming,
        ),
        // verbose 从不折叠，「收起后显示的回复」只对可折叠档位有意义。
        if (detail != WorkStepsDetail.verbose)
          _SegmentedRow<FoldedReplies>(
            colors: c,
            label: L10n.tr('settings.s34'),
            description: L10n.tr('settings.s35'),
            values: FoldedReplies.values,
            selected: appSettings.foldedReplies,
            labels: {
              FoldedReplies.all: L10n.tr('settings.s36'),
              FoldedReplies.finalOnly: L10n.tr('settings.s37'),
            },
            onChanged: appSettings.setFoldedReplies,
          ),
        _SwitchRow(
          colors: c,
          title: L10n.tr('settings.s38'),
          description: L10n.tr('settings.s39'),
          value: appSettings.codeWorkView,
          onChanged: appSettings.setCodeWorkView,
        ),
        _SwitchRow(
          colors: c,
          title: '输入时自动滚到底部',
          description: '在输入框打字时正文跟到最新一条；关掉后只有点发送才跳到底部',
          value: appSettings.inputJumpToBottom,
          onChanged: appSettings.setInputJumpToBottom,
        ),
        _SwitchRow(
          colors: c,
          title: '缓存媒体到本地',
          description: '聊天里的图片和视频按路径+版本存到应用私有目录，第二次查看不再重复下载',
          value: appSettings.assetDiskCache,
          onChanged: appSettings.setAssetDiskCache,
        ),
        _CacheClearRow(colors: c),
        _LargeFileThresholdRow(colors: c),
        _DownloadManagerRow(colors: c, gateway: gateway),
      ],
    );
  }
}

// ---------- 发送 ----------

class _SendSection extends StatelessWidget {
  const _SendSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s42'),
      children: [
        _SegmentedRow<BusySendMode>(
          colors: c,
          label: L10n.tr('settings.s43'),
          values: BusySendMode.values,
          selected: appSettings.busySendMode,
          labels: {
            BusySendMode.queue: L10n.tr('settings.s44'),
            BusySendMode.steer: L10n.tr('settings.s45'),
          },
          onChanged: appSettings.setBusySendMode,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsCardPadH,
            vertical: DsSpacing.settingsCardPadV,
          ),
          child: Text(
            L10n.tr('settings.s46') + L10n.tr('settings.s47'),
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
        ),
      ],
    );
  }
}

// ---------- 关于 ----------

class _AboutSection extends StatefulWidget {
  const _AboutSection({required this.colors});

  final DsColors colors;

  @override
  State<_AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends State<_AboutSection> {
  String? _version; // 运行时读取；null = 还没回来或读取失败（显示占位）

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final v = await DshPlatform.appVersion();
    if (mounted && v != null) setState(() => _version = v);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return _Section(
      colors: c,
      title: L10n.tr('settings.s48'),
      children: [
        _InfoRow(
          colors: c,
          icon: Icons.chat_bubble_outline,
          title: 'DSH Chat',
          subtitle: 'Flutter client for dsh-remote-bridge',
        ),
        _InfoRow(
          colors: c,
          icon: Icons.tag_outlined,
          title: L10n.tr('settings.s49', {'version': _version ?? '…'}),
          subtitle: L10n.tr('settings.s50'),
        ),
        _UpdateCheckRow(colors: c),
        _UpdateProxyRow(colors: c),
        _InfoRow(
          colors: c,
          icon: Icons.cable_outlined,
          title: '$_subprotocol · protocol $_helloProtocol',
          subtitle: L10n.tr('settings.s51'),
        ),
      ],
    );
  }
}

/// 检查新版本（真机反馈 2026-11-04 第 9 项）：拉本仓 GitHub Release，
/// 与 `_appVersion` 比完整 semver；有新版用系统下载器下载 APK
/// （通知栏提示，用户点通知进安装流程）。

// ---------- 图片磁盘缓存 ----------

/// 「清理图片缓存」行：显示当前占用（进入设置页时异步扫一遍目录），点按先问一句。
///
/// 缓存本身在 `bridge/asset_cache.dart`；开关（默认开）在「通用」区，
/// 这一行只负责「看用了多少 / 一键清空」（2026-12-08 用户要求加开关时顺带要的口子）。
class _CacheClearRow extends StatefulWidget {
  const _CacheClearRow({required this.colors});

  final DsColors colors;

  @override
  State<_CacheClearRow> createState() => _CacheClearRowState();
}

class _CacheClearRowState extends State<_CacheClearRow> {
  String _label = '…';

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final cache = AssetCache.instance;
    final label = cache == null ? '不可用' : await cache.usageLabel();
    if (!mounted) return;
    setState(() => _label = label);
  }

  Future<void> _clear() async {
    final cache = AssetCache.instance;
    final messenger = ScaffoldMessenger.of(context);
    if (cache == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('当前设备没有可写的缓存目录', style: DsTypography.small),
        ),
      );
      return;
    }
    final before = _label;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清理媒体缓存？'),
        content: Text(
          '当前 $before，清空后图片和视频会重新联网取一次（不影响宿主机上的文件）。',
          style: DsTypography.small,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final removed = await cache.clear();
    await _refresh();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '已清理 $removed 个缓存文件（$before → $_label）',
          style: DsTypography.small,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _ActionRow(
      colors: widget.colors,
      icon: Icons.cleaning_services_outlined,
      title: '清理媒体缓存',
      subtitle: '当前占用 $_label，清空后按需重取',
      onTap: _clear,
    );
  }
}
