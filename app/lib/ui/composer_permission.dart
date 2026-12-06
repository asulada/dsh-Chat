// 权限档位 chip：拉清单 → 底部弹层选档 → 需要时二次确认 → 调 setPermission。
// 从 composer.dart 拆出（宪法 §7 单文件 ≤500 行）；同为 composer.dart 的 part，
// 同库 part 可访问 ComposerState 私有成员，所以用 extension 承载。
part of 'composer.dart';

/// 权限档位与选图——两项都是输入条上的次级交互，放一起便于守 §7 行数。
extension _ComposerPermission on ComposerState {
  /// 「+」圆钮：弹附件面板（2026-11-22，对齐 dsh-Go `plus_panel.dart`）。
  /// 面板里选「相册」再走回 [_pickImages]（可多选）、「文件」走 `@` 提及插入。
  Future<void> _openPlusPanel() async {
    final action = await showPlusPanel(
      context,
      colors: c,
      sessionId: widget.sessionId,
      permissionLabel: () => _plusPermissionValue,
      onPickPermission: _pickPermission,
      onPlanChanged: _setPlanMode,
      modelLabel: widget.modelLabel ?? '默认',
      presetLabel: widget.presetLabel,
      onPickModel: widget.onPickModel == null
          ? null
          : () async {
              widget.onPickModel!();
            },
      onPickPreset: widget.onPickPreset == null
          ? null
          : () async {
              widget.onPickPreset!();
            },
      planOn: widget.pendingPlan ?? false,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case PlusAction.album:
        await _pickImages();
      case PlusAction.files:
        _focus.requestFocus();
        insertAtMention(_controller, _onChanged);
    }
  }

  /// 面板「权限」行的取值：还没取到当前档位时写「默认」（否则读成「权限 权限」）。
  /// 没有会话时显示的是「待应用」的那一档（草稿），不是上一个会话的。
  String get _plusPermissionValue {
    if ((widget.sessionId ?? '').isEmpty) {
      final pending = widget.pendingPermissionLabel;
      if (pending != null && pending.isNotEmpty) return pending;
      return '默认';
    }
    return (widget.currentPermission ?? '').isEmpty ? '默认' : _permissionLabel;
  }

  /// 面板「计划模式」开关：命令走 `ChatState.runCommand`（`/plan` / `/plan off`，
  /// 与 dsh-Go `plus_panel.dart:285` 同一对内核命令，桥不拦截、整行透传）。
  ///
  /// 本仓 ChatState 还没折叠 `plan/mode` 投影（只有 `currentPermission`），读不回
  /// 服务端当前档位，所以开关的界面口径记在面板侧（plus_panel.dart 的
  /// `_planMemoValue`）：真实结果以命令卡（✓/✗）为准。
  ///
  /// 还没有会话时 `/plan` 发不出去（命令帧要会话号）：这时把选择交给上层存进
  /// 草稿，建会话后由 `applyChatSetup` 补发一次（问题1：新建会话时模式也要
  /// 能选）。
  void _setPlanMode(bool on) {
    if ((widget.sessionId ?? '').isEmpty) {
      final onPending = widget.onPendingPlan;
      if (onPending == null) return;
      onPending(on);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(on ? '已开启计划模式，创建会话后生效' : '已关闭计划模式，创建会话后生效')),
      );
      return;
    }
    widget.onCommand(on ? '/plan' : '/plan off');
  }

  /// 相册选图（2026-12-05 起支持多选：系统选择器一次可以勾多张）。
  ///
  /// 逐张走既有预处理（原生侧已按字节定类型并转码 → [resolvePickedImage] 复核 →
  /// [pickComposerImage] 读字节存 base64），单张失败只跳过这一张：
  /// - 去重按字节内容判（[sameComposerImage]，真机反馈 2026-11-30「能重复添加
  ///   相同文件」），同一张图在同一批里勾两次也只留一条；
  /// - 条数上限 [_maxImages] 由剩余空位算出来传给原生，多勾的由客户端截住，
  ///   并给一句说明——静默少图比报错更难查。
  Future<void> _pickImages() async {
    final remaining = ComposerState._maxImages - _pendingImages.length;
    if (remaining <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('一条消息最多带 ${ComposerState._maxImages} 张图片')),
      );
      return;
    }
    final picked = await DshPlatform.pickImages(limit: remaining);
    if (picked == null || picked.isEmpty || !mounted) return;

    final added = <_PendingImage>[];
    final notes = <String>[];
    for (final p in picked) {
      final error = p['error'];
      if (error != null && error.isNotEmpty) {
        notes.add(error);
        continue;
      }
      final resolved = await resolvePickedImage(p);
      if (resolved.error != null) {
        notes.add(resolved.error!);
        continue;
      }
      if (_pendingImages.length + added.length >= ComposerState._maxImages) {
        notes.add('一条消息最多带 ${ComposerState._maxImages} 张图片');
        break;
      }
      final img = await pickComposerImage(p, resolved.mediaType!);
      if (img == null) {
        notes.add('读不到「${p['name'] ?? '这张图'}」的字节');
        continue;
      }
      if (_pendingImages.any((e) => sameComposerImage(e, img)) ||
          added.any((e) => sameComposerImage(e, img))) {
        notes.add('「${img.name}」已经在待发送列表里了');
        continue;
      }
      added.add(img);
    }
    if (!mounted) return;
    if (added.isNotEmpty) {
      _refresh(() {
        _pendingImages.addAll(added);
        _syncImageDraft();
      });
    }
    if (notes.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            notes.length == 1
                ? notes.first
                : '${notes.first}（另有 ${notes.length - 1} 张未加入）',
          ),
        ),
      );
    }
  }

  /// 拉取权限档位清单并弹出选择菜单（服务端是权威；失败给明确提示）。
  Future<void> _pickPermission() async {
    final gw = widget.gateway;
    if (gw == null || _loadingOptions) return;
    _refresh(() => _loadingOptions = true);
    List<PermissionOption> options;
    try {
      final raw = await gw.permissionOptionsRaw();
      options = parsePermissionCatalog(raw).switchable;
    } on RequestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('权限档位获取失败：${e.message}')));
      }
      return;
    } finally {
      if (mounted) _refresh(() => _loadingOptions = false);
    }
    if (!mounted || options.isEmpty) return;
    final selected = await showModalBottomSheet<PermissionOption>(
      context: context,
      constraints: modalSheetConstraints(context),
      backgroundColor: c.bgLayer1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(DsSpacing.settingsCardRadius),
        ),
      ),
      builder: (context) => _PermissionSheet(
        colors: c,
        options: options,
        current: widget.currentPermission,
      ),
    );
    if (selected == null || !mounted) return;
    final sid = widget.sessionId;
    if (sid == null || sid.isEmpty) {
      // 还没有会话：会话维度才有 permission 帧（bridge ws-commands.ts），
      // 所以先把选中的档位交给上层存成草稿，建会话后补应用
      // （问题1：新建会话时权限也要能选）。
      final onPending = widget.onPendingPermission;
      if (onPending != null) {
        onPending(selected);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已选择「${selected.label}」，创建会话后生效')),
        );
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('请先打开一个会话再切换权限档位')));
      }
      return;
    }
    if (selected.needsConfirm) {
      final ok = await confirmFullPermission(context, c);
      if (ok != true || !mounted) return;
    }
    try {
      await widget.gateway!.setPermission(sid, selected.value);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('权限已切换为「${selected.label}」')));
      }
    } on RequestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('切换失败：${e.message}')));
      }
    }
  }
}

/// 权限档位选择底部弹层（真机反馈 2026-11-04 第 4 项）。
/// 服务端是权威：options 里没有的档位不出现；当前档位打勾。
class _PermissionSheet extends StatelessWidget {
  const _PermissionSheet({
    required this.colors,
    required this.options,
    required this.current,
  });

  final DsColors colors;
  final List<PermissionOption> options;

  /// 当前档位 value（可空=尚未设置，无一打勾）。
  final String? current;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(DsSpacing.settingsCardPadH),
            child: Text(
              '会话权限档位',
              style: DsTypography.baseStrong.copyWith(
                color: colors.labelPrimary,
              ),
            ),
          ),
          for (final o in options)
            ListTile(
              leading: Icon(
                o.value == current ? Icons.check_circle : Icons.circle_outlined,
                size: 20,
                color: o.value == current ? colors.brand : colors.labelTertiary,
              ),
              title: Text(
                o.label,
                style: DsTypography.base.copyWith(color: colors.labelPrimary),
              ),
              subtitle: o.descriptionLabel == null
                  ? null
                  : Text(
                      o.descriptionLabel!,
                      style: DsTypography.small.copyWith(
                        color: colors.labelTertiary,
                      ),
                    ),
              onTap: () => Navigator.pop(context, o),
            ),
          const SizedBox(height: DsSpacing.settingsCardPadV),
        ],
      ),
    );
  }
}
