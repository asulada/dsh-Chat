/// 「本轮改动」页顶部的横向文件标签条。
///
/// 从 `chat_diff_page.dart` 拆出（该文件已顶到单文件 500 行上限）。
/// 选中的那枚 chip 建好后自动滚进可视区：进页时 `initialIndex` 可能落在
/// 第 4、5 个，或左右滑页换到屏外那枚——原先按固定步长 132 估位置，
/// 文件名长短不一时会算偏，且进页首次不滚。
///
/// 每个 chip 持自己的 GlobalKey 供 `Scrollable.ensureVisible` 取 RenderObject：
/// 这不是聊天列表行（不受「行上不许挂 GlobalKey」约束），chip 一次性全部
/// 构建在 `Row` 里，一 key 一项，不会重复。
library;

import 'package:material_ui/material_ui.dart';

import '../design/tokens.dart';
import 'turn_changes.dart';

class DiffFileTabs extends StatefulWidget {
  const DiffFileTabs({
    super.key,
    required this.files,
    required this.index,
    required this.colors,
    required this.onSelect,
  });

  final List<FileChange> files;
  final int index;
  final DsColors colors;
  final ValueChanged<int> onSelect;

  @override
  State<DiffFileTabs> createState() => _DiffFileTabsState();
}

class _DiffFileTabsState extends State<DiffFileTabs> {
  final ScrollController _ctrl = ScrollController();
  final Map<int, GlobalKey> _chipKeys = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _revealSelected(animate: false),
    );
  }

  @override
  void didUpdateWidget(covariant DiffFileTabs old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealSelected(animate: true),
      );
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// 把选中的 chip 滚到可视区中间。
  void _revealSelected({required bool animate}) {
    if (!mounted) return;
    final ctx = _chipKeys[widget.index]?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.5,
      duration: animate ? DsMotion.scrollSettle : Duration.zero,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.files;
    final colors = widget.colors;
    return SizedBox(
      height: 44,
      child: SingleChildScrollView(
        controller: _ctrl,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            for (var i = 0; i < files.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              KeyedSubtree(
                key: _chipKeys.putIfAbsent(i, () => GlobalKey()),
                child: Center(child: _chip(i, files[i], colors)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _chip(int i, FileChange file, DsColors colors) {
    final selected = i == widget.index;
    return InkWell(
      onTap: () => widget.onSelect(i),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? colors.brand.withValues(alpha: 0.12) : null,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? colors.brand : colors.borderL2,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              file.name,
              style: DsTypography.small.copyWith(
                color: selected ? colors.brand : colors.labelSecondary,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '+${file.added}',
              style: DsTypography.codeBlockLabel.copyWith(
                color: colors.diffAdd,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '−${file.removed}',
              style: DsTypography.codeBlockLabel.copyWith(
                color: colors.diffRemove,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
