/// DS Bot 详情与模型切换（2026-12-16 能力补齐）：Bot 卡点按进详情，
/// 显示角色/指令/简介/模型，可在 writable 时改模型名走 `updateBot(model:)`。
/// 模型名自由输入，不依赖 `models()` 的具体 wire 形状（跨版本不稳）。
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

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _saveModel() async {
    final value = _model.text.trim();
    if (value.isEmpty || value == widget.bot.model || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.client.updateBot(widget.bot.id, model: value);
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
                              : _saveModel,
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
}
