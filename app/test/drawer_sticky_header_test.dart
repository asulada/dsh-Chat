// 根目录分组的粘性标题（2026-12-10 用户反馈：「左侧根目录展开后，在当前根目录
// 最上面固定显示，不然太多了，要翻到最下面才能收起」）。
//
// 口径：分组标题做成 `SliverPersistentHeader(pinned: true)`，滚到哪个根目录，
// 那个根目录的标题就停在列表顶端；标题行兼任「收起」入口（整行可点），组尾不
// 再重复留一个收起按钮。
//
// **钉顶的作用域＝本组**（2026-12-10 第二轮真机：「标题没有打开也停在顶部，且
// 每个都在顶部累加，导致对话都没有空间打开了」）：每个分组在 `CustomScrollView`
// 里各自包一层 `SliverMainAxisGroup`，标题的 pinned 只在本组范围内有效，本组滚
// 出视口时标题跟着走；折叠组不钉顶。
//
// 反向核验：把 pinned 改回 `pinned: false`（或把收起入口挪回组尾），本用例的
// 「滚到组尾时标题仍在视口顶部」与「点标题能收起」都会红；去掉分组外层的
// `SliverMainAxisGroup`，第三条用例（折叠组不钉顶、同一刻只有一个标题在顶上）
// 会红。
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

/// 两个授权根各 [rows] 条会话（2026-12-10 第二轮：验证分组之间的钉顶边界）。
ChatState _twoRoots({int rows = 20}) {
  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
  state.rootLabels = const <String, String>{'rootA': '项目甲', 'rootB': '项目乙'};
  state.sessions = [
    for (final root in ['rootA', 'rootB'])
      for (var i = 0; i < rows; i++)
        DshSession(
          id: '$root$i',
          rootId: root,
          updatedAt: 2000 - i,
          running: false,
          blank: false,
          title: '${state.rootLabels[root]} 会话 $i',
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

  // 2026-12-10 第二轮真机反馈：「标题没有打开也停在顶部，且每个都在顶部累加，
  // 导致对话都没有空间打开了」——分组标题必须钉在本组范围内，折叠组根本不钉。
  testWidgets('折叠组标题不钉顶，钉顶的只有正在摊开那一组', (tester) async {
    await tester.pumpWidget(_body(_twoRoots(rows: 20)));
    await tester.pumpAndSettle();

    // 哪些分组标题在视口顶端那一条（钉顶会停在这里）。
    int pinnedCount() => <String>['项目甲', '项目乙']
        .where(
          (l) =>
              find.text(l).evaluate().isNotEmpty &&
              tester.getTopLeft(find.text(l)).dy < 40,
        )
        .length;

    // 全折叠时一路滚下去：不该有任何标题粘在顶上。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(pinnedCount(), 0);

    // 滚回顶，两组都摊开（各 20 条），这样才有足够长度让第一组整组滚出去。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
    await tester.pumpAndSettle();
    final firstTop = tester.getTopLeft(find.text('项目甲')).dy;
    final secondTop = tester.getTopLeft(find.text('项目乙')).dy;
    final firstLabel = firstTop < secondTop ? '项目甲' : '项目乙';
    final secondLabel = firstLabel == '项目甲' ? '项目乙' : '项目甲';
    await tester.tap(find.text('展开其余 17 条').first);
    await tester.pumpAndSettle();
    // 第二组的入口在视口外（SliverList 没建）：滚到列表底（此时它正好在底边）再点。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开其余 17 条').first);
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsNWidgets(2));

    // 回到顶，再滚进第一组：那一组的标题贴着顶（这就是用户要的「固定显示」）。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 1200));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text(firstLabel)).dy, lessThan(40));
    // 但同一刻只能有一个标题在顶上：另一组不许叠上来。
    expect(pinnedCount(), 1);

    // 滚过第一组的组尾：它的标题必须跟着走（不许永远压在顶上），
    // 顶上换成第二组的标题。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
    await tester.pumpAndSettle();
    final gone =
        find.text(firstLabel).evaluate().isEmpty ||
        tester.getTopLeft(find.text(firstLabel)).dy < 0;
    expect(gone, isTrue);
    expect(tester.getTopLeft(find.text(secondLabel)).dy, lessThan(40));
    expect(pinnedCount(), 1);
  });
}
