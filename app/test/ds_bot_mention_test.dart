/// DS Bot `@` 提及逻辑单测（纯函数，不依赖网络）。
library;

import 'package:dshchat/bridge/ds_bot.dart';
import 'package:dshchat/ui/ds_bot_mention.dart';
import 'package:flutter_test/flutter_test.dart';

DsBotInfo _bot(String id, String name, {String role = '', String color = ''}) =>
    DsBotInfo(
      id: id,
      name: name,
      role: role,
      color: color,
      sessionId: null,
      model: '',
      instructions: '',
      brief: '',
      waiting: '',
      raw: const <String, dynamic>{},
    );

void main() {
  final bots = <DsBotInfo>[
    _bot('b1', '王的替身', role: 'Chief of Staff'),
    _bot('b2', 'A', role: 'A'),
  ];

  group('detectMentionQuery', () {
    test('行首 @ 触发，query 为空', () {
      final q = detectMentionQuery('@', 1);
      expect(q, isNotNull);
      expect(q!.start, 0);
      expect(q.query, '');
    });

    test('@后带过滤词', () {
      final q = detectMentionQuery('你好 @王', 5);
      expect(q, isNotNull);
      expect(q!.start, 3);
      expect(q.query, '王');
    });

    test('空格后 @ 触发；词中间的 @ 不触发', () {
      expect(detectMentionQuery('a @b', 4), isNotNull);
      expect(detectMentionQuery('a@b', 3), isNull);
    });

    test('@ 后遇空白（已提交）不再触发', () {
      final q = detectMentionQuery('@王 ', 4);
      // 光标前是空格，向上找到 '@王' 段之前的断点；'@王 ' 的 @ 后面到光标含空格 → 不触发。
      expect(q, isNull);
    });

    test('光标不在末尾只认光标前的片段', () {
      expect(detectMentionQuery('@王后面', 2), isNotNull);
      expect(detectMentionQuery('@王后面', 2)!.query, '王');
    });
  });

  group('applyMention', () {
    test('把 @query 替换为 @Name 并保留后续文本', () {
      final q = detectMentionQuery('请 @王 处理', 4)!;
      expect(applyMention('请 @王 处理', q, '@王的替身 '), '请 @王的替身  处理');
    });
  });

  group('dsMentionCandidates', () {
    test('私聊列其他 bot（排除自己），不含所有人', () {
      final rows = dsMentionCandidates(
        bots: bots,
        isRoom: false,
        members: const <String>[],
        query: '',
        everyoneLabel: '所有人',
        selfId: 'b1',
      );
      expect(rows.length, 1);
      expect(rows.first.label, 'A');
      expect(rows.first.insert, '@A ');
    });

    test('私聊 @查询过滤名字', () {
      final rows = dsMentionCandidates(
        bots: bots,
        isRoom: false,
        members: const <String>[],
        query: 'a',
        everyoneLabel: '所有人',
        selfId: 'b1',
      );
      expect(rows.map((r) => r.label), contains('A'));
    });

    test('群聊列成员（按 members 顺序）+ 所有人', () {
      final rows = dsMentionCandidates(
        bots: bots,
        isRoom: true,
        members: const <String>['b1', 'b2'],
        query: '',
        everyoneLabel: '所有人',
      );
      expect(rows.length, 3);
      expect(rows[0].label, '王的替身');
      expect(rows[1].label, 'A');
      expect(rows[2].everyone, isTrue);
      expect(rows[2].insert, '@所有人 ');
    });

    test('群聊所有人：英文环境插 @everyone', () {
      final rows = dsMentionCandidates(
        bots: bots,
        isRoom: true,
        members: const <String>['b1', 'b2'],
        query: '',
        everyoneLabel: 'Everyone',
      );
      expect(rows.last.insert, '@Everyone ');
    });

    test('群聊仅一个成员时不显示所有人', () {
      final rows = dsMentionCandidates(
        bots: bots,
        isRoom: true,
        members: const <String>['b1'],
        query: '',
        everyoneLabel: '所有人',
      );
      expect(rows.length, 1);
      expect(rows.any((r) => r.everyone), isFalse);
    });
  });
}
