// 根目录分组的粘性标题（2026-12-10 用户反馈：「左侧根目录展开后，在当前根目录
// 最上面固定显示，不然太多了，要翻到最下面才能收起」）。
//
// 口径：分组标题做成 `SliverPersistentHeader(pinned: true)`，滚到哪个根目录，
// 那个根目录的标题就停在列表顶端；标题行兼任「收起」入口（整行可点），组尾不
// 再重复留一个收起按钮。
//
// 反向核验：把 pinned 改回 `pinned: false`（或把收起入口挪回组尾），本用例的
// 「滚到组尾时标题仍在视口顶部」与「点标题能收起」都会红。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/drawer_filter_bar.dart';
import 'package:dshchat/ui/drawer_org.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const double _drawerWidth = 320;
const double _drawerHeight = 300;

/// 一个授权根（`rootA` → 标题「项目甲」）下 [rows] 条会话，按时间倒序。
ChatState _state({int rows = 20}) {
  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
  state.rootLabels = const <String, String>{'rootA': '项目甲'};
  state.sessions = [
    for (var i = 0; i < rows; i++)
      DshSession(
        id: 's$i',
        rootId: 'rootA',
        updatedAt: 1000 - i,
        running: false,
        blank: false,
        title: '会话 $i',
      ),
  ];
  return state;
}

Widget _body(ChatState state) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: _drawerWidth,
      height: _drawerHeight,
      child: DrawerOrgBody(
        state: state,
        colors: const DsColors(false),
        groups: state.sessionGroups,
        query: '',
        filter: DrawerFilter.all,
        scope: null,
        showArchived: false,
        archived: const <DshSession>[],
        leading: const <Widget>[],
        selecting: false,
        selected: const <String>{},
        onOpen: (_) {},
        onLongPress: (_) {},
        onToggleSelected: (_) {},
      ),
    ),
  ),
);

void main() {
  testWidgets('分组展开后标题钉顶，滚到组尾也能直接收起', (tester) async {
    await tester.pumpWidget(_body(_state()));
    await tester.pumpAndSettle();

    // 默认折叠：只露前 3 条，组尾给「展开其余 N 条」，还没有「收起」。
    expect(find.text('会话 0'), findsOneWidget);
    expect(find.text('会话 3'), findsNothing);
    expect(find.text('收起'), findsNothing);
    expect(find.text('展开其余 17 条'), findsOneWidget);

    await tester.tap(find.text('展开其余 17 条'));
    await tester.pumpAndSettle();
    expect(find.text('会话 3'), findsOneWidget);
    // 摊开后组尾的那个收起点去掉了：收起的唯一入口在钉顶的标题行上。
    expect(find.text('展开其余 17 条'), findsNothing);

    final listTop = tester.getTopLeft(find.byType(CustomScrollView)).dy;
    final headerBefore = tester.getTopLeft(find.text('项目甲')).dy;

    // 滚到组尾：标题必须还在视口顶端（贴顶），不能跟着滚出去。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    final headerAfter = tester.getTopLeft(find.text('项目甲')).dy;
    expect(headerAfter, closeTo(headerBefore, 0.5));
    expect(headerAfter - listTop, lessThan(40));
    // 组尾那条已经上屏，且在标题下面（标题垫了底色，不会字叠字）。注意别去断言
    // 偏前面的行：SliverList 惰性构建，滚到底后「会话 0」早被卸载了。
    expect(find.text('会话 19'), findsOneWidget);
    expect(tester.getTopLeft(find.text('会话 19')).dy, greaterThan(headerAfter));

    // 直接在标题行上收起：回到前 3 条。
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('会话 3'), findsNothing);
    expect(find.text('展开其余 17 条'), findsOneWidget);
  });

  testWidgets('两条会话的小组没有收起入口，标题也不可点', (tester) async {
    await tester.pumpWidget(_body(_state(rows: 2)));
    await tester.pumpAndSettle();

    expect(find.text('会话 1'), findsOneWidget);
    expect(find.text('收起'), findsNothing);
    expect(find.text('展开其余 1 条'), findsNothing);
    // 不可点 = 标题行外面包的不是 InkWell。
    expect(
      find.ancestor(of: find.text('项目甲'), matching: find.byType(InkWell)),
      findsNothing,
    );
  });
}
