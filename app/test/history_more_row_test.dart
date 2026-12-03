// 「加载更早消息」入口的反馈与缓存纪律（2026-12-03 真机反馈）。
//
// 用户原话：「更早消息点击后，没有任何反应，过一会才加载，让人不知道有没有点击」。
// 两个根因：①行级缓存把 `loadingOlder` 的变化挡在缓存外面，按钮永远停在旧样子；
// ②点下去到第一页回来之间没有可见等待态。这里各钉一条。

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_row_view.dart';
import 'package:dshchat/ui/chat_rows.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _colors = DsColors(false);

Widget _host({required bool loading, VoidCallback? onLoad}) => MaterialApp(
  home: Scaffold(
    body: HistoryMoreButton(
      loading: loading,
      onLoad: onLoad ?? () {},
      colors: _colors,
    ),
  ),
);

void main() {
  test('HistoryMoreRow 外观随状态变，不能进行级缓存', () {
    expect(const HistoryMoreRow().cacheable, isFalse);
  });

  testWidgets('未加载时是按钮，点一下回调一次', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(_host(loading: false, onLoad: () => tapped++));

    expect(find.text('加载更早消息'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.text('加载更早消息'));
    await tester.pump();

    expect(tapped, 1);
  });

  testWidgets('加载中立刻换成转圈 + 说明，按钮消失（防重复点击）', (tester) async {
    await tester.pumpWidget(_host(loading: true));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('正在加载更早消息…'), findsOneWidget);
    expect(find.text('加载更早消息'), findsNothing);
  });

  testWidgets('同一个 widget 从「未加载」翻到「加载中」立刻可见', (tester) async {
    await tester.pumpWidget(_host(loading: false));
    expect(find.text('加载更早消息'), findsOneWidget);

    await tester.pumpWidget(_host(loading: true));
    await tester.pump();

    expect(find.text('正在加载更早消息…'), findsOneWidget);
  });
}
