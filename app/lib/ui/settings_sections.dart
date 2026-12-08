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
      title: '连接',
      children: [
        if (gw == null)
          _InfoRow(
            colors: c,
            icon: Icons.cloud_off_outlined,
            title: '未连接',
            subtitle: '配对后此处显示设备与授权信息',
          )
        else ...[
          StreamBuilder<GatewayState>(
            stream: gw.state,
            initialData: gw.currentState,
            builder: (context, snap) => _InfoRow(
              colors: c,
              icon: Icons.cloud_done_outlined,
              title: _stateLabel(snap.data ?? gw.currentState),
              subtitle: base.isEmpty ? 'bridge 地址未知' : base,
            ),
          ),
          if (base.startsWith('http://'))
            _WarningBanner(
              colors: c,
              text: '当前为 HTTP 明文连接，仅在可信局域网内使用。',
            ),
          _InfoRow(
            colors: c,
            icon: Icons.phone_android_outlined,
            title: deviceName.isEmpty ? 'DSH Bridge' : deviceName,
            subtitle: deviceId.isEmpty ? '设备 ID 未提供' : deviceId,
          ),
          _BridgeVersionRow(colors: c, baseUrl: base),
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
              '服务端的命名空间、模型、插件与 provider 设置走 REST '
              '/api/v1/settings/*，写入需要 settings.write 授权（设备默认不含）。'
              '本版本只提供上方本地偏好，不摆无法生效的开关。',
              style: DsTypography.caption.copyWith(color: c.labelTertiary),
            ),
          ),
        ],
      ],
    );
  }

  static String _deviceName(Map<String, dynamic>? device) =>
      _asString(device?['name']);

  static String _asString(Object? value) =>
      value is String ? value.trim() : '';

  static List<String> _scopes(Map<String, dynamic>? device) {
    final raw = device?['scopes'];
    if (raw is List) {
      return List<String>.unmodifiable(raw.map((e) => e.toString()));
    }
    return const <String>[];
  }

  static String _stateLabel(GatewayState s) => switch (s) {
        GatewayState.idle => '未连接',
        GatewayState.connecting => '连接中',
        GatewayState.ready => '已连接',
        GatewayState.closed => '已断开',
        GatewayState.authFailed => '鉴权失败',
      };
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
      title: '外观',
      children: [
        _SegmentedRow<AppThemeMode>(
          colors: c,
          label: '界面风格',
          values: AppThemeMode.values,
          selected: appSettings.themeMode,
          labels: const {
            AppThemeMode.system: '跟随系统',
            AppThemeMode.light: '浅色',
            AppThemeMode.dark: '深色',
          },
          onChanged: appSettings.setThemeMode,
        ),
        _SwitchRow(
          colors: c,
          title: '字号跟随系统',
          description: '开启后使用系统无障碍字号，忽略下方应用内缩放。',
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
                      '应用内字号缩放',
                      style: DsTypography.base.copyWith(
                        color: c.labelPrimary,
                      ),
                    ),
                  ),
                  Text(
                    '${appSettings.fontScale.toStringAsFixed(1)}×',
                    style: DsTypography.smallStrong.copyWith(
                      color: c.brand,
                    ),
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
                '在系统字号基础上相乘（不覆盖无障碍设置），范围 0.8×–1.5×。',
                style: DsTypography.caption.copyWith(
                  color: c.labelTertiary,
                ),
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
  const _GeneralSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final detail = appSettings.workStepsDetail;
    return _Section(
      colors: c,
      title: '通用',
      children: [
        _SegmentedRow<WorkStepsDetail>(
          colors: c,
          label: '工作步骤展示',
          description: '选择希望看到多少工具调用细节',
          values: WorkStepsDetail.values,
          selected: detail,
          labels: const {
            WorkStepsDetail.concise: '简洁',
            WorkStepsDetail.standard: '标准',
            WorkStepsDetail.detailed: '详细',
            WorkStepsDetail.verbose: '完全展开',
          },
          onChanged: appSettings.setWorkStepsDetail,
        ),
        _SegmentedRow<CollapseTiming>(
          colors: c,
          label: '工作步骤收起时机',
          description: '选择何时自动收起工作步骤',
          values: CollapseTiming.values,
          selected: appSettings.collapseTiming,
          labels: const {
            CollapseTiming.completion: '回答结束后',
            CollapseTiming.nextInput: '下次有新消息时',
          },
          onChanged: appSettings.setCollapseTiming,
        ),
        // verbose 从不折叠，「收起后显示的回复」只对可折叠档位有意义。
        if (detail != WorkStepsDetail.verbose)
          _SegmentedRow<FoldedReplies>(
            colors: c,
            label: '收起后显示的回复',
            description: '工作步骤收起后，保留哪些助手回复',
            values: FoldedReplies.values,
            selected: appSettings.foldedReplies,
            labels: const {
              FoldedReplies.all: '全部回复',
              FoldedReplies.finalOnly: '仅最终回答',
            },
            onChanged: appSettings.setFoldedReplies,
          ),
        _SwitchRow(
          colors: c,
          title: '显示代码工作视图',
          description: '开启后，显示轨迹、本轮代码差异，可选择完整的 Agent 预设切换',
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
          title: '缓存图片到本地',
          description: '正文里的工作区图片按路径+版本存到应用私有目录，第二次查看不再联网',
          value: appSettings.assetDiskCache,
          onChanged: appSettings.setAssetDiskCache,
        ),
        _CacheClearRow(colors: c),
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
      title: '发送',
      children: [
        _SegmentedRow<BusySendMode>(
          colors: c,
          label: '繁忙时发送模式',
          values: BusySendMode.values,
          selected: appSettings.busySendMode,
          labels: const {
            BusySendMode.queue: '排队',
            BusySendMode.steer: '插话',
          },
          onChanged: appSettings.setBusySendMode,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsCardPadH,
            vertical: DsSpacing.settingsCardPadV,
          ),
          child: Text(
            '运行中再发消息时：排队 = 当前回合结束后处理（message.mode=queue）；'
            '插话 = 立即打断当前回合（message.mode=steer）。',
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
        ),
      ],
    );
  }
}

// ---------- 诊断 ----------

class _DiagnosticsSection extends StatelessWidget {
  const _DiagnosticsSection({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return _Section(
      colors: c,
      title: '诊断',
      children: [
        _SwitchRow(
          colors: c,
          title: '记录诊断日志',
          description: '写入应用私有目录 dsh.log，关闭后不再追加。',
          value: appSettings.diagLog,
          onChanged: appSettings.setDiagLog,
        ),
        _ActionRow(
          colors: c,
          icon: Icons.description_outlined,
          title: '读取诊断日志',
          subtitle: '复制最近 200 KB 到剪贴板（当前 ${DshLog.sizeLabel()}）',
          onTap: () => _copyLog(context),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.ios_share,
          title: '分享日志文件',
          subtitle: '整份 ${DshLog.sizeLabel()}，走系统分享（剪贴板装不下整份）',
          onTap: () => _shareLog(context),
        ),
        _ActionRow(
          colors: c,
          icon: Icons.delete_sweep_outlined,
          title: '清理诊断日志',
          subtitle: '清空 dsh.log（当前 ${DshLog.sizeLabel()}），清空后不可恢复',
          onTap: () => _clearLog(context),
        ),
      ],
    );
  }

  /// 清空日志：先问一句再动手 —— 清掉的是正要发给开发者看的现场，
  /// 误触的代价（复现一遍）比多一次确认高（2026-12-07 用户要求加这个功能）。
  Future<void> _clearLog(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final before = DshLog.sizeLabel();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清理诊断日志？'),
        content: Text(
          '当前 $before，清空后无法恢复。建议先用「分享日志文件」留一份。',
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
    final done = DshLog.clear();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          done
              ? '诊断日志已清空（$before → ${DshLog.sizeLabel()}）'
              : '清空失败：日志文件不可写',
          style: DsTypography.small,
        ),
      ),
    );
  }

  /// 剪贴板只能放一段：Android 的 ClipData 走 binder，整份 2 MB 级别会被
  /// 系统截断（2026-12-04 真机反馈「读取诊断日志不全」）。这里只复制尾部，
  /// 而且**写完立刻读回来对账**——各家 ROM 的上限差别很大（ColorOS 实测几十行），
  /// 悄悄截断比失败更害人。
  Future<void> _copyLog(BuildContext context) async {
    final text = DshLog.tailText();
    final messenger = ScaffoldMessenger.of(context);
    if (text.isEmpty) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('暂无诊断日志', style: DsTypography.small),
        ),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    String got = '';
    try {
      got = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } catch (_) {
      // 读不回来（部分平台只写不读）就当没截断，别把正常复制说成失败。
    }
    final back = got;
    final kept = back.length < text.length ? back : text;
    final lines = '\n'.allMatches(kept).length + 1;
    final truncated = back.isNotEmpty && back.length < text.length;
    if (truncated) DshLog.w('diag copy truncated kept=$lines lines');
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          truncated
              ? '这台设备只收下前 $lines 行（剪贴板限制），整份 ${DshLog.sizeLabel()} 请用「分享日志文件」'
              : '已复制最近一段（整份 ${DshLog.sizeLabel()}），要全文请用「分享日志文件」',
          style: DsTypography.small,
        ),
      ),
    );
  }

  /// 整份日志写进系统分享面板：接收方拿到的是文件本体，不受剪贴板容量限制。
  /// 平台没有文件分享通道（鸿蒙目前回 false）时回退到复制尾部。
  Future<void> _shareLog(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final bytes = DshLog.bytes();
    if (bytes.isEmpty) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('暂无诊断日志', style: DsTypography.small),
        ),
      );
      return;
    }
    final ok = await DshPlatform.shareFile(
      name: _logShareName(),
      bytes: bytes,
      mime: 'text/plain',
    );
    if (ok) return;
    DshLog.w('diag share file failed name=${_logShareName()} bytes=${bytes.length}');
    final tail = DshLog.tailText();
    if (tail.isNotEmpty) await Clipboard.setData(ClipboardData(text: tail));
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tail.isEmpty ? '分享没打开，暂无可复制的日志' : '分享没打开，已改为复制最近的一段',
          style: DsTypography.small,
        ),
      ),
    );
  }

  /// `dsh-20261204-1705.log`：文件名带分钟，分享出去多份也分得清。
  String _logShareName() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'dsh-${n.year}${two(n.month)}${two(n.day)}'
        '-${two(n.hour)}${two(n.minute)}.log';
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
      title: '关于',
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
          title: '版本 ${_version ?? '…'}',
          subtitle: '自动读取构建注入的 app/pubspec.yaml version',
        ),
        _UpdateCheckRow(colors: c),
        _UpdateProxyRow(colors: c),
        _InfoRow(
          colors: c,
          icon: Icons.cable_outlined,
          title: '$_subprotocol · protocol $_helloProtocol',
          subtitle: '握手常量锚点在 bridge/gateway.dart',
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
        title: const Text('清理图片缓存？'),
        content: Text(
          '当前 $before，清空后图片会重新联网取一次（不影响宿主机上的文件）。',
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
      title: '清理图片缓存',
      subtitle: '当前占用 $_label，清空后按需重取',
      onTap: _clear,
    );
  }
}
