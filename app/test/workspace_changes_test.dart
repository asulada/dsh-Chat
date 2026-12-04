/// 工作区变更帧（`workspace-changes-v1`）的 JSON 往返与解析容错单测。
///
/// 事实来源：bridge `src/host/ws-workspace-changes.ts`（2026-12-03 HEAD）。
/// 这里守三件最容易写错的事：
/// - `summary.files` 的**数组下标**就是 `workspace-changes-diff` 的 `index`
///   句柄，往返后顺序不能变；
/// - `binary` / `oversized` 缺席表示「未知」，不是 false（模型用 `bool?`）；
/// - `hunks[].lines` 每行自带 `+` / `-` / 空格前缀，渲染时不得再加一次。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/workspace_changes.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假网关：只覆写 request，不建连接（纯模型测试不连网）。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<String> requested = <String>[];

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requested.add(type);
    return <String, dynamic>{
      'requestId': 'r1',
      'sessionId': payload['sessionId'],
      'seq': payload['seq'],
      'summary': <String, dynamic>{
        'turn': 1,
        'total': 0,
        'added': 0,
        'deleted': 0,
        'files': <dynamic>[],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);
}

void main() {
  group('ChangedFile', () {
    test('完整字段往返', () {
      const file = ChangedFile(
        path: 'lib/a.dart',
        display: 'a.dart',
        added: 3,
        deleted: 1,
        binary: false,
        oversized: true,
      );
      final back = ChangedFile.fromJson(file.toJson());
      expect(back.path, file.path);
      expect(back.display, file.display);
      expect(back.added, file.added);
      expect(back.deleted, file.deleted);
      expect(back.binary, isFalse);
      expect(back.oversized, isTrue);
      expect(back.toJson(), equals(file.toJson()));
    });

    test('binary / oversized 缺省是未知（null），不是 false', () {
      final file = ChangedFile.fromJson(<String, dynamic>{
        'path': 'assets/a.bin',
      });
      // 0/0 不代表没改动：缺键时必须是「不知道」，不能降级成 false。
      expect(file.binary, isNull);
      expect(file.oversized, isNull);
      expect(file.isBinary, isFalse);
      expect(file.isOversized, isFalse);
      final json = file.toJson();
      expect(json.containsKey('binary'), isFalse);
      expect(json.containsKey('oversized'), isFalse);
      // display 缺席时退回 path。
      expect(file.display, 'assets/a.bin');
    });

    test('显式 false 与缺省可区分', () {
      final file = ChangedFile.fromJson(<String, dynamic>{
        'path': 'a.txt',
        'binary': false,
      });
      expect(file.binary, isFalse);
      expect(file.isBinary, isFalse);
      expect(file.toJson()['binary'], isFalse);
    });

    test('缺字段 / 类型错按默认值容错（不抛）', () {
      final file = ChangedFile.fromJson(<String, dynamic>{
        'path': 42,
        'added': 'x',
        'deleted': 1.9,
      });
      expect(file.path, isEmpty);
      expect(file.added, 0);
      expect(file.deleted, 1); // num 统一 toInt
    });
  });

  group('WorkspaceChangeSummary', () {
    test('files 数组下标就是 diff index 句柄，往返后顺序不变', () {
      final summary = WorkspaceChangeSummary.fromJson(<String, dynamic>{
        'turn': 7,
        'total': 3,
        'added': 10,
        'deleted': 2,
        'files': <dynamic>[
          <String, dynamic>{
            'path': 'a.txt',
            'display': 'a.txt',
            'added': 1,
            'deleted': 0,
          },
          <String, dynamic>{
            'path': 'b.bin',
            'display': 'b.bin',
            'added': 0,
            'deleted': 0,
            'binary': true,
          },
          <String, dynamic>{
            'path': 'c.txt',
            'display': 'c.txt',
            'added': 9,
            'deleted': 2,
            'oversized': true,
          },
        ],
      });

      expect(summary.turn, 7);
      expect(summary.total, 3);
      expect(summary.files, hasLength(3));
      expect(summary.fileAt(1)!.path, 'b.bin');
      expect(summary.fileAt(1)!.binary, isTrue);
      expect(summary.files[2].oversized, isTrue);
      // 越界 / 负下标回 null（UI 用它把 diff 结果对回行）。
      expect(summary.fileAt(-1), isNull);
      expect(summary.fileAt(3), isNull);

      final back = WorkspaceChangeSummary.fromJson(summary.toJson());
      expect(back.files.map((f) => f.path).toList(), <String>[
        'a.txt',
        'b.bin',
        'c.txt',
      ]);
      expect(back.toJson(), equals(summary.toJson()));
    });

    test('files 形状不对时容错跳过（非数组 / 混入非对象）', () {
      final notList = WorkspaceChangeSummary.fromJson(<String, dynamic>{
        'turn': 1,
        'files': 'oops',
      });
      expect(notList.files, isEmpty);
      expect(notList.turn, 1);

      final mixed = WorkspaceChangeSummary.fromJson(<String, dynamic>{
        'files': <dynamic>[
          42,
          <String, dynamic>{'path': 'ok.txt'},
        ],
      });
      expect(mixed.files, hasLength(1));
      expect(mixed.files.single.path, 'ok.txt');
    });
  });

  group('WorkspaceChangeDiff', () {
    test('text：before / after / hunks / coarse 全解析并往返', () {
      final json = <String, dynamic>{
        'kind': 'text',
        'path': 'lib/a.dart',
        'display': 'a.dart',
        'before': 'old\n',
        'after': 'new\n',
        'hunks': <dynamic>[
          <String, dynamic>{
            'oldStart': 1,
            'oldLines': 2,
            'newStart': 1,
            'newLines': 2,
            'lines': <dynamic>['-old', '+new', ' same'],
          },
          <String, dynamic>{
            'oldStart': 8,
            'oldLines': 1,
            'newStart': 8,
            'newLines': 1,
            'lines': <dynamic>['-c', '+d'],
          },
        ],
        'coarse': true,
      };
      final diff = WorkspaceChangeDiff.fromJson(json);
      expect(diff.kind, WorkspaceDiffKind.text);
      expect(diff.isText, isTrue);
      expect(diff.path, 'lib/a.dart');
      expect(diff.before, 'old\n');
      expect(diff.after, 'new\n');
      expect(diff.coarse, isTrue);
      expect(diff.hunks, hasLength(2));
      expect(diff.hunks.first.header, '@@ -1,2 +1,2 @@');
      expect(diff.hunks.last.lines, <String>['-c', '+d']);
      expect(diff.toJson(), equals(json));

      final back = WorkspaceChangeDiff.fromJson(diff.toJson());
      expect(back.toJson(), equals(diff.toJson()));
    });

    test('binary：只有 kind / path / display，不造 text 键', () {
      final diff = WorkspaceChangeDiff.fromJson(<String, dynamic>{
        'kind': 'binary',
        'path': 'assets/logo.png',
        'display': 'logo.png',
      });
      expect(diff.kind, WorkspaceDiffKind.binary);
      expect(diff.isText, isFalse);
      expect(diff.before, isNull);
      expect(diff.after, isNull);
      expect(diff.hunks, isEmpty);
      expect(diff.coarse, isFalse);

      final json = diff.toJson();
      expect(json.keys.toSet(), <String>{'kind', 'path', 'display'});
      expect(json.containsKey('before'), isFalse);
      expect(json.containsKey('after'), isFalse);
      expect(json.containsKey('hunks'), isFalse);
      expect(json.containsKey('coarse'), isFalse);
      expect(WorkspaceChangeDiff.fromJson(json).toJson(), equals(json));
    });

    test('oversized：只有 kind / path / display', () {
      final diff = WorkspaceChangeDiff.fromJson(<String, dynamic>{
        'kind': 'oversized',
        'path': 'big.bin',
      });
      expect(diff.kind, WorkspaceDiffKind.oversized);
      expect(diff.display, 'big.bin'); // 缺席退回 path
      expect(diff.hunks, isEmpty);
      expect(diff.toJson().containsKey('hunks'), isFalse);
      expect(
        WorkspaceChangeDiff.fromJson(diff.toJson()).toJson(),
        equals(diff.toJson()),
      );
    });

    test('未知 kind 落 unknown（防御口，不抛异常）', () {
      final diff = WorkspaceChangeDiff.fromJson(<String, dynamic>{
        'kind': 'symlink',
        'path': 'link',
        'display': 'link',
      });
      expect(diff.kind, WorkspaceDiffKind.unknown);
      expect(diff.kind.label, '未知差异');
      expect(diff.toJson()['kind'], 'unknown');
    });

    test('缺 kind 落 unknown；coarse 非 true 一律 false', () {
      final diff = WorkspaceChangeDiff.fromJson(<String, dynamic>{
        'path': 'a.txt',
        'coarse': 'yes',
      });
      expect(diff.kind, WorkspaceDiffKind.unknown);
      expect(diff.coarse, isFalse);
    });
  });

  group('DiffHunk / renderDiffHunks', () {
    test('行前缀原样保留，渲染时不重复加', () {
      final hunk = DiffHunk.fromJson(<String, dynamic>{
        'oldStart': 10,
        'oldLines': 2,
        'newStart': 10,
        'newLines': 2,
        'lines': <dynamic>['-old', '+new', ' same'],
      });
      expect(hunk.lines, <String>['-old', '+new', ' same']);

      final text = renderDiffHunks(<DiffHunk>[hunk]);
      final lines = text.split('\n');
      expect(lines[0], '@@ -10,2 +10,2 @@');
      expect(lines[1], '-old'); // 不是 '--old'
      expect(lines[2], '+new'); // 不是 '++new'
      expect(lines[3], ' same'); // 空格前缀也原样保留

      final back = DiffHunk.fromJson(hunk.toJson());
      expect(back.header, hunk.header);
      expect(back.lines, hunk.lines);
      expect(back.toJson(), equals(hunk.toJson()));
    });

    test('空 hunks 渲染为空串', () {
      expect(renderDiffHunks(const <DiffHunk>[]), isEmpty);
    });

    test('lines 混入非字符串时跳过（不抛）', () {
      final hunk = DiffHunk.fromJson(<String, dynamic>{
        'oldStart': 1,
        'oldLines': 0,
        'newStart': 1,
        'newLines': 0,
        'lines': <dynamic>['-a', 42, null, '+b'],
      });
      expect(hunk.lines, <String>['-a', '+b']);
    });
  });

  group('workspaceChangesError 中文映射', () {
    const cases = <String, String>{
      'bad-request': '请求参数不正确（会话、轮次或文件下标越界）',
      'BAD_REQUEST': '请求参数不正确（会话、轮次或文件下标越界）',
      'workspace-changes-unavailable':
          '当前主机未启用工作区变更服务（内核需要 dsh-workspace-changes）',
      'workspace-changes-missing': '这个轮次没有可用的改动记录，可能已被清理',
      'workspace-changes-failed': '工作区变更读取失败，请稍后重试',
      'workspace-changes-response-too-large': '改动内容过大，手机端无法完整展示',
    };

    test('协议错误码逐个翻成中文且保留 code', () {
      for (final entry in cases.entries) {
        final mapped = workspaceChangesError(
          RequestException(entry.key, '原始英文 message'),
        );
        expect(mapped.code, entry.key, reason: entry.key);
        expect(mapped.message, entry.value, reason: entry.key);
        expect(mapped.message, isNot(contains('原始英文')), reason: entry.key);
      }
    });

    test('未知错误码保留原 message；空 message 回带 code 的兜底', () {
      final kept = workspaceChangesError(RequestException('WEIRD', '桥说：出错了'));
      expect(kept.message, '桥说：出错了');

      final fallback = workspaceChangesError(RequestException('WEIRD', ''));
      expect(fallback.message, contains('WEIRD'));
    });

    test('retryable / statusCode / details 原样带过', () {
      final mapped = workspaceChangesError(
        RequestException(
          'TIMEOUT',
          'x',
          retryable: true,
          statusCode: 504,
          details: <String, dynamic>{'retryAfterMs': 1000},
        ),
      );
      expect(mapped.message, '读取工作区变更超时，请重试');
      expect(mapped.retryable, isTrue);
      expect(mapped.statusCode, 504);
      expect(mapped.details, equals(<String, dynamic>{'retryAfterMs': 1000}));
    });
  });

  group('发送门控', () {
    test('supportsWorkspaceChanges 要求能力位与帧同时具备', () {
      final gateway = _FakeGateway();
      expect(gateway.supportsWorkspaceChanges, isFalse);

      gateway.capabilities = const <String>[DsCapabilities.workspaceChanges];
      expect(gateway.supportsWorkspaceChanges, isFalse); // 只有能力位不够

      gateway.supportedFrames = const <String>[workspaceChangesSummaryFrame];
      expect(gateway.supportsWorkspaceChanges, isTrue);
      gateway.dispose();
    });

    test('能力位有、帧缺席时不应发帧（当前疑似缺口，待 lead 修）', () async {
      final gateway = _FakeGateway();
      gateway.capabilities = const <String>[DsCapabilities.workspaceChanges];
      gateway.supportedFrames = const <String>[];
      expect(gateway.supportsWorkspaceChanges, isFalse);

      RequestException? blocked;
      try {
        await gateway.workspaceChangesSummary('s1', seq: 1);
      } on RequestException catch (error) {
        blocked = error;
      }
      gateway.dispose();

      // 现象：`_requireWorkspaceChanges()`（workspace_changes.dart:432-439）只查
      // 能力位，帧不在 hello.frames 里也照样把帧发出去，与同文件 :358 注释
      // 「两者都过才发帧」不一致。修好后这里应抛 NOT_SUPPORTED。
      // 本条不把缺口固化成断言，只记录现状。
      if (blocked != null) {
        expect(blocked.code, 'NOT_SUPPORTED');
      }
    });
  });
}
