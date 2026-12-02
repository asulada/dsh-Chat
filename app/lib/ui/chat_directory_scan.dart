/// 目录「读取全部轮次」的服务端扫描（2026-12-02 用户反馈：目录只列已加载
/// 窗口，等于「更早的轮次根本看不见」）。
///
/// 只读：抽取每一轮的用户提问骨架，**不动**正文列表；用户点某一轮时再由
/// 正文列表按需把那一段翻进来。两条路：
/// - [scanSessionQuestions]：桥的 `history-questions` 窄口（首选，一帧拿完）；
/// - [scanSessionTurns]：老桥逐页翻 `history`（`compact: true`）自己筛。
library;

import '../bridge/history_page.dart';
import '../bridge/history_questions.dart';
import 'chat_directory.dart';

/// 走 `history-questions` 窄口（能力位 `history-questions-v1`）把每轮提问拿全。
///
/// 与 [scanSessionTurns] 的分工：**这一条是默认路径**——服务端自己往前翻历史、
/// 只回每轮那句提问（内部每页 200 条 + compact 投影），客户端一帧就拿到几百轮，
/// 不必为抽一句提问把助手正文和工具输出全拉下来。老桥不认这一帧时报
/// `UNKNOWN_TYPE`，调用方回退 [scanSessionTurns]。
///
/// [fetch] 是 `GatewayClient.historyQuestions` 的薄壳（测试里换掉即可）。
/// 服务端一次最多回 `maxQuestions` 条（默认 1000），不够就按它给的
/// `nextBeforeSeq` 续页；[maxPages] 兜住「几千轮的老会话」，不至于把一次
/// 点击变成无上限请求。
Future<List<ChatDirectoryEntry>> scanSessionQuestions({
  required Future<SessionQuestionPage> Function(int? beforeSeq) fetch,
  int? beforeSeq,
  int maxPages = 8,
}) async {
  final out = <ChatDirectoryEntry>[];
  int? cursor = beforeSeq;
  for (var page = 0; page < maxPages; page++) {
    final r = await fetch(cursor);
    for (final q in r.questions) {
      out.add(
        ChatDirectoryEntry(
          rowKey: 'u${q.seq}',
          rowIndex: -1,
          turn: 0,
          preview: chatDirectorySummary(text: q.text, images: q.images),
          at: q.time,
          seq: q.seq,
        ),
      );
    }
    final next = r.nextBeforeSeq;
    // 游标必须真的往前走：服务端若给了原地不动的游标（或自己忽略
    // beforeSeq），照它再问一次就是死循环。
    if (!r.hasMore || next == null) break;
    if (cursor != null && next >= cursor) break;
    cursor = next;
  }
  return out;
}

/// 向服务端把 [beforeSeq] 之前的提问全读一遍（老桥的逐页兜底路径）。
///
/// [fetch] 是 `GatewayClient.history` 的薄壳（测试里换掉即可）。一页 200 条
/// 事件，[maxPages] 兜住「几千轮的老会话」——真到头了返回已扫到的部分，
/// 不至于把一次点击变成无上限的请求。
Future<List<ChatDirectoryEntry>> scanSessionTurns({
  required Future<HistoryPage> Function(int beforeSeq) fetch,
  required int beforeSeq,
  int maxPages = 32,
}) async {
  final out = <ChatDirectoryEntry>[];
  var cursor = beforeSeq;
  for (var page = 0; page < maxPages; page++) {
    final r = await fetch(cursor);
    var earliest = -1;
    for (final m in r.items) {
      final seq = m.seq;
      if (seq < 0) continue; // 本地回执不在服务端的历史里
      if (earliest < 0 || seq < earliest) earliest = seq;
      if (!m.isUser) continue;
      out.add(
        ChatDirectoryEntry(
          rowKey: 'u$seq',
          rowIndex: -1,
          turn: 0,
          preview: chatDirectoryPreview(m),
          at: m.startedAt,
          seq: seq,
        ),
      );
    }
    if (!r.hasMore || earliest <= 0 || earliest >= cursor) break;
    cursor = earliest;
  }
  return out;
}

/// 合并「正文里已加载的」与「服务端扫到的」：按 seq 去重（以已加载那条为准，
/// 它带真的行主键）、升序、重排轮次号；本地回执（seq < 0）永远排在最后。
List<ChatDirectoryEntry> mergeDirectoryEntries(
  List<ChatDirectoryEntry> loaded,
  List<ChatDirectoryEntry> scanned,
) {
  if (scanned.isEmpty) return loaded;
  final server = <int, ChatDirectoryEntry>{};
  for (final e in scanned) {
    if (e.seq >= 0) server[e.seq] = e;
  }
  for (final e in loaded) {
    if (e.seq >= 0) server[e.seq] = e;
  }
  final ordered = server.values.toList()..sort((a, b) => a.seq.compareTo(b.seq));
  final tail = loaded.where((e) => e.seq < 0).toList();
  final all = <ChatDirectoryEntry>[...ordered, ...tail];
  return [
    for (var i = 0; i < all.length; i++)
      ChatDirectoryEntry(
        rowKey: all[i].rowKey,
        rowIndex: all[i].rowIndex,
        turn: i + 1,
        preview: all[i].preview,
        at: all[i].at,
        seq: all[i].seq,
      ),
  ];
}