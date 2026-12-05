// 大文本粘贴自动转附件（2026-12-05 用户拍板：8 KB / 200 行）。
//
// 三件事各有测试：① 阈值判定与「插入段识别」是纯函数；② 粘贴进输入条后
// 长文被摘走、留成附件条；③ ChatState 发送时先上传换 receiptId、再按
// `{type:'file', receiptId}` part 发出去（本地回声用「[附件]」占位）。
import 'dart:convert';

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/chat_state.dart';
import 'package:dshchat/ui/composer.dart';
import 'package:dshchat/ui/composer_drafts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假网关：按帧类型作答，记录 `message` 帧的完整 body（含 content parts）。
class _UploadGateway extends GatewayClient {
  _UploadGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<String> frames = [];
  Map<String, dynamic>? sentMessage;

  @override
  bool hasFrame(String kind) => true;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    frames.add(type);
    switch (type) {
      case 'workspaces':
        return <String, dynamic>{
          'workspaces': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'ws-1',
              'title': 'dsh-Chat',
              'rootId': 'root-1',
              'path': 'work',
            },
          ],
        };
      case 'session-create':
        return <String, dynamic>{'sessionId': 'sid-ws'};
      case 'file-upload-open':
        return <String, dynamic>{'uploadId': 'up-1', 'chunkBytes': 4096};
      case 'file-upload-chunk':
        final data = base64Decode(payload['data'] as String);
        final offset = payload['offset'] as int;
        return <String, dynamic>{'nextOffset': offset + data.length};
      case 'file-upload-finish':
        return <String, dynamic>{
          'receiptId': 'rc-1',
          'file': <String, dynamic>{'name': '粘贴-20261205-1330.txt'},
        };
      case 'message':
        sentMessage = payload;
        return <String, dynamic>{'sessionId': 'sid-ws'};
      default:
        return <String, dynamic>{};
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    composerDrafts.clearAllDrafts();
  });

  group('阈值：8 KB / 200 行', () {
    test('字节数按 UTF-8 算，8 KB 是边界（含等号）', () {
      expect(shouldPasteAsFile('a' * (kPasteFileThresholdBytes - 1)), isFalse);
      expect(shouldPasteAsFile('a' * kPasteFileThresholdBytes), isTrue);
    });

    test('中文按 UTF-8 字节算：3000 个汉字（9000 字节）就超阈值', () {
      final text = '字' * 3000;
      expect(utf8.encode(text).length, greaterThan(kPasteFileThresholdBytes));
      expect(shouldPasteAsFile(text), isTrue);
    });

    test('行数是另一条闸门：200 行短行也转', () {
      String lines(int n) => List<String>.generate(n, (i) => 'line $i').join('\n');
      expect(shouldPasteAsFile(lines(kPasteFileThresholdLines - 1)), isFalse);
      expect(shouldPasteAsFile(lines(kPasteFileThresholdLines)), isTrue);
    });

    test('空文本不转', () => expect(shouldPasteAsFile(''), isFalse));
  });

  group('插入段识别', () {
    test('在中间粘贴：只取出粘进来的那段与位置', () {
      final delta = insertedPaste('hello world', 'hello BIG world');
      expect(delta?.text, 'BIG ');
      expect(delta?.at, 6);
    });

    test('在末尾粘贴（最常见）', () {
      final big = 'x' * 9000;
      final delta = insertedPaste('已写的字', '已写的字$big');
      expect(delta?.text, big);
      expect(delta?.at, '已写的字'.length);
    });

    test('删字、整体替换、没变化都不算插入', () {
      expect(insertedPaste('hello world', 'hello'), isNull);
      expect(insertedPaste('abc', 'xyz'), isNull);
      expect(insertedPaste('same', 'same'), isNull);
    });

    test('敲一个字符也是插入（是否转附件由阈值另外判）', () {
      expect(insertedPaste('hello', 'hello!')?.text, '!');
    });
  });

  test('附件名按分钟生成并补零', () {
    expect(pastedFileName(DateTime(2026, 12, 5, 13, 3)), '粘贴-20261205-1303.txt');
  });

  test('容量文案', () {
    expect(fileSizeLabel(900), '900 B');
    expect(fileSizeLabel(3450), '3.4 KB');
    expect(fileSizeLabel(3 * 1024 * 1024), '3.0 MB');
  });

  group('输入条', () {
    Future<void> pumpComposer(
      WidgetTester tester, {
      required void Function(String, List<PromptPart>, List<TextFileDraft>)
      onSendWithFiles,
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              devicePixelRatio: 3.0,
            ),
            child: Scaffold(
              body: Composer(
                colors: DsColors(false),
                onSend: (_) {},
                onSendWithImages: (_, _) {},
                onSendWithFiles: onSendWithFiles,
                onCancel: () {},
                onCommand: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }

    Finder field() => find.descendant(
      of: find.byType(Composer),
      matching: find.byType(TextField),
    );

    testWidgets('粘进一大段：文字被摘出来收成附件，输入框只剩原来那句', (tester) async {
      final sent = <List<TextFileDraft>>[];
      await pumpComposer(
        tester,
        onSendWithFiles: (text, images, files) => sent.add(files),
      );

      await tester.enterText(field(), '先说一句话：');
      await tester.pump();
      final big = List<String>.generate(240, (i) => '第 $i 行').join('\n');
      await tester.enterText(field(), '先说一句话：$big');
      await tester.pump();

      // 输入框里只剩原来那句，长文进附件条。
      expect(
        tester.widget<TextField>(field()).controller?.text,
        '先说一句话：',
      );
      expect(find.textContaining('已转成附件'), findsOneWidget);
      // 附件条上那条（名字 · 容量）；snackbar 里也有一次名字，所以按「.txt · 」认条。
      expect(find.textContaining('.txt · '), findsOneWidget);
      expect(find.byIcon(Icons.insert_drive_file_outlined), findsOneWidget);
    });

    testWidgets('短文本粘贴不转附件', (tester) async {
      await pumpComposer(tester, onSendWithFiles: (_, _, _) {});
      await tester.enterText(field(), '普通一句');
      await tester.pump();
      await tester.enterText(field(), '普通一句，再加一句');
      await tester.pump();

      expect(find.textContaining('已转成附件'), findsNothing);
      expect(find.byIcon(Icons.insert_drive_file_outlined), findsNothing);
      expect(
        tester.widget<TextField>(field()).controller?.text,
        '普通一句，再加一句',
      );
    });
  });

  group('发送', () {
    testWidgets('附件先上传换 receiptId，再作为 file part 发出', (tester) async {
      final gw = _UploadGateway();
      final state = ChatState(gw);
      addTearDown(state.dispose);
      state.pendingLocation = const SessionLocation(
        rootId: 'root-1',
        cwd: 'work',
        label: 'work',
      );

      await state.sendWithFiles('', const [], [
        TextFileDraft(name: '粘贴-a.txt', bytes: utf8.encode('一段长文本')),
      ]);
      await tester.pump();

      // 上传三步走完，且排在建会话之后。
      expect(gw.frames, contains('file-upload-open'));
      expect(gw.frames, contains('file-upload-chunk'));
      expect(gw.frames, contains('file-upload-finish'));
      expect(
        gw.frames.indexOf('file-upload-open'),
        greaterThan(gw.frames.indexOf('session-create')),
      );

      final content = gw.sentMessage?['content'] as List<dynamic>?;
      expect(content, isNotNull);
      expect(content!.last, <String, dynamic>{
        'type': 'file',
        'receiptId': 'rc-1',
      });
      // 纯附件：正文不发文本 part，本地回声用占位（重拉历史时靠它配对）。
      expect(content.length, 1);
      expect(state.messages.last.text, kAttachmentOnlyPlaceholder);
    });

    testWidgets('正文 + 附件：文本 part 在前，file part 在后', (tester) async {
      final gw = _UploadGateway();
      final state = ChatState(gw);
      addTearDown(state.dispose);
      state.pendingLocation = const SessionLocation(
        rootId: 'root-1',
        cwd: 'work',
        label: 'work',
      );

      await state.sendWithFiles('帮我看看', const [], [
        TextFileDraft(name: '粘贴-b.txt', bytes: utf8.encode('日志日志')),
      ]);
      await tester.pump();

      final content = gw.sentMessage?['content'] as List<dynamic>?;
      expect(content, isNotNull);
      expect(content!.first, containsPair('type', 'text'));
      expect(content.last, containsPair('type', 'file'));
      expect(state.messages.last.text, '帮我看看');
    });
  });
}
