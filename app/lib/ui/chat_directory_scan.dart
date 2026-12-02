/// 目录「读取全部轮次」的服务端扫描（2026-12-02 用户反馈：目录只列已加载
/// 窗口，等于「更早的轮次根本看不见」）。
///
/// 只读：按 `beforeSeq` 往前翻页，抽每一轮的用户提问骨架，**不动**正文列表；
/// 用户点某一轮时再由正文列表按需把那一段翻进来。
library;

import '../bridge/history_page.dart';
import 'chat_directory.dart';

/// 向服务端把 [beforeSeq] 之前的提问全读一遍。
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