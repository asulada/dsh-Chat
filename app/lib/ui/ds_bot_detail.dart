/// DS Bot 详情与模型切换（2026-12-16 能力补齐）：Bot 卡点按进详情，
/// 显示角色/简介/指令/模型，writable 时可从可用模型清单里选、也可手填模型名。
/// 模型清单来自 `state().raw['models']`（cachedCatalog，{ref,name,provider}），
/// 提交走 `updateBot(model:)`；清单为空/跨版本形状不稳时退回自由文本兜底。
library;

import 'package:material_ui/material_ui.dart';

import '../bridge/ds_bot.dart';
import '../bridge/gateway_events.dart';
import '../design/l10n.dart';
import '../design/tokens.dart';

/// 打开 Bot 详情 Sheet。
Future<void> showDsBotDetail(
  BuildContext context, {
  required DsBotInfo bot,
  required DsBotClient client,
  required DsColors colors,
  required bool writable,
  required Future<void> Function() onChanged,
}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.bgLayer1,
      builder: (_) => DsBotDetailSheet(
        bot: bot,
        client: client,
        colors: colors,
        writable: writable,
        onChanged: onChanged,
      ),
    );

/// 一个可选模型（来自 state.models 的投影）。
class _ModelEntry {
  const _ModelEntry(this.ref, this.label, this.provider);
  final String ref;
  final String label;
  final String provider;
}

class DsBotDetailSheet extends StatefulWidget {
  const DsBotDetailSheet({
    super.key,
    required this.bot,
    required this.client,
    required this.colors,
    required this.writable,
    required this.onChanged,
  });

  final DsBotInfo bot;
  final DsBotClient client;
  final DsColors colors;
  final bool writable;
  final Future<void> Function() onChanged;

  @override
  State<DsBotDetailSheet> createState() => _DsBotDetailSheetState();
}

class _DsBotDetailSheetState extends State<DsBotDetailSheet> {
  late final TextEditingController _model =
      TextEditingController(text: widget.bot.model);
  bool _saving = false;
  bool _pickerOpen = false;
  List<_ModelEntry> _models = const <_ModelEntry>[];

  @override
  void initState() {
    super.initState();
    if (widget.writable) _loadModels();
  }

  /// 只读端点拿模型清单（桥白名单 ds-bot-v1），失败静默退回自由文本。
  Future<void> _loadModels() async {
    try {
      final state = await widget.client.state();
      final raw = state.raw['models'];
      if (!mounted || raw is! List) return;
      final out = <_ModelEntry>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final ref = _str(item['ref']);
        if (ref.isEmpty) continue;
        final label = _str(item['name']).isNotEmpty
            ? _str(item['name'])
            : (_str(item['label']).isNotEmpty ? _str(item['label']) : ref);
        final provider = _str(item['provider']).isNotEmpty
            ? _str(item['provider'])
            : (_str(item['providerName']).isNotEmpty
                ? _str(item['providerName'])
                : (ref.contains('/') ? ref.split('/').first : 'default'));
        out.add(_ModelEntry(ref, label, provider));
      }
      if (mounted) setState(() => _models = out);
    } on RequestException {
      // 模型清单是增强，拿不到就保留自由文本，不打断详情展示。
    }
  }

  static String _str(Object? value) => value is String ? value.trim() : '';

  Future<void> _saveModel([String? value]) async {
    final chosen = (value ?? _model.text).trim();
    if (chosen.isEmpty || chosen == widget.bot.model || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.client.updateBot(widget.bot.id, model: chosen);
      await widget.onChanged();
      if (mounted) Navigator.of(context).pop();
    } on RequestException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(L10n.tr('ds-bot.s23'))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final bot = widget.bot;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      L10n.tr('ds-bot.s103'),
                      style: DsTypography.h4.copyWith(color: c.labelPrimary),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, size: 20, color: c.labelTertiary),
                    tooltip: L10n.tr('common.close'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bot.name,
                    style: DsTypography.baseStrong.copyWith(
                      color: c.labelPrimary,
                    ),
                  ),
                  const SizedBox(height: DsSpacing.liGap),
                  for (final (label, value) in [
                    (L10n.tr('ds-bot.s111'), bot.role),
                    (L10n.tr('ds-bot.s104'), bot.model),
                    (L10n.tr('ds-bot.s112'), bot.brief),
                    (L10n.tr('ds-bot.s113'), bot.instructions),
                  ])
                    if (value.isNotEmpty) ...[
                      Text(
                        label,
                        style: DsTypography.caption.copyWith(
                          color: c.labelTertiary,
                        ),
                      ),
                      const SizedBox(height: DsSpacing.liGap / 2),
                      Text(
                        value,
                        style: DsTypography.small.copyWith(
                          color: c.labelPrimary,
                        ),
                      ),
                      const SizedBox(height: DsSpacing.liGap),
                    ],
                ],
              ),
            ),
            if (widget.writable) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      L10n.tr('ds-bot.s104'),
                      style: DsTypography.smallStrong.copyWith(
                        color: c.labelPrimary,
                      ),
                    ),
                    const SizedBox(height: DsSpacing.liGap),
                    if (_models.isNotEmpty) _modelPicker(c),
                    TextField(
                      controller: _model,
                      style: DsTypography.small.copyWith(color: c.labelPrimary),
                      decoration: InputDecoration(
                        hintText: L10n.tr('ds-bot.s104'),
                        hintStyle: DsTypography.small.copyWith(
                          color: c.labelTertiary,
                        ),
                        filled: true,
                        fillColor: c.bgLayer2,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            DsSpacing.dsBotCardRadius,
                          ),
                          borderSide: BorderSide(color: c.borderL2),
                        ),
                      ),
                    ),
                    const SizedBox(height: DsSpacing.liGap),
                    FilledButton(
                      onPressed:
                          _saving || _model.text.trim().isEmpty ||
                                  _model.text.trim() == bot.model
                              ? null
                              : () => _saveModel(),
                      child: Text(L10n.tr('ds-bot.s114')),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 可用模型分组列表：点选直接保存；再点同一项收起。
  Widget _modelPicker(DsColors c) {
    final groups = <String, List<_ModelEntry>>{};
    for (final entry in _models) {
      (groups[entry.provider] ??= <_ModelEntry>[]).add(entry);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.liGap),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: c.borderL2),
          borderRadius: BorderRadius.circular(DsSpacing.dsBotCardRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _pickerOpen = !_pickerOpen),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: DsSpacing.dsBotCardPadH,
                  vertical: DsSpacing.settingsCardPadV,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _model.text.trim().isEmpty
                            ? L10n.tr('ds-bot.s104')
                            : _model.text.trim(),
                        style: DsTypography.small.copyWith(
                          color: c.labelPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Icon(
                      _pickerOpen ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                      color: c.labelTertiary,
                    ),
                  ],
                ),
              ),
            ),
            if (_pickerOpen)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final entry in groups.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          DsSpacing.dsBotCardPadH,
                          DsSpacing.liGap / 2,
                          DsSpacing.dsBotCardPadH,
                          2,
                        ),
                        child: Text(
                          entry.key,
                          style: DsTypography.caption.copyWith(
                            color: c.labelTertiary,
                          ),
                        ),
                      ),
                      for (final model in entry.value)
                        InkWell(
                          onTap: _saving
                              ? null
                              : () {
                                  setState(() {
                                    _model.text = model.ref;
                                    _pickerOpen = false;
                                  });
                                  _saveModel(model.ref);
                                },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: DsSpacing.dsBotCardPadH,
                              vertical: DsSpacing.settingsCardPadV / 2,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  model.ref == _model.text.trim()
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_unchecked,
                                  size: 18,
                                  color: model.ref == _model.text.trim()
                                      ? c.brand
                                      : c.labelTertiary,
                                ),
                                const SizedBox(width: DsSpacing.liGap / 2),
                                Expanded(
                                  child: Text(
                                    model.label,
                                    style: DsTypography.small.copyWith(
                                      color: c.labelPrimary,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
