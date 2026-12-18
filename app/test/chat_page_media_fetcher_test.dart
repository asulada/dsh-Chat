/// 2026-12-18 真机反馈「思考过程中展开思考/工具调用，图片和视频来回闪」：
/// ChatPage 每次状态通知都重赋媒体下载器闭包，同一文件便重取清空字节。
/// 这里钉住：思考流式通知不换闭包（换会话/网关才换）。
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_message_items.dart';
import 'package:dshchat/ui/chat_page.dart';
import 'package:dshchat/ui/chat_state.dart';

class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final _events = StreamController<GatewayEvent>.broadcast();

  @override
  Stream<GatewayEvent> get events => _events.stream;

  @override
  Stream<GatewayState> get state => const Stream<GatewayState>.empty();

  @override
  bool sendRawFrame(Map<String, dynamic> frame) => true;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    switch (type) {
      case 'sessions':
        return {
          'sessions': [
            {
              'id': 's1',
              'rootId': '',
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
              'running': false,
              'blank': false,
              'title': '测试会话',
            },
          ],
        };
      case 'workspaces':
        return <String, Object?>{
          'workspaces': <Object?>[],
          'pinnedSessionIds': <Object?>[],
        };
      case 'history':
        return {'events': <dynamic>[], 'hasMore': false};
      default:
        return <String, dynamic>{};
    }
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);

  void close() => _events.close();
}

void main() {
  testWidgets('思考流式每帧通知：不重赋图片/媒体/视频解析闭包', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final gateway = _FakeGateway();
    final state = ChatState(gateway)..sessionId = 's1';
    addTearDown(() {
      state.dispose();
      gateway.close();
    });
    final oldImage = MessageItem.imageFetcher;
    final oldMedia = MessageItem.mediaFetcher;
    final oldSource = MessageItem.mediaSourceResolver;
    addTearDown(() {
      MessageItem.imageFetcher = oldImage;
      MessageItem.mediaFetcher = oldMedia;
      MessageItem.mediaSourceResolver = oldSource;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ChatPage(
          state: state,
          colors: const DsColors(false),
          onOpenSettings: () {},
        ),
      ),
    );
    await tester.pump();
    final imageFetcher = MessageItem.imageFetcher;
    final mediaFetcher = MessageItem.mediaFetcher;
    final sourceResolver = MessageItem.mediaSourceResolver;
    expect(imageFetcher, isNotNull);
    expect(mediaFetcher, isNotNull);
    expect(sourceResolver, isNotNull);

    for (var i = 0; i < 3; i++) {
      state.streamReasoning = '思考中 $i';
      state.streamText = '正文 $i';
      state.notifyUi();
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(
      identical(MessageItem.imageFetcher, imageFetcher),
      isTrue,
      reason: '同一会话的思考通知不该换图片下载器',
    );
    expect(
      identical(MessageItem.mediaFetcher, mediaFetcher),
      isTrue,
      reason: '同一会话的思考通知不该换媒体下载器（会清空图片字节重取）',
    );
    expect(
      identical(MessageItem.mediaSourceResolver, sourceResolver),
      isTrue,
      reason: '同一会话的思考通知不该换视频解析器',
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
