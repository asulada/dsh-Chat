/// 正文目录单测（2026-12-01）：从行序列抽「每轮提问」，供目录面板列出来。
///
/// 只测纯函数——面板与跳转要真机/集成测，这里保证「列哪几条、摘要怎么写、
/// 时间怎么显示」三条口径不漂。
library;

import 'package:dshchat/bridge/models.dart';
import 'package:dshchat/ui/chat_directory.dart';
import 'package:dshchat/ui/chat_directory_scan.dart';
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

  test('条目带行主键：跳转认它，下标漂了也指不错行', () {
    final rows = <ChatRow>[
      UserRow(_user('第一个问题', seq: 7), index: 0),
      AssistantRow(_assistant('回答'), index: 1),
    ];
    final entry = chatDirectoryEntries(rows).single;
    // ChatRow.key 对已落库消息是 'u<seq>'，临时消息是 'pu<identityHashCode>'。
    expect(entry.rowKey, rows[0].key);
    expect(entry.rowKey, 'u7');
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

  test('估值：center 锚定的列表里，越旧的行越往负方向（2026-12-02 修「点哪条都跳底部」）', () {
    // 历史在负方向，maxScrollExtent 只有底部那一小段（这里取 0 模拟「正好在底」）。
    expect(
      estimateRowOffset(index: 0, rowCount: 3, minExtent: -1000, maxExtent: 0),
      -1000,
    );
    expect(
      estimateRowOffset(index: 1, rowCount: 3, minExtent: -1000, maxExtent: 0),
      -500,
    );
    expect(
      estimateRowOffset(index: 2, rowCount: 3, minExtent: -1000, maxExtent: 0),
      0,
    );
  });

  test('估值：单行/空列表直接落到底部', () {
    expect(
      estimateRowOffset(index: 0, rowCount: 1, minExtent: -120, maxExtent: 0),
      0,
    );
    expect(
      estimateRowOffset(index: 0, rowCount: 0, minExtent: -120, maxExtent: 0),
      0,
    );
  });

  test('估值：底部还能往下滚时，最新一条落到 maxExtent', () {
    // 跟 bot 打招呼 / 输入区上方留白会让底部也有可滚余量，最新一条应在最底。
    expect(
      estimateRowOffset(index: 2, rowCount: 3, minExtent: -1000, maxExtent: 40),
      40,
    );
  });

  test('条目带来源：服务端有 seq，本地回执 seq 为 -1', () {
    final rows = <ChatRow>[
      UserRow(_user('远端提问', seq: 7), index: 0),
      UserRow(_user('本地回执'), index: 1),
    ];
    final entries = chatDirectoryEntries(rows);
    expect(entries.map((e) => e.seq).toList(), [7, -1]);
    expect(entries[0].fromServer, isTrue);
    expect(entries[1].fromServer, isFalse);
  });

  test('合并扫描结果：按 seq 去重升序重排轮次，本地回执留在最后', () {
    final loaded = <ChatDirectoryEntry>[
      ChatDirectoryEntry(
        rowKey: 'u9',
        rowIndex: 0,
        turn: 1,
        preview: '第九轮',
        seq: 9,
      ),
      ChatDirectoryEntry(
        rowKey: 'pu1',
        rowIndex: 1,
        turn: 2,
        preview: '本地回执',
        seq: -1,
      ),
    ];
    final scanned = <ChatDirectoryEntry>[
      ChatDirectoryEntry(
        rowKey: 'u9',
        rowIndex: -1,
        turn: 0,
        preview: '第九轮（扫描）',
        seq: 9,
      ),
      ChatDirectoryEntry(
        rowKey: 'u3',
        rowIndex: -1,
        turn: 0,
        preview: '第三轮',
        seq: 3,
      ),
    ];
    final merged = mergeDirectoryEntries(loaded, scanned);
    expect(merged.map((e) => e.seq).toList(), [3, 9, -1]);
    expect(merged.map((e) => e.turn).toList(), [1, 2, 3]);
    // 已加载那条优先（它带真的行主键）
    expect(merged[1].rowKey, 'u9');
    expect(merged[1].preview, '第九轮');
  });

  test('合并：没扫过就原样返回', () {
    final loaded = <ChatDirectoryEntry>[
      ChatDirectoryEntry(
        rowKey: 'u1',
        rowIndex: 0,
        turn: 1,
        preview: 'x',
        seq: 1,
      ),
    ];
    expect(identical(mergeDirectoryEntries(loaded, const []), loaded), isTrue);
  });
}
