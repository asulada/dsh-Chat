/// 正文目录单测（2026-12-01）：从行序列抽「每轮提问」，供目录面板列出来。
///
/// 只测纯函数——面板与跳转要真机/集成测，这里保证「列哪几条、摘要怎么写、
/// 时间怎么显示」三条口径不漂。
library;

import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/ui/chat_directory.dart';
import 'package:dshchat/ui/chat_rows.dart';
import 'package:flutter_test/flutter_test.dart';

ChatMessage _user(String text, {int seq = -1, int? at}) =>
    ChatMessage(role: 'user', text: text, seq: seq, startedAt: at);

ChatMessage _assistant(String text, {int seq = 1}) =>
    ChatMessage(role: 'assistant', text: text, seq: seq);

void main() {
  test('只列用户提问：助手正文与过程行不进目录，序号从 1 起', () {
    final rows = <ChatRow>[
      UserRow(_user('第一个问题', seq: 1), index: 0),
      AssistantRow(_assistant('回答一'), index: 1),
      UserRow(_user('第二个问题', seq: 2), index: 2),
      AssistantRow(_assistant('回答二', seq: 3), index: 3),
    ];
    final entries = chatDirectoryEntries(rows);
    expect(entries, hasLength(2));
    expect(entries[0].turn, 1);
    expect(entries[0].rowIndex, 0);
    expect(entries[0].preview, '第一个问题');
    expect(entries[1].turn, 2);
    expect(entries[1].rowIndex, 2);
    expect(entries[1].preview, '第二个问题');
  });

  test('rowIndex 指向该轮首行在行序列里的下标（跳转锚点）', () {
    final rows = <ChatRow>[
      AssistantRow(_assistant('开场白'), index: 0),
      UserRow(_user('问题', seq: 2), index: 1),
    ];
    expect(chatDirectoryEntries(rows).single.rowIndex, 1);
  });

  test('摘要：空白折叠成单个空格，超过 42 字截断加省略号', () {
    expect(chatDirectoryPreview(_user('  第一行\n\n第二行  ')), '第一行 第二行');
    final long = 'あ' * 50;
    final preview = chatDirectoryPreview(_user(long));
    expect(preview, '${'あ' * 42}…');
    expect(preview.length, 43);
  });

  test('摘要：只有图写图数，全空写（空消息）', () {
    final withImage = ChatMessage(
      role: 'user',
      text: '   ',
      images: const [
        ContentImageRef(attachmentId: 'sha256:aa'),
        ContentImageRef(attachmentId: 'sha256:bb'),
      ],
    );
    expect(chatDirectoryPreview(withImage), '［图片 ×2］');
    expect(chatDirectoryPreview(_user('')), '（空消息）');
  });

  test('时间：当天只写时:分，跨天补月-日，缺时间留空', () {
    final now = DateTime(2026, 12, 1, 15, 30);
    final today = DateTime(2026, 12, 1, 9, 5).millisecondsSinceEpoch;
    final older = DateTime(2026, 11, 28, 21, 7).millisecondsSinceEpoch;
    expect(chatDirectoryClock(today, now: now), '09:05');
    expect(chatDirectoryClock(older, now: now), '11-28 21:07');
    expect(chatDirectoryClock(null, now: now), '');
  });
}
