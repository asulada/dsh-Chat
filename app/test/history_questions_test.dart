/// `history-questions` 窄口（每轮用户提问）单测（2026-12-02）。
///
/// 三条口径不能漂：
/// 1. 模型与桥的 wire 形状对齐（round-trip + 坏条目丢弃）；
/// 2. 帧调用只发一帧、参数原样透传、老桥被拒时把错误抛给调用方回落；
/// 3. 扫回来的条目摘要跟正文里那条**同一份规则**（[chatDirectorySummary]）。
library;

import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/ui/chat_directory.dart';
import 'package:dshchat/ui/chat_directory_scan.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只实现 request 的假网关（不连网络，同 `mobile_ws_first_test.dart` 的写法）。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<({String type, Map<String, dynamic> payload})> requests = [];
  final Map<String, Map<String, dynamic> Function(Map<String, dynamic>)>
  replies = {};

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    requests.add((type: type, payload: Map<String, dynamic>.from(payload)));
    final reply = replies[type];
    if (reply == null) {
      throw RequestException('UNKNOWN_TYPE', 'unknown frame $type');
    }
    return reply(payload);
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) => request(type, payload);
}

Map<String, dynamic> _reply({
  required List<Map<String, dynamic>> questions,
  bool hasMore = false,
  int? nextBeforeSeq,
  int scannedPages = 1,
}) => <String, dynamic>{
  'sessionId': 's1',
  'questions': questions,
  'hasMore': hasMore,
  'nextBeforeSeq': ?nextBeforeSeq,
  'scannedPages': scannedPages,
};

SessionQuestionPage _page(
  List<SessionQuestion> questions, {
  bool hasMore = false,
  int? nextBeforeSeq,
}) => SessionQuestionPage(
  sessionId: 's1',
  questions: questions,
  hasMore: hasMore,
  nextBeforeSeq: nextBeforeSeq,
  scannedPages: 1,
);

SessionQuestion _q(int seq, String text, {int images = 0, int? time}) =>
    SessionQuestion(seq: seq, text: text, images: images, time: time);

void main() {
  group('SessionQuestion', () {
    test('round-trip：字段原样往返（含 images / truncated）', () {
      final before = SessionQuestion(
        seq: 42,
        text: '帮我把这张图转成 png',
        time: 1793674522511,
        images: 2,
        truncated: true,
      );
      final after = SessionQuestion.fromJson(before.toJson());
      expect(after.seq, before.seq);
      expect(after.text, before.text);
      expect(after.time, before.time);
      expect(after.images, before.images);
      expect(after.truncated, isTrue);
    });

    test('缺时间（服务端写 0）归一成 null，不回 1970 年', () {
      final q = SessionQuestion.fromJson(<String, dynamic>{
        'seq': 7,
        'time': 0,
        'text': '只有文字',
      });
      expect(q.time, isNull);
      expect(q.images, 0);
      expect(q.truncated, isFalse);
      // 写回去仍是 0（桥的 wire 就是这么约定的）
      expect(q.toJson()['time'], 0);
    });

    test('坏条目丢弃：seq 缺失/为负、正文与图都空', () {
      final list = SessionQuestion.listFrom(<dynamic>[
        {'seq': 3, 'text': '好的'},
        {'seq': -1, 'text': '本地回执不该出现在这里'},
        {'text': '没有 seq'},
        {'seq': 4, 'text': '   '},
        {'seq': 5, 'text': '', 'images': 1},
        'not a map',
        null,
      ]);
      expect(list.map((q) => q.seq).toList(), [3, 5]);
      expect(list.last.images, 1);
    });
  });

  group('SessionQuestionPage', () {
    test('解析应答：questions / hasMore / 游标 / 页数', () {
      final page = SessionQuestionPage.fromJson(
        _reply(
          questions: <Map<String, dynamic>>[
            {'seq': 9, 'time': 1, 'text': '一'},
            {'seq': 12, 'time': 2, 'text': '二'},
          ],
          hasMore: true,
          nextBeforeSeq: 9,
          scannedPages: 3,
        ),
      );
      expect(page.sessionId, 's1');
      expect(page.questions.map((q) => q.seq).toList(), [9, 12]);
      expect(page.hasMore, isTrue);
      expect(page.nextBeforeSeq, 9);
      expect(page.scannedPages, 3);
    });

    test('字段缺席按「没有更多」处理，不当成坏数据', () {
      final page = SessionQuestionPage.fromJson(<String, dynamic>{});
      expect(page.questions, isEmpty);
      expect(page.hasMore, isFalse);
      expect(page.nextBeforeSeq, isNull);
      expect(page.scannedPages, 0);
      expect(page.sessionId, '');
    });
  });

  group('GatewayClient.historyQuestions', () {
    test('只发一帧、参数原样透传、应答解析成模型', () async {
      final gw = _FakeGateway();
      gw.supportedFrames = const ['history-questions'];
      gw.replies['history-questions'] = (_) => _reply(
        questions: <Map<String, dynamic>>[
          {'seq': 4, 'time': 1700000000000, 'text': '第一句'},
        ],
      );

      final page = await gw.historyQuestions(
        's1',
        beforeSeq: 40,
        maxQuestions: 500,
        maxPages: 10,
      );

      expect(gw.requests.single.type, 'history-questions');
      expect(gw.requests.single.payload, <String, dynamic>{
        'sessionId': 's1',
        'beforeSeq': 40,
        'maxQuestions': 500,
        'maxPages': 10,
      });
      expect(page.questions.single.text, '第一句');
    });

    test('可选参数不给就不发（服务端用自己的默认值）', () async {
      final gw = _FakeGateway();
      gw.supportedFrames = const ['history-questions'];
      gw.replies['history-questions'] = (_) => _reply(questions: const []);
      await gw.historyQuestions('s1');
      expect(gw.requests.single.payload, <String, dynamic>{'sessionId': 's1'});
    });

    test('老桥不认 → UNKNOWN_TYPE 抛给调用方（回落判据靠它）', () async {
      final gw = _FakeGateway();
      await expectLater(
        gw.historyQuestions('s1'),
        throwsA(
          isA<RequestException>().having((e) => e.code, 'code', 'UNKNOWN_TYPE'),
        ),
      );
    });
  });

  group('scanSessionQuestions', () {
    test('把提问转成目录条目：rowKey / 摘要 / 时间 / seq', () async {
      final entries = await scanSessionQuestions(
        fetch: (_) async => _page([
          _q(3, '  第一行\n\n第二行  ', time: 1700000000000),
          _q(8, '', images: 2, time: 1700000500000),
        ]),
        beforeSeq: 99,
      );
      expect(entries, hasLength(2));
      expect(entries[0].rowKey, 'u3');
      expect(entries[0].seq, 3);
      expect(entries[0].rowIndex, -1);
      expect(entries[0].preview, '第一行 第二行');
      expect(entries[0].at, 1700000000000);
      expect(entries[1].preview, '［图片 ×2］');
    });

    test('按 nextBeforeSeq 续页，直到 hasMore 为假', () async {
      final calls = <int?>[];
      final entries = await scanSessionQuestions(
        fetch: (cursor) async {
          calls.add(cursor);
          if (cursor == 99) {
            return _page([_q(90, '新')], hasMore: true, nextBeforeSeq: 90);
          }
          if (cursor == 90) {
            return _page([_q(80, '旧')], hasMore: true, nextBeforeSeq: 80);
          }
          return _page([_q(70, '更旧')]);
        },
        beforeSeq: 99,
      );
      expect(calls, [99, 90, 80]);
      expect(entries.map((e) => e.seq).toList(), [90, 80, 70]);
    });

    test('游标不往前走就停（服务端原地打转不能变成死循环）', () async {
      var calls = 0;
      final entries = await scanSessionQuestions(
        fetch: (_) async {
          calls += 1;
          return _page([_q(5, 'x')], hasMore: true, nextBeforeSeq: 99);
        },
        beforeSeq: 99,
      );
      expect(calls, 1);
      expect(entries, hasLength(1));
    });

    test('maxPages 兜住几千轮的老会话', () async {
      var calls = 0;
      await scanSessionQuestions(
        fetch: (cursor) async {
          calls += 1;
          final seq = 100 - calls;
          return _page([_q(seq, 'q$seq')], hasMore: true, nextBeforeSeq: seq);
        },
        beforeSeq: 100,
        maxPages: 3,
      );
      expect(calls, 3);
    });

    test('hasMore 但没给游标 → 直接停（不再问一次同样的范围）', () async {
      var calls = 0;
      await scanSessionQuestions(
        fetch: (_) async {
          calls += 1;
          return _page([_q(2, 'x')], hasMore: true);
        },
        beforeSeq: 50,
      );
      expect(calls, 1);
    });
  });

  group('摘要规则只有一份', () {
    test('窄口条目与正文里那条消息摘要一致', () {
      final message = ChatMessage(
        role: 'user',
        text: '  第一行\n\n第二行  ',
        seq: 7,
      );
      expect(
        chatDirectorySummary(text: message.text, images: message.images.length),
        chatDirectoryPreview(message),
      );
      final long = 'あ' * 50;
      expect(
        chatDirectorySummary(text: long),
        chatDirectoryPreview(ChatMessage(role: 'user', text: long)),
      );
      expect(chatDirectorySummary(text: '  ', images: 3), '［图片 ×3］');
      expect(chatDirectorySummary(text: ''), '（空消息）');
    });
  });
}
