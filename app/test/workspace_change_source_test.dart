/// 工作区变更适配层：summary/diff → 现有 UI 模型的映射与本地回退。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/workspace_changes.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_diff_page.dart';
import 'package:dshchat/ui/code_diff.dart';
import 'package:dshchat/ui/turn_changes.dart';
import 'package:dshchat/ui/workspace_change_source.dart';

/// 可控的假桥：支持位、摘要、逐 index 的 diff、以及是否抛错。
class _FakeBackend implements WorkspaceChangesBackend {
  _FakeBackend({
    this.supported = true,
    this.summaryData,
    this.diffs = const <int, WorkspaceChangeDiff>{},
    this.failWith,
  });

  @override
  final bool supported;

  final WorkspaceChangeSummary? summaryData;
  final Map<int, WorkspaceChangeDiff> diffs;
  final Object? failWith;

  int summaryCalls = 0;

  @override
  Future<WorkspaceChangeSummary> summary({required int seq}) async {
    summaryCalls++;
    if (failWith case final error?) throw error;
    final value = summaryData;
    if (value == null) throw RequestException('TIMEOUT', '读取超时');
    return value;
  }

  @override
  Future<WorkspaceChangeDiff> diff({required int seq, required int index}) async {
    if (failWith case final error?) throw error;
    final value = diffs[index];
    if (value == null) throw RequestException('BAD_REQUEST', '文件下标越界');
    return value;
  }
}

ChangedFile _file(
  String path, {
  int added = 0,
  int deleted = 0,
  bool? binary,
  bool? oversized,
}) => ChangedFile(
  path: path,
  display: path,
  added: added,
  deleted: deleted,
  binary: binary,
  oversized: oversized,
);

WorkspaceChangeSummary _summary(List<ChangedFile> files) => WorkspaceChangeSummary(
  turn: 7,
  total: files.length,
  added: files.fold(0, (sum, f) => sum + f.added),
  deleted: files.fold(0, (sum, f) => sum + f.deleted),
  files: files,
);

FileChange _localFile(String path) => FileChange(
  path: path,
  created: false,
  hunks: const <EditHunk>[],
  added: 3,
  removed: 1,
);

TurnChanges _localChanges() => TurnChanges(
  anchorSeq: 7,
  files: <FileChange>[_localFile('/w/local_only.dart')],
);

void main() {
  group('summary → TurnChanges', () {
    test('文件数、增删行数、anchorSeq 与 index 顺序都对', () {
      final summary = _summary(<ChangedFile>[
        _file('lib/a.dart', added: 5, deleted: 1),
        _file('lib/b.dart', added: 0, deleted: 3),
        _file('docs/c.md', added: 2),
      ]);

      final changes = turnChangesFromSummary(summary, anchorSeq: 7);

      expect(changes.anchorSeq, 7);
      expect(changes.files.length, 3);
      expect(changes.added, 7);
      expect(changes.removed, 4);
      expect(changes.files.map((f) => f.path), <String>[
        'lib/a.dart',
        'lib/b.dart',
        'docs/c.md',
      ]);
      expect(changes.files.first.name, 'a.dart');
      expect(changes.files.first.directory, 'lib');
      // text 文件不在摘要阶段编造 hunk，等 diff 页懒加载。
      expect(changes.files.first.hunks, isEmpty);
      expect(workspacePlaceholderOf(changes.files.first), isNull);
    });

    test('path 为空时退回调用方给的兜底路径', () {
      final summary = _summary(<ChangedFile>[_file('')]);
      final changes = turnChangesFromSummary(
        summary,
        anchorSeq: 3,
        fallbackPath: '/w/fallback.dart',
      );
      expect(changes.files.single.path, '/w/fallback.dart');
    });
  });

  group('binary / oversized / unknown 三档占位', () {
    test('摘要里的 binary / oversized 各有一句占位说明', () {
      final fromSummary = turnChangesFromSummary(
        _summary(<ChangedFile>[
          _file('logo.png', binary: true),
          _file('huge.log', oversized: true),
        ]),
        anchorSeq: 1,
      );
      expect(
        workspacePlaceholderOf(fromSummary.files[0]),
        workspaceBinaryNote,
      );
      expect(
        workspacePlaceholderOf(fromSummary.files[1]),
        workspaceOversizedNote,
      );
      for (final file in fromSummary.files) {
        expect(file.hunks, isNotEmpty, reason: '占位也不能画成空 diff');
        expect(file.hunks.single.lines.single.note, isTrue);
      }
    });

    test('diff 应答的三种 kind 都给占位，text 不给', () {
      WorkspaceChangeDiff diffOf(WorkspaceDiffKind kind) =>
          WorkspaceChangeDiff(
            kind: kind,
            path: 'x.bin',
            display: 'x.bin',
          );

      expect(placeholderNoteOfKind(WorkspaceDiffKind.binary), workspaceBinaryNote);
      expect(
        placeholderNoteOfKind(WorkspaceDiffKind.oversized),
        workspaceOversizedNote,
      );
      expect(
        placeholderNoteOfKind(WorkspaceDiffKind.unknown),
        workspaceUnknownNote,
      );
      expect(placeholderNoteOfKind(WorkspaceDiffKind.text), isNull);

      for (final kind in <WorkspaceDiffKind>[
        WorkspaceDiffKind.binary,
        WorkspaceDiffKind.oversized,
        WorkspaceDiffKind.unknown,
      ]) {
        final file = fileChangeFromDiff(
          diffOf(kind),
          summaryFile: _file('x.bin', added: 4, deleted: 2),
        );
        expect(workspacePlaceholderOf(file), placeholderNoteOfKind(kind));
        expect(file.added, 4, reason: '增删数回落到摘要');
        expect(file.removed, 2);
      }
    });
  });

  group('diff → FileChange 行号', () {
    test('+ / - / 空格行分别取新/旧文件行号，并正确计数', () {
      final diff = WorkspaceChangeDiff(
        kind: WorkspaceDiffKind.text,
        path: 'lib/a.dart',
        display: 'lib/a.dart',
        hunks: const <DiffHunk>[
          DiffHunk(
            oldStart: 10,
            oldLines: 3,
            newStart: 20,
            newLines: 4,
            lines: <String>[
              ' context',
              '-old line',
              '+new line',
              '+another line',
              r'\ No newline at end of file',
            ],
          ),
        ],
      );

      final file = fileChangeFromDiff(
        diff,
        summaryFile: _file('lib/a.dart', added: 9, deleted: 9),
      );

      expect(file.path, 'lib/a.dart');
      expect(file.hunks.length, 1);
      expect(file.added, 2, reason: '以 hunk 实际行为准');
      expect(file.removed, 1);
      expect(hasWorkspaceLineNumbers(file), isTrue);

      final lines = file.hunks.single.lines;
      expect(lines[0].type, CodeDiffLineType.ctx);
      expect(lines[0].lineNo, 20);
      expect(lines[1].type, CodeDiffLineType.del);
      expect(lines[1].lineNo, 11, reason: '- 行取旧文件行号');
      expect(lines[2].type, CodeDiffLineType.add);
      expect(lines[2].lineNo, 21, reason: '+ 行取新文件行号');
      expect(lines[3].type, CodeDiffLineType.add);
      expect(lines[3].lineNo, 22);
      // `\ No newline…` 不是代码行：标 note、不推进行号、不计数。
      expect(lines[4].note, isTrue);
      expect(lines[4].lineNo, isNull);
      expect(lines[0].text, 'context');
      expect(lines[2].text, 'new line');
    });

    test('coarse 差异给出「按整文件替换」提示，空 hunk 不画空白', () {
      final coarse = fileChangeFromDiff(
        const WorkspaceChangeDiff(
          kind: WorkspaceDiffKind.text,
          path: 'a.dart',
          display: 'a.dart',
          coarse: true,
          hunks: <DiffHunk>[
            DiffHunk(
              oldStart: 1,
              oldLines: 1,
              newStart: 1,
              newLines: 1,
              lines: <String>['-a', '+b'],
            ),
          ],
        ),
      );
      expect(coarse.hunks.single.lines.first.note, isTrue);
      expect(coarse.hunks.single.lines.first.text, contains('整文件替换'));

      final empty = fileChangeFromDiff(
        const WorkspaceChangeDiff(
          kind: WorkspaceDiffKind.text,
          path: 'b.dart',
          display: 'b.dart',
        ),
      );
      expect(empty.hunks, isNotEmpty);
      expect(empty.hunks.single.lines.single.text, '没有可展示的行级差异');
    });
  });

  group('回退本地推导', () {
    test('桥不支持 workspace-changes-v1 时用本地 TurnChanges', () async {
      final local = _localChanges();
      final source = WorkspaceChangeSource(
        _FakeBackend(supported: false, summaryData: _summary(<ChangedFile>[])),
      );

      final data = await resolveWorkspaceChanges(
        source: source,
        seq: 7,
        local: local,
      );

      expect(data, isNotNull);
      expect(data!.fromBridge, isFalse);
      expect(data.origin, WorkspaceChangeOrigin.local);
      expect(data.sourceLabel, '本地推导');
      expect(data.changes, same(local));
      expect(data.summary, isNull);
    });

    test('摘要请求失败时也回退，并记下失败原因', () async {
      final local = _localChanges();
      final source = WorkspaceChangeSource(
        _FakeBackend(
          failWith: RequestException('TIMEOUT', '读取超时'),
        ),
      );

      final data = await resolveWorkspaceChanges(
        source: source,
        seq: 7,
        local: local,
      );

      expect(data!.fromBridge, isFalse);
      expect(data.changes, same(local));
      expect(data.error, '读取超时');
    });

    test('桥返回空文件表但本地有改动：不拿空卡片盖掉本地', () async {
      final local = _localChanges();
      final source = WorkspaceChangeSource(
        _FakeBackend(supported: true, summaryData: _summary(<ChangedFile>[])),
      );

      final data = await resolveWorkspaceChanges(
        source: source,
        seq: 7,
        local: local,
      );

      expect(data!.fromBridge, isFalse);
      expect(data.changes, same(local));
      expect(data.error, isNotNull);
    });

    test('桥可用时映射摘要并带来源标记', () async {
      final source = WorkspaceChangeSource(
        _FakeBackend(
          summaryData: _summary(<ChangedFile>[_file('lib/a.dart', added: 2)]),
        ),
      );

      final data = await resolveWorkspaceChanges(source: source, seq: 7);

      expect(data!.fromBridge, isTrue);
      expect(data.sourceLabel, '真实行号');
      expect(data.summary, isNotNull);
      expect(data.changes.files.single.added, 2);
    });

    test('没有数据源时直接返回本地，绝不发起请求', () async {
      final local = _localChanges();
      final data = await resolveWorkspaceChanges(source: null, seq: 7, local: local);
      expect(data!.fromBridge, isFalse);
      expect(data.changes, same(local));
    });
  });

  group('diff 页懒加载', () {
    testWidgets('进页面取当前文件并显示真实行号；取不到给重试', (tester) async {
      final summary = _summary(<ChangedFile>[
        _file('lib/a.dart', added: 1, deleted: 1),
        _file('lib/b.dart', added: 1),
      ]);
      final backend = _FakeBackend(
        summaryData: summary,
        diffs: <int, WorkspaceChangeDiff>{
          0: const WorkspaceChangeDiff(
            kind: WorkspaceDiffKind.text,
            path: 'lib/a.dart',
            display: 'lib/a.dart',
            hunks: <DiffHunk>[
              DiffHunk(
                oldStart: 10,
                oldLines: 2,
                newStart: 20,
                newLines: 2,
                lines: <String>[' ctx', '-old', '+new'],
              ),
            ],
          ),
          // index 1 故意缺席：验证失败重试入口。
        },
      );
      final files = turnChangesFromSummary(summary, anchorSeq: 7).files;

      await tester.pumpWidget(
        MaterialApp(
          home: ChatDiffPage(
            files: files,
            colors: DsColors(false),
            source: WorkspaceChangeSource(backend),
            summary: summary,
            seq: 7,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 当前页（index 0）自动取回，标题统计切成真实行号，行号 gutter 生效。
      expect(find.textContaining('真实行号'), findsOneWidget);
      expect(find.text('第 1 段差异'), findsOneWidget);
      expect(find.text('21'), findsOneWidget, reason: '+ 行取新文件行号');

      // 下一页预取失败：滑过去给「重试」，不是空白。
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsOneWidget);

      // 修好后点重试即可补上。
      backend.diffs[1] = const WorkspaceChangeDiff(
        kind: WorkspaceDiffKind.text,
        path: 'lib/b.dart',
        display: 'lib/b.dart',
        hunks: <DiffHunk>[
          DiffHunk(
            oldStart: 1,
            oldLines: 1,
            newStart: 1,
            newLines: 1,
            lines: <String>[' ctx'],
          ),
        ],
      );
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsNothing);
      expect(find.text('第 1 段差异'), findsOneWidget);
    });
  });
}
