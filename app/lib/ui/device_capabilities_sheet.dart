/// 「手机能力」设置面板（device-tools 的 UI 面）。
///
/// 数据与动作全部走 [DeviceToolsBinder]：模块是否可用、权限状态来自原生
/// `describe`；拨开关 → 申请权限 → 带 `permissionChanges` 重新登记。
///
/// 入口由调用方决定（建议挂在设置/更多菜单里）：
/// ```dart
/// showDeviceCapabilitiesSheet(context, binder: deviceToolsBinder);
/// ```
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/device_tools.dart';
import '../bridge/device_tools_binder.dart';
import '../bridge/device_tools_native.dart';
import '../design/tokens.dart';
import 'window_class.dart';

/// 模块的人话名称（登记用的 id 在 [DeviceToolModule.wire]）。
const Map<DeviceToolModule, String> _moduleLabels = <DeviceToolModule, String>{
  DeviceToolModule.calendar: '日历',
  DeviceToolModule.reminders: '提醒事项',
  DeviceToolModule.location: '位置',
  DeviceToolModule.photos: '照片',
  DeviceToolModule.music: '音乐',
  DeviceToolModule.health: '健康',
  DeviceToolModule.alarms: '闹钟',
};

/// 面板里每个模块的一句话说明。
const Map<DeviceToolModule, String> _moduleHints = <DeviceToolModule, String>{
  DeviceToolModule.calendar: '读取与创建日程',
  DeviceToolModule.reminders: '读取与新建提醒事项',
  DeviceToolModule.location: '读取当前位置、地图检索与路线',
  DeviceToolModule.photos: '从相册选一张照片给对话',
  DeviceToolModule.music: '控制本机音乐播放',
  DeviceToolModule.health: '读取步数、睡眠等健康摘要',
  DeviceToolModule.alarms: '创建与取消系统闹钟',
};

/// 弹出「手机能力」面板。
void showDeviceCapabilitiesSheet(
  BuildContext context, {
  required DeviceToolsBinder binder,
}) {
  final colors = DsColors(Theme.of(context).brightness == Brightness.dark);
  unawaited(binder.refreshDescription());
  showModalBottomSheet<void>(
    context: context,
    constraints: modalSheetConstraints(context),
    backgroundColor: colors.bgLayer1,
    isScrollControlled: true,
    builder: (context) =>
        DeviceCapabilitiesSheet(binder: binder, colors: colors),
  );
}

/// 面板本体（StatefulWidget：记录每行「正在申请权限」与提示语）。
class DeviceCapabilitiesSheet extends StatefulWidget {
  const DeviceCapabilitiesSheet({
    super.key,
    required this.binder,
    required this.colors,
  });

  final DeviceToolsBinder binder;
  final DsColors colors;

  @override
  State<DeviceCapabilitiesSheet> createState() =>
      _DeviceCapabilitiesSheetState();
}

class _DeviceCapabilitiesSheetState extends State<DeviceCapabilitiesSheet> {
  final Set<String> _busy = <String>{};
  String? _notice;

  @override
  void initState() {
    super.initState();
    // 未连接时也要能显示模块状态（describe 不依赖桥）。
    unawaited(widget.binder.ensureDescription());
  }

  Future<void> _toggle(DeviceToolModule module, bool value) async {
    if (_busy.contains(module.wire)) return;
    setState(() {
      _busy.add(module.wire);
      _notice = null;
    });
    final ok = await widget.binder.setModuleEnabled(module, value);
    if (!mounted) return;
    setState(() {
      _busy.remove(module.wire);
      if (!ok && value) {
        _notice = '未获得「${_moduleLabels[module]}」权限，开关保持关闭';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AnimatedBuilder(
      animation: widget.binder,
      builder: (context, _) {
        final binder = widget.binder;
        final desc = binder.description;
        return SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpacing.screenPad,
                DsSpacing.blockGap,
                DsSpacing.screenPad,
                DsSpacing.blockGap,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '手机能力',
                    style: DsTypography.h4.copyWith(color: c.labelPrimary),
                  ),
                  const SizedBox(height: DsSpacing.liGap),
                  Text(
                    '这些能力只在你手机上执行，桥只转发调用；'
                    '工具结果会回到当前对话，除此之外不会上传其它数据。',
                    style: DsTypography.small.copyWith(color: c.labelSecondary),
                  ),
                  if (!binder.isConnected) ...[
                    const SizedBox(height: DsSpacing.blockGap),
                    _Banner(colors: c, text: '当前未连接桥。开关改动会保存在本机，连接后自动重新登记。'),
                  ],
                  const SizedBox(height: DsSpacing.blockGap),
                  if (desc == null)
                    Text(
                      '正在读取本机能力…',
                      style: DsTypography.small.copyWith(
                        color: c.labelTertiary,
                      ),
                    )
                  else if (!desc.supported)
                    _UnsupportedCard(colors: c)
                  else
                    for (final module in DeviceToolModule.values)
                      _ModuleRow(
                        key: ValueKey<String>(module.wire),
                        module: module,
                        moduleState: desc.module(module.wire),
                        enabled: binder.isModuleEnabled(module),
                        busy: _busy.contains(module.wire),
                        colors: c,
                        onToggle: (value) => _toggle(module, value),
                      ),
                  if (_notice != null) ...[
                    const SizedBox(height: DsSpacing.blockGap),
                    Text(
                      _notice!,
                      style: DsTypography.small.copyWith(color: c.danger),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 一行模块：名称 + 说明 + 权限状态 + 开关。
class _ModuleRow extends StatelessWidget {
  const _ModuleRow({
    super.key,
    required this.module,
    required this.moduleState,
    required this.enabled,
    required this.busy,
    required this.colors,
    required this.onToggle,
  });

  final DeviceToolModule module;
  final DeviceNativeModule moduleState;
  final bool enabled;
  final bool busy;
  final DsColors colors;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final available = moduleState.available;
    final canToggle = available && !busy;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.borderL1)),
      ),
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.liGap),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      _moduleLabels[module] ?? module.wire,
                      style: DsTypography.smallStrong.copyWith(
                        color: c.labelPrimary,
                      ),
                    ),
                    if (!available) ...[
                      const SizedBox(width: DsSpacing.chipPadH),
                      _Chip(text: '不支持', colors: c),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  _moduleHints[module] ?? '',
                  style: DsTypography.caption.copyWith(color: c.labelTertiary),
                ),
                const SizedBox(height: 2),
                Text(
                  _statusText(moduleState),
                  style: DsTypography.caption.copyWith(
                    color: available ? c.labelSecondary : c.labelTertiary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: DsSpacing.chipPadH),
          Switch(
            value: enabled && available,
            onChanged: canToggle ? onToggle : null,
            activeTrackColor: c.brand,
          ),
        ],
      ),
    );
  }

  String _statusText(DeviceNativeModule mod) {
    if (!mod.available) return '本机不支持该能力';
    if (mod.granted) return '已授权';
    if (mod.denied) return '权限已拒绝，请到系统设置里开启';
    if (mod.notDetermined) return '未授权，打开开关时申请';
    return '权限状态：${mod.permission}';
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.colors});

  final String text;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.chipPadH,
        vertical: 1,
      ),
      decoration: BoxDecoration(
        color: colors.settingsSurface,
        borderRadius: BorderRadius.circular(DsSpacing.chipRadius),
        border: Border.all(color: colors.borderL1),
      ),
      child: Text(
        text,
        style: DsTypography.chipLabel.copyWith(color: colors.labelTertiary),
      ),
    );
  }
}

/// 未连接提示条。
class _Banner extends StatelessWidget {
  const _Banner({required this.colors, required this.text});

  final DsColors colors;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.screenPad,
        vertical: DsSpacing.liGap,
      ),
      decoration: BoxDecoration(
        color: colors.settingsWarnBg,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      ),
      child: Text(
        text,
        style: DsTypography.caption.copyWith(color: colors.settingsWarnFg),
      ),
    );
  }
}

/// 没有原生通道时的说明卡（鸿蒙 / iOS 未接入 / 桌面）。
class _UnsupportedCard extends StatelessWidget {
  const _UnsupportedCard({required this.colors});

  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(DsSpacing.screenPad),
      decoration: BoxDecoration(
        color: colors.settingsSurface,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        border: Border.all(color: colors.borderL1),
      ),
      child: Text(
        '当前平台还没有接入设备能力原生通道（鸿蒙 / iOS / 桌面暂不可用，'
        'Android 装机版可用）。桥不会向你派发设备调用。',
        style: DsTypography.small.copyWith(color: colors.labelSecondary),
      ),
    );
  }
}
