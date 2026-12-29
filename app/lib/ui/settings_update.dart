/// 检查新版本行（真机反馈 2026-11-04 第 9 项）。
/// 从 settings_sections.dart 拆出（宪法 §7 单文件 ≤500 行）；
/// part of settings_page.dart，共享 _appVersion/_Section/_ActionRow 私有成员。
part of 'settings_page.dart';

class _UpdateCheckRow extends StatefulWidget {
  const _UpdateCheckRow({required this.colors});

  final DsColors colors;

  @override
  State<_UpdateCheckRow> createState() => _UpdateCheckRowState();
}

class _UpdateCheckRowState extends State<_UpdateCheckRow> {
  bool _checking = false;
  String? _result; // 展示在 subtitle 的结果行
  ReleaseInfo? _latest; // 最近一次检查拿到的远端发布信息（有新版时用于下载）
  List<String> _changes = const []; // 「本次更新」变更清单（取不到就是空）
  String? _version; // 本机版本（运行时读构建注入，与「关于」页同源）
  Timer? _silentTimer; // 静默检查延迟；dispose 时取消（测试断言无 pending timer）

  @override
  void initState() {
    super.initState();
    _loadVersion();
    // 静默检查一次：只在「有新版」时打扰（应用打开后 1.5s）。
    _silentTimer = Timer(const Duration(milliseconds: 1500), _silentCheck);
  }

  Future<void> _loadVersion() async {
    final v = await DshPlatform.appVersion();
    if (mounted && v != null) setState(() => _version = v);
  }

  @override
  void dispose() {
    _silentTimer?.cancel();
    super.dispose();
  }

  Future<void> _silentCheck() async {
    if (!mounted || _checking) return;
    final cur = _version;
    if (cur == null || cur.isEmpty) return; // 版本没读到，不比较也不打扰
    final rel = await _fetchQuiet();
    if (!mounted || rel == null) return;
    if (isNewerThan(rel.tag, cur)) {
      final changes = await fetchReleaseChanges(rel.tag);
      if (!mounted) return;
      setState(() {
        _result = '发现新版本 ${rel.tag}';
        _changes = changes;
      });
    }
  }

  /// 拉最新发布信息；失败回 null（静默检查不打扰）。
  Future<ReleaseInfo?> _fetchQuiet() async {
    try {
      return await fetchLatestRelease(proxy: appSettings.updateProxyInUse);
    } on Exception {
      return null;
    }
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _result = null;
      _latest = null;
      _changes = const [];
    });
    try {
      final issue = proxyIssue(appSettings.updateProxyInUse);
      if (issue != null) {
        setState(() => _result = issue);
        return;
      }
      final rel = await fetchLatestRelease(proxy: appSettings.updateProxyInUse);
      if (!mounted) return;
      final cur = _version;
      if (cur == null || cur.isEmpty) {
        setState(() => _result = '本机版本读取失败，无法比较');
      } else if (isNewerThan(rel.tag, cur)) {
        final changes = await fetchReleaseChanges(rel.tag);
        if (!mounted) return;
        setState(() {
          _latest = rel;
          _changes = changes;
          _result = '发现新版本 ${rel.tag}，点此下载';
        });
        // 不 await：等的是用户关掉弹窗 + 整个下载过程，若在这里等，`_checking`
        // 一直是 true，行上会一直挂着「正在检查…」，下载进度也顶不出来
        // （2026-12-03 用户反馈「点了下载，还在显示正在检查更新」）。
        unawaited(_showChangesDialog(rel, changes));
      } else {
        setState(() => _result = '已是最新版本（远端 ${rel.tag}）');
      }
    } on Exception {
      if (!mounted) return;
      final proxy = appSettings.updateProxyInUse;
      setState(
        () => _result = proxy.isEmpty
            ? '检查失败：连不上 GitHub（网络或代理）'
            : '检查失败：经代理 $proxy 连不上 GitHub',
      );
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// 弹出「本次更新」变更清单：有新版时附「下载更新」按钮。
  Future<void> _showChangesDialog(ReleaseInfo rel, List<String> changes) async {
    final c = widget.colors;
    final download = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: c.settingsSurface,
        title: Text(
          '发现新版本 ${rel.tag}',
          style: DsTypography.h4.copyWith(color: c.labelPrimary),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (changes.isEmpty)
                Text(
                  '本次更新的明细暂未取到，可在仓库提交记录里查看。',
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                )
              else
                ReleaseChangesSection(colors: c, changes: changes),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              '稍后',
              style: DsTypography.small.copyWith(color: c.labelSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              '下载更新',
              style: DsTypography.smallStrong.copyWith(color: c.brand),
            ),
          ),
        ],
      ),
    );
    if (download != true) return;
    if (!mounted) return;
    await _download(rel);
  }

  /// 下载新版 APK（App 内下载）+ 进度 + 完成自动拉起安装。
  ///
  /// 2026-12-02：从系统 `DownloadManager` 换成 Dart 侧下载（bridge/apk_download.dart）。
  /// 原因：DownloadManager 跟着系统代理走、但没有 per-request 代理 API，App 内
  /// 配了代理也下不动，于是「检查更新通了、下载依旧卡死」。现在两处共用设置里
  /// 那一个代理（appSettings.updateProxy）。
  ///
  /// 2026-11-25 三端口径：只有 Android 能自更新。鸿蒙（应用市场审核制）
  /// 与 iOS（App Store）只能提示用户去对应商店升级 —— 在这里明确说清，
  /// 不做「点了没反应」的黑洞。
  Future<void> _download(ReleaseInfo rel) async {
    if (!DshPlatform.supportsInAppUpdate) {
      setState(
        () => _result = '请到${DshPlatform.updateStoreName}搜索「DSH Chat」升级',
      );
      return;
    }
    final issue = proxyIssue(appSettings.updateProxyInUse);
    if (issue != null) {
      setState(() => _result = issue);
      return;
    }
    setState(() => _result = '下载中… 0%');
    try {
      final apk = await downloadApkTo(
        url: rel.apkUrl,
        fileName: rel.apkName,
        proxy: appSettings.updateProxyInUse,
        expectedBytes: rel.size,
        onProgress: (got, total) {
          if (!mounted) return;
          setState(() {
            _result = total != null && total > 0
                ? '下载中… ${got * 100 ~/ total}%'
                : '下载中… ${got ~/ 1024}KB';
          });
        },
      );
      if (!mounted) return;
      final launched = await DshPlatform.installApkFile(apk.file.path);
      if (!mounted) return;
      setState(() {
        _result = launched
            ? '下载完成，已拉起安装'
            : '下载完成：${rel.apkName}（${apk.bytes ~/ 1024}KB），未找到安装器';
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _result = '下载失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final result = _result;
    final hasNew = result != null && result.startsWith('发现新版本');
    final latest = _latest;
    // 鸿蒙/iOS 不能自更新：标题不写「点此下载」（点了也只能提示去商店）。
    final canDownload = DshPlatform.supportsInAppUpdate;
    final title = hasNew
        ? (canDownload ? result : '$result（请到${DshPlatform.updateStoreName}升级）')
        : '检查更新';
    return _ActionRow(
      colors: c,
      icon: _checking
          ? Icons.hourglass_empty
          : hasNew
          ? Icons.system_update_alt
          : Icons.update_outlined,
      title: title,
      subtitle: _checking
          ? '正在检查（GitHub）…'
          : result ?? '当前 ${_version ?? '…'} · 从本仓 GitHub Release 查更新',
      onTap: _checking
          ? () {}
          : hasNew && latest != null
          ? () => _showChangesDialog(latest, _changes)
          : _check,
    );
  }
}

// ---------- 更新代理 ----------

/// 更新检查与 APK 下载走哪个代理（2026-12-02）。
///
/// 为什么需要这一项：Dart 的 `HttpClient` 默认直连，既不读 Android 的
/// Wi-Fi 代理，也不读 `http_proxy` 环境变量——手机开了代理，App 内照样连不上。
class _UpdateProxyRow extends StatelessWidget {
  const _UpdateProxyRow({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return ListenableBuilder(
      listenable: appSettings,
      builder: (context, _) {
        final on = appSettings.updateProxyEnabled;
        final saved = appSettings.updateProxy;
        final issue = proxyIssue(saved);
        return InkWell(
          onTap: () => _edit(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpacing.settingsCardPadH,
              vertical: DsSpacing.settingsCardPadV,
            ),
            child: Row(
              children: [
                Icon(Icons.route_outlined, size: 20, color: c.brand),
                const SizedBox(width: DsSpacing.settingsIconGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '更新走代理',
                        style: DsTypography.base.copyWith(
                          color: c.labelPrimary,
                        ),
                      ),
                      Text(
                        _summary(on: on, saved: saved, issue: issue),
                        style: DsTypography.small.copyWith(
                          color: issue != null ? c.danger : c.labelTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(value: on, onChanged: (v) => _toggle(context, v)),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 一行说明：关着的时候说清「现在是直连」，别让用户以为填了就在走代理。
  String _summary({required bool on, required String saved, String? issue}) {
    if (!on) {
      return saved.isEmpty ? '关闭 · 检查更新与下载直连' : '关闭 · 已填 $saved';
    }
    return issue ?? proxySummary(saved);
  }

  /// 开开关时地址必须可用：没填或填了 socks 就先弹编辑框，填好再开。
  Future<void> _toggle(BuildContext context, bool on) async {
    if (!on) {
      appSettings.setUpdateProxyEnabled(false);
      return;
    }
    final saved = appSettings.updateProxy.trim();
    if (saved.isEmpty || proxyIssue(saved) != null) {
      await _edit(context);
      final now = appSettings.updateProxy.trim();
      if (now.isEmpty || proxyIssue(now) != null) return;
    }
    appSettings.setUpdateProxyEnabled(true);
  }

  Future<void> _edit(BuildContext context) async {
    final saved = appSettings.updateProxy;
    var scheme = saved.startsWith('socks5://') ? 'socks5://' : 'http://';
    final controller = TextEditingController(
      text: saved.replaceFirst(RegExp(r'^(https?|socks5)://'), ''),
    );
    final picked = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setLocal) => AlertDialog(
          title: Text(
            '更新走代理',
            style: DsTypography.h4.copyWith(color: colors.labelPrimary),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '检查更新与下载 APK 都走这里；留空即直连。'
                'Dart 的 HTTP 客户端不读手机系统代理，所以只能在这里配。',
                style: DsTypography.caption.copyWith(
                  color: colors.labelTertiary,
                ),
              ),
              if (scheme.startsWith('socks'))
                Padding(
                  padding: const EdgeInsets.only(top: DsSpacing.composerKeyGap),
                  child: Text(
                    'dart:io 只支持 http 代理：请填代理软件的 HTTP 端口（Clash 常见 7890）。',
                    style: DsTypography.caption.copyWith(color: colors.danger),
                  ),
                ),
              const SizedBox(height: DsSpacing.composerKeyGap),
              Row(
                children: [
                  DropdownButton<String>(
                    value: scheme,
                    items: const [
                      DropdownMenuItem(
                        value: 'http://',
                        child: Text('http://'),
                      ),
                      DropdownMenuItem(
                        value: 'socks5://',
                        child: Text('socks5://'),
                      ),
                    ],
                    onChanged: (v) => setLocal(() => scheme = v ?? scheme),
                  ),
                  const SizedBox(width: DsSpacing.settingsIconGap),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      decoration: const InputDecoration(
                        hintText: '127.0.0.1:7890',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: Text(
                '取消',
                style: DsTypography.small.copyWith(color: colors.labelPrimary),
              ),
            ),
            TextButton(
              onPressed: () {
                final host = controller.text.trim();
                Navigator.of(dialog).pop(host.isEmpty ? '' : '$scheme$host');
              },
              child: Text(
                '保存',
                style: DsTypography.smallStrong.copyWith(color: colors.brand),
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null) appSettings.setUpdateProxy(picked);
  }
}

// ---------- 断开连接 ----------

class _DisconnectSection extends StatelessWidget {
  const _DisconnectSection({required this.colors, required this.onDisconnect});

  final DsColors colors;
  final Future<void> Function() onDisconnect;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Padding(
      padding: const EdgeInsets.only(
        top: DsSpacing.settingsSectionGap,
        bottom: DsSpacing.settingsSectionGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton(
            onPressed: () => _confirm(context),
            style: OutlinedButton.styleFrom(
              foregroundColor: c.danger,
              side: BorderSide(color: c.danger),
              minimumSize: const Size.fromHeight(50),
              shape: const StadiumBorder(),
            ),
            child: Text(
              '断开连接',
              style: DsTypography.baseStrong.copyWith(color: c.danger),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '将断开当前连接、清除本机配对并回到连接页；下次启动需重新输入配对码。',
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Future<void> _confirm(BuildContext context) async {
    final c = colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: c.settingsSurface,
        title: Text(
          '断开连接？',
          style: DsTypography.h4.copyWith(color: c.labelPrimary),
        ),
        content: Text(
          '本机配对信息会被清除，需要重新输入配对码才能再次连接。',
          style: DsTypography.small.copyWith(color: c.labelSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              '取消',
              style: DsTypography.small.copyWith(color: c.labelPrimary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              '断开',
              style: DsTypography.smallStrong.copyWith(color: c.danger),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await onDisconnect();
    if (context.mounted) Navigator.of(context).pop();
  }
}
