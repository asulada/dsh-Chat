// 新建会话必须选工作目录（2026-11-15 反馈引入，2026-12-01 改为必选）：
// 模型解析（DshSession.cwd / DshDirectoryPage）、send() 建会话通道分流、
// 目录选择 sheet 的候选去重与浏览交互。
import 'package:dshchat/bridge/gateway.dart'; // GatewayClient / RequestException
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/session_location_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 记录 request 入参的假网关（不连接）。注意：createSessionAt 是
/// extension 方法（静态分派），覆写它无效；所以覆写类本体的 request，
/// 按 type 发回假应答——顺带覆盖「extension → request」完整链路。
class RecordingGateway extends GatewayClient {
  RecordingGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<(String, Map<String, dynamic>)> requests = [];

  /// 假的 `workspaces` 帧内容；留空时该帧按未连接失败（走老桥兜底路径）。
  List<Map<String, dynamic>> workspaces = [];

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type, payload));
    if (type == 'workspaces' && workspaces.isNotEmpty) {
      return <String, dynamic>{'workspaces': workspaces};
    }
    if (type == 'session-create') {
      return <String, dynamic>{'sessionId': 'sid-at-dir'};
    }
    // 其余（message 帧等）按未连接处理：立刻失败，不挂起测试。
    throw RequestException('NOT_CONNECTED', 'fake gateway');
  }
}

DshSession _session(String id, {String cwd = '', String? cwdAbsolute}) =>
    DshSession(
      id: id,
      rootId: 'root-1',
      updatedAt: 1700000000000,
      running: false,
      blank: false,
      cwd: cwd,
      cwdAbsolute: cwdAbsolute,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('locationTitle：根上建的会话要能认出是哪个根', () {
    // 2026-12-05 真机：「新建会话只显示根目录，不知道是哪个根目录」——
    // 几个授权根本身就是项目目录，候选列表里四条全是「根目录」。
    const labels = {'root-1': r'D:\Programs\Toonflow-app'};

    test('cwd 为空：用授权根的名字', () {
      expect(
        locationTitle('', rootId: 'root-1', rootLabels: labels),
        r'D:\Programs\Toonflow-app',
      );
    });

    test('根名拉不到 / 没有根 id：仍退回「根目录」', () {
      expect(locationTitle('', rootId: 'root-9', rootLabels: labels), '根目录');
      expect(locationTitle(''), '根目录');
    });

    test('子目录只看相对路径（不含根名）', () {
      expect(
        locationTitle('work/x', rootId: 'root-1', rootLabels: labels),
        'work/x',
      );
    });

    test('新建会话沿用当前会话时，label 带上根名', () {
      final gw = RecordingGateway();
      final state = ChatState(gw);
      addTearDown(state.dispose);
      state.rootLabels = labels;
      state.sessions = [_session('sid-a')];
      state.sessionId = 'sid-a';

      state.newChat();

      expect(state.pendingLocation?.rootId, 'root-1');
      expect(state.pendingLocation?.label, r'D:\Programs\Toonflow-app');
    });
  });

  group('DshSession.cwd 解析（WirePath 相对路径）', () {
    test('fromJson 读取 cwd，缺省空串 = 会话目录就是根', () {
      final s = DshSession.fromJson({
        'id': 's1',
        'rootId': 'r1',
        'updatedAt': 1,
        'running': false,
        'blank': false,
        'cwd': 'src/app',
      });
      expect(s.cwd, 'src/app');
      final s2 = DshSession.fromJson({
        'id': 's2',
        'rootId': 'r1',
        'updatedAt': 1,
        'running': false,
        'blank': false,
      });
      expect(s2.cwd, '');
    });
  });

  group('DshDirectoryPage.fromJson（file-list 应答）', () {
    test('解析 rootId/path/entries/nextCursor', () {
      final page = DshDirectoryPage.fromJson({
        'rootId': 'r1',
        'path': 'a/b',
        'entries': [
          {'name': 'c', 'path': 'a/b/c', 'kind': 'directory'},
          {'name': 'f.ts', 'path': 'a/b/f.ts', 'kind': 'file'},
        ],
        'nextCursor': 'cur-2',
      });
      expect(page.rootId, 'r1');
      expect(page.path, 'a/b');
      expect(page.nextCursor, 'cur-2');
      expect(page.entries.length, 2);
      expect(page.entries[0].kind, 'directory');
      expect(page.entries[1].kind, 'file');
    });
  });

  group('send() 建会话通道分流', () {
    test('选了 pendingLocation：走 session-create{rootId,cwd} 并清待定', () async {
      final gw = RecordingGateway();
      final state = ChatState(gw);
      state.sessions = [_session('old', cwd: 'projects/dsh')];
      state.setPendingLocation(
        const SessionLocation(rootId: 'root-9', cwd: 'projects/dsh', label: 'x'),
      );

      await state.send('你好');

      final created = gw.requests
          .where((r) => r.$1 == 'session-create')
          .toList();
      expect(created, hasLength(1));
      expect(created.single.$2['rootId'], 'root-9');
      expect(created.single.$2['cwd'], 'projects/dsh');
      expect(state.pendingLocation, isNull); // 目录已定死
      expect(state.sessionId, 'sid-at-dir'); // 预建会话已挂上
    });

    // 2026-12-04 真机：同一条会话手机端显示在「dsh-Chat」组，桌面端却落
    // 「未分类」——桌面端按会话在核心里登记的 workspaceId 归组，只带 cwd 建的
    // 会话没有绑定。现在建会话前先把该目录的工作区找出来（或登记），带
    // workspaceId 建会话。
    test('该目录已有工作区：session-create 带 workspaceId，不带 rootId/cwd', () async {
      final gw = RecordingGateway()
        ..workspaces = [
          {'id': 'ws-1', 'title': 'dsh-Chat', 'rootId': 'root-9', 'path': 'projects/dsh'},
          {'id': 'ws-2', 'title': 'other', 'rootId': 'root-9', 'path': 'elsewhere'},
        ];
      final state = ChatState(gw);
      state.setPendingLocation(
        const SessionLocation(rootId: 'root-9', cwd: 'projects/dsh', label: 'x'),
      );

      await state.send('你好');

      final created =
          gw.requests.where((r) => r.$1 == 'session-create').toList();
      expect(created, hasLength(1));
      expect(created.single.$2['workspaceId'], 'ws-1');
      expect(created.single.$2.containsKey('rootId'), isFalse);
      expect(created.single.$2.containsKey('cwd'), isFalse);
      expect(state.sessionId, 'sid-at-dir');
    });

    test('工作区清单读不到（老桥/断链）：退回 session-create{rootId,cwd}', () async {
      final gw = RecordingGateway();
      final state = ChatState(gw);
      state.setPendingLocation(
        const SessionLocation(rootId: 'root-9', cwd: 'projects/dsh', label: 'x'),
      );

      await state.send('你好');

      // 先探过一次工作区清单，失败后才回退——两条路都要能建出会话。
      expect(gw.requests.map((r) => r.$1), contains('workspaces'));
      final created =
          gw.requests.where((r) => r.$1 == 'session-create').toList();
      expect(created, hasLength(1));
      expect(created.single.$2['rootId'], 'root-9');
      expect(created.single.$2['cwd'], 'projects/dsh');
    });

    test('未选目录：拒绝发送并提示先选工作目录', () async {
      final gw = RecordingGateway();
      final state = ChatState(gw);
      expect(state.pendingLocation, isNull);

      await state.send('你好');

      // 2026-12-01 起目录必选：不再有「手机会话」默认落点，
      // 未选目录直接拒绝，任何帧都不发（也不弹 session-create）。
      expect(state.lastError, '请先选择工作目录，再发送');
      expect(gw.requests, isEmpty);
      expect(state.sessionId, isNull);
    });

    // 2026-12-04 用户口径反转（原口径是「newChat 清空、必须重选」）：
    // 「在对话中新建对话，页面中间显示必须要选择根目录，根目录不是默认当前
    // 对话的根目录吗？」——新建对话默认沿用当前会话的 (rootId, cwd)。
    test('newChat() 沿用当前会话的工作目录', () async {
      final state = ChatState(RecordingGateway());
      state.sessions = [
        _session('sid-a', cwd: 'work/x'),
        _session('sid-b', cwd: 'other'),
      ];
      state.sessionId = 'sid-a';
      expect(state.pendingLocation, isNull);

      await state.newChat();

      expect(state.sessionId, isNull); // 会话本身还是要换新
      expect(state.pendingLocation?.rootId, 'root-1');
      expect(state.pendingLocation?.cwd, 'work/x');
      expect(state.pendingLocation?.label, 'work/x');
    });

    test('当前会话目录就是授权根本身：label 显示「根目录」', () async {
      final state = ChatState(RecordingGateway());
      state.sessions = [_session('sid-a')]; // cwd = ''
      state.sessionId = 'sid-a';

      await state.newChat();

      expect(state.pendingLocation?.cwd, '');
      expect(state.pendingLocation?.label, '根目录');
    });

    test('已显式选过目录：newChat 保留那次选择，不被旧会话覆盖', () async {
      final state = ChatState(RecordingGateway());
      state.sessions = [_session('sid-a', cwd: 'work/x')];
      state.sessionId = 'sid-a';
      state.setPendingLocation(
        const SessionLocation(rootId: 'root-9', cwd: 'picked', label: 'picked'),
      );

      await state.newChat();

      expect(state.pendingLocation?.rootId, 'root-9');
      expect(state.pendingLocation?.cwd, 'picked');
    });

    test('拿不到当前会话（首次进入）：仍为空，由 send() 提示先选', () async {
      final state = ChatState(RecordingGateway());

      await state.newChat();

      expect(state.pendingLocation, isNull);
    });

    test('newChat() 清掉上一会话的生成中标记与流式缓冲', () async {
      final state = ChatState(RecordingGateway());
      state.streaming = true;
      state.streamText = '写了一半';
      await state.newChat();
      expect(state.streaming, isFalse);
      expect(state.streamText, isEmpty);
    });
  });

  group('sheet：候选去重 / 默认项 / 浏览选定', () {
    Future<void> openSheet(
      WidgetTester tester, {
      required ChatState state,
      DirectoryLister? lister,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showSessionLocationSheet(
                    context,
                    state,
                    DsColors(false),
                    lister: lister,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('最近目录去重显示，选中后写回 state', (tester) async {
      final gw = GatewayClient(baseUrl: 'http://127.0.0.1:1');
      final state = ChatState(gw);
      state.sessions = [
        _session('a', cwd: 'work/x', cwdAbsolute: '/root/work/x'),
        _session('b', cwd: 'work/x'), // 与 a 同根同目录：去重
        _session('c', cwd: ''), // 根目录
      ];

      await openSheet(tester, state: state);

      // 2026-12-01 起没有「手机会话（默认）」项了：目录必选。
      expect(find.text('手机会话（默认）'), findsNothing);
      expect(find.text('根目录'), findsOneWidget);
      expect(find.text('work/x'), findsOneWidget); // 去重后只一条
      expect(find.text('/root/work/x'), findsOneWidget); // 绝对路径副标题

      await tester.tap(find.text('work/x'));
      await tester.pumpAndSettle();
      expect(state.pendingLocation?.cwd, 'work/x');
      expect(state.pendingLocation?.rootId, 'root-1');
    });

    testWidgets('已选目录后 sheet 顶部高亮显示该目录', (tester) async {
      final gw = GatewayClient(baseUrl: 'http://127.0.0.1:1');
      final state = ChatState(gw);
      state.setPendingLocation(
        const SessionLocation(rootId: 'r', cwd: 'deep/dir', label: 'deep/dir'),
      );

      await openSheet(tester, state: state);

      expect(find.text('deep/dir'), findsOneWidget);
      // 副标题从「当前选择」改成「当前选择 · <绝对路径>」：根上建的会话标题
      // 就是根名，光有这四个字看不出目录在哪（2026-12-05 真机）。
      expect(find.textContaining('当前选择 ·'), findsOneWidget);
    });

    testWidgets('浏览：进入子目录后「在此目录新建会话」回传相对路径', (tester) async {
      final gw = GatewayClient(baseUrl: 'http://127.0.0.1:1');
      final state = ChatState(gw);
      var listedPath = '';
      await openSheet(
        tester,
        state: state,
        lister: ({String? rootId, String path = '', String? cursor}) async {
          listedPath = path;
          return DshDirectoryPage(
            rootId: rootId ?? 'r-default',
            path: path,
            nextCursor: null,
            entries: path.isEmpty
                ? [
                    const DshFileEntry(
                      name: 'src',
                      path: 'src',
                      kind: 'directory',
                    ),
                    const DshFileEntry(
                      name: 'note.md',
                      path: 'note.md',
                      kind: 'file',
                    ),
                  ]
                : [
                    const DshFileEntry(
                      name: 'inner',
                      path: 'src/inner',
                      kind: 'directory',
                    ),
                  ],
          );
        },
      );

      await tester.tap(find.text('浏览授权根目录…'));
      await tester.pumpAndSettle();
      expect(listedPath, ''); // 初次列根目录
      expect(find.text('src'), findsOneWidget);
      expect(find.text('note.md'), findsNothing); // 浏览器只列目录

      await tester.tap(find.text('src'));
      await tester.pumpAndSettle();
      expect(listedPath, 'src');
      expect(find.text('inner'), findsOneWidget);

      await tester.tap(find.text('在此目录新建会话'));
      await tester.pumpAndSettle();
      expect(state.pendingLocation?.cwd, 'src');
      expect(state.pendingLocation?.rootId, 'r-default');
      expect(state.pendingLocation?.label, 'src');
    });
  });
}
