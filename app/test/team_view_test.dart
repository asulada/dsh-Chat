/// 团队面板 + 子代理目录帧接入的离线验收：假网关，不发网络。
///
/// 覆盖：ready 成员/任务/阻塞解析、migrationRequired / unavailable 两种
/// 「没有投影正文」的空态、`supportsSubagents` 为假时谱系回退 projections、
/// 为真时优先 `subagents` 帧，以及「查看团队」入口的显示条件。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/team_frames.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/agent_lineage.dart';
import 'package:dshchat/ui/team_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _colors = DsColors(false);

Map<String, dynamic> _readyTeamJson() => <String, dynamic>{
      'sessionId': 'lead-1',
      'projectionState': 'ready',
      'agentTeam': <String, dynamic>{
        'members': <Map<String, dynamic>>[
          {
            'id': 'm1',
            'name': '队长',
            'role': 'lead',
            'phase': 'active',
          },
          {
            'id': 'm2',
            'name': '队员',
            'role': 'teammate',
            'phase': 'failed',
            'error': '工具超时',
          },
        ],
        'tasks': <Map<String, dynamic>>[
          {
            'id': 't0',
            'subject': '搭骨架',
            'description': '',
            'status': 'completed',
            'blockedBy': <String>[],
            'writeScopes': <String>[],
          },
          {
            'id': 't1',
            'subject': '做 A',
            'description': '实现 A 模块',
            'status': 'in_progress',
            'blockedBy': <String>['t0'],
            'writeScopes': <String>['src/a'],
            'ownerName': '队长',
          },
          {
            'id': 't2',
            'subject': '做 B',
            'description': '',
            'status': 'pending',
            'blockedBy': <String>['t1', 't0'],
            'writeScopes': <String>['src/b', 'docs/b.md'],
          },
        ],
      },
    };

Map<String, dynamic> _projections() => <String, dynamic>{
      'values': <String, dynamic>{
        'subagentCatalog': <Map<String, dynamic>>[
          {'id': 'sub-1', 'title': '子任务一', 'mode': 'continuable'},
          {'id': 'sub-2', 'parentId': 'sub-1', 'title': '子任务二'},
        ],
      },
    };

/// 假网关：能力集与应答都可写，`request` 只回预置包并记账。
class _FakeGateway extends GatewayClient {
  _FakeGateway({List<String> frames = const <String>[]})
      : super(baseUrl: 'http://127.0.0.1:1') {
    supportedFrames = frames;
  }

  Map<String, dynamic> response = const <String, dynamic>{};
  final List<String> calls = <String>[];

  @override
  Stream<GatewayEvent> get events => const Stream<GatewayEvent>.empty();

  @override
  Stream<GatewayState> get state => const Stream<GatewayState>.empty();

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    calls.add(type);
    return response;
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) =>
      request(type, payload);
}

Future<_FakeGateway> _pumpTeam(
  WidgetTester tester,
  Map<String, dynamic> response,
) async {
  final gateway = _FakeGateway(frames: const <String>[agentTeamFrame])
    ..response = response;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TeamViewBody(
          gateway: gateway,
          sessionId: 'lead-1',
          colors: _colors,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return gateway;
}

void main() {
  group('团队面板', () {
    testWidgets('ready：成员、任务、阻塞解析与写范围都上屏', (tester) async {
      await _pumpTeam(tester, _readyTeamJson());

      expect(find.text('团队投影已就绪'), findsOneWidget);
      expect(find.text('成员（2）'), findsOneWidget);
      expect(find.text('队长'), findsOneWidget);
      expect(find.text('队员'), findsOneWidget);
      expect(find.text('负责人 · 活跃'), findsOneWidget);
      expect(find.text('成员 · 失败'), findsOneWidget);
      expect(find.text('工具超时'), findsOneWidget);

      expect(find.text('任务（1/3 完成）'), findsOneWidget);
      expect(find.text('做 A'), findsOneWidget);
      expect(find.text('进行中'), findsOneWidget);
      expect(find.text('已完成'), findsOneWidget);
      // blockedBy 的 id 解析成任务标题。
      expect(find.text('被阻塞：搭骨架'), findsOneWidget);
      expect(find.text('负责人：队长'), findsOneWidget);
      expect(find.text('src/a'), findsOneWidget);
      expect(find.text('docs/b.md'), findsOneWidget);

      expect(find.textContaining('尚未迁移'), findsNothing);
      expect(find.text('这个会话还没有团队'), findsNothing);
    });

    testWidgets('migrationRequired：不显示空列表，给迁移说明与重试', (tester) async {
      await _pumpTeam(tester, <String, dynamic>{
        'sessionId': 'lead-1',
        'projectionState': 'migration-required',
      });

      expect(find.text('该会话尚未迁移到团队投影'), findsOneWidget);
      expect(find.text('会话投影需要迁移，升级内核后重试'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('成员（0）'), findsNothing);
      expect(find.text('暂无成员'), findsNothing);
      expect(find.text('暂无任务'), findsNothing);
    });

    testWidgets('unavailable：不显示空列表，给不可用说明与重试', (tester) async {
      await _pumpTeam(tester, <String, dynamic>{
        'sessionId': 'lead-1',
        'projectionState': 'unavailable',
        'agentTeam': null,
      });

      expect(find.text('团队投影暂不可用'), findsOneWidget);
      expect(find.text('这个会话还没有可用的团队投影'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('成员（0）'), findsNothing);
      expect(find.text('暂无任务'), findsNothing);
    });
  });

  group('子代理目录帧', () {
    test('supportsSubagents 为假时回退 projections 目录', () async {
      final gateway = _FakeGateway();

      final lineage = await loadAgentLineageCatalog(
        gateway,
        'lead-1',
        _projections(),
      );

      expect(gateway.calls, isEmpty);
      expect(lineage.total, 2);
      expect(lineage.roots.single.displayName, '子任务一');
      expect(lineage.roots.single.children.single.displayName, '子任务二');
    });

    test('supportsSubagents 为真时优先读 subagents 帧', () async {
      final gateway = _FakeGateway(frames: const <String>[subagentsFrame])
        ..response = <String, dynamic>{
          'sessionId': 'lead-1',
          'projectionState': 'ready',
          'subagentCatalog': <Map<String, dynamic>>[
            {'id': 'sub-9', 'label': '目录里的子代理'},
          ],
        };

      final lineage = await loadAgentLineageCatalog(
        gateway,
        'lead-1',
        _projections(),
      );

      expect(gateway.calls, <String>[subagentsFrame]);
      expect(lineage.roots.single.displayName, '目录里的子代理');
    });

    test('subagents 帧不可用时回退 projections 目录', () async {
      final gateway = _FakeGateway(frames: const <String>[subagentsFrame])
        ..response = <String, dynamic>{
          'sessionId': 'lead-1',
          'projectionState': 'unavailable',
          'subagentCatalog': null,
        };

      final lineage = await loadAgentLineageCatalog(
        gateway,
        'lead-1',
        _projections(),
      );

      expect(gateway.calls, <String>[subagentsFrame]);
      expect(lineage.total, 2);
      expect(lineage.roots.single.displayName, '子任务一');
    });

    testWidgets('「查看团队」只在传入入口时出现', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AgentLineageSheet(
              lineage: AgentLineage.empty,
              colors: _colors,
            ),
          ),
        ),
      );
      expect(find.text('查看团队'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AgentLineageSheet(
              lineage: AgentLineage.empty,
              colors: _colors,
              onViewTeam: () {},
            ),
          ),
        ),
      );
      expect(find.text('查看团队'), findsOneWidget);
    });
  });
}
