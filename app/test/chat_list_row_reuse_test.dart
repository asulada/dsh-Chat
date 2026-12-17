// 行重用回归（2026-12-17 真机「思考过程中展开思考、调用工具时图片来回加载，
// 正文一跳一跳」）：
// 两段 SliverList 的 delegate 必须挂 `findChildIndexCallback`，否则移位时框架
// 按 index 配对、整行销毁重建——图片 State 重建后重新走占位/解码，高度先塌后弹。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dshchat/bridge/content.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_image.dart';
import 'package:dshchat/ui/chat_list.dart';
import 'package:dshchat/ui/chat_message_items.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/md_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _dotPng =
    'data:image/png;base64,'
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

ChatState _state({required List<ChatMessage> messages}) {
  final state = ChatState(GatewayClient(baseUrl: 'http://127.0.0.1:1'));
  addTearDown(state.dispose);
  state.sessionId = 's1';
  state.messages = messages;
  state.streaming = true;
  return state;
}

Future<void> _pumpList(WidgetTester tester, ChatState state) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.62;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: state,
          builder: (context, _) =>
              ChatList(state: state, colors: DsColors(false)),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
}

void main() {
  testWidgets('新稳定消息落库推后 before 段下标：用户图片行 State 不重建', (
    tester,
  ) async {
    final calls = <String>[];
    final pending = Completer<Uint8List>();
    MessageItem.imageFetcher = (ref) {
      calls.add(ref.cacheKey);
      return pending.future;
    };
    addTearDown(() => MessageItem.imageFetcher = null);

    final state = _state(
      messages: [
        ChatMessage(
          role: 'user',
          text: '看这张图',
          seq: 1,
          images: const [
            ContentImageRef(attachmentId: 'sha256:row-reuse-before'),
          ],
        ),
      ],
    );
    state.streamReasoning = '正在思考';
    state.streamText = '正文已经出来';
    await _pumpList(tester, state);
    // 新行入场淡入会换一次外壳（RowFadeIn），等它结束再取基线。
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(DsChatImage), findsOneWidget);
    final before = tester.state(find.byType(DsChatImage));
    final baseline = calls.length;
    expect(baseline, greaterThanOrEqualTo(1));

    // 又落库一条 assistant 消息：_split 1 → 2，before 段旧行下标整体 +1。
    state.messages = [
      ...state.messages,
      ChatMessage(role: 'assistant', text: '准备调用工具前的一句交代。', seq: 2),
    ];
    state.notifyUi();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    expect(find.byType(DsChatImage), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('a2')), findsOneWidget);
    expect(find.textContaining('准备调用工具', findRichText: true), findsOneWidget);
    expect(identical(before, tester.state(find.byType(DsChatImage))), isTrue);
    expect(calls, hasLength(baseline), reason: '图片 State 若被重建会再调一次 fetcher');
    pending.complete(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    await tester.pump();
  });

  testWidgets('流式思考行消失、流式正文行上移：正文图片 State 不重建', (
    tester,
  ) async {
    DsMarkdownImage.debugResetCaches();
    addTearDown(DsMarkdownImage.debugResetCaches);
    final state = _state(
      messages: [ChatMessage(role: 'user', text: '问题', seq: 1)],
    );
    state.streamReasoning = '正在思考';
    state.streamText = '正文来了\n\n![dot]($_dotPng)';
    await _pumpList(tester, state);

    expect(find.byType(DsMarkdownImage), findsOneWidget);
    expect(find.text('思考'), findsOneWidget);
    final before = tester.state(find.byType(DsMarkdownImage));

    // 思考收尾清空：center 段从 [思考行, 正文行] 变成 [正文行]，下标 1 → 0。
    state.streamReasoning = '';
    state.notifyUi();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    expect(find.text('思考'), findsNothing);
    expect(find.byType(DsMarkdownImage), findsOneWidget);
    expect(
      identical(before, tester.state(find.byType(DsMarkdownImage))),
      isTrue,
    );
  });
}
