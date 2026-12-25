// 引用发送回归（2026-12-24 用户反馈）：
// 1) 只引用、不输入正文也能点发送键，发出的是拼好的引用块；
// 2) 切换会话 / 新建对话时清掉未发送的引用，不带到另一个会话。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/app_settings.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_page_composer.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:dshchat/ui/quote_preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ReadyGateway extends GatewayClient {
  _ReadyGateway() : super(baseUrl: 'http://127.0.0.1:1');

  @override
  GatewayState get currentState => GatewayState.ready;
}

class _RecordingState extends ChatState {
  _RecordingState() : super(_ReadyGateway());

  final List<String> sent = <String>[];

  @override
  Future<void> send(
    String text, {
    List<PromptPart>? imageParts,
    List<TextAttachment>? textFiles,
  }) async {
    sent.add(text);
  }
}

DshSession _session(String id) => DshSession(
  id: id,
  rootId: 'root',
  updatedAt: 1,
  running: false,
  blank: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appSettings.setBusySendMode(BusySendMode.queue);
  });

  testWidgets('只有引用没有正文时发送键可用，点按发出引用块', (tester) async {
    final state = _RecordingState();
    state.sessionId = 's-a'; // 已有会话：不走新会话的目录 sheet
    state.quoteFrom(QuoteTarget.selection('原文'));
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => buildChatComposer(
              context: context,
              state: state,
              colors: DsColors(false),
              composerKey: GlobalKey<ComposerState>(),
              activity: null,
              todoDock: null,
              onAppCommand: (_) {},
              onPickModel: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await tester.pump();

    expect(state.sent, ['> 引用（正文）：原文']);
    expect(state.quote, isNull);
  });

  test('openSession 切到别的会话清掉引用', () async {
    final gw = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = ChatState(gw);
    state.quoteFrom(QuoteTarget.selection('别带走'));
    await state.openSession(_session('s-b'));
    expect(state.quote, isNull);
    state.dispose();
    gw.dispose();
  });

  test('newChat 新对话不继承引用', () async {
    final gw = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    final state = ChatState(gw);
    state.quoteFrom(QuoteTarget.selection('别带走'));
    await state.newChat();
    expect(state.quote, isNull);
    state.dispose();
    gw.dispose();
  });
}
