/// 「只列每轮用户提问」的窄口：帧 `history-questions`（能力位
/// `history-questions-v1`，bridge 2026-12-02 起）。
///
/// 协议事实来源（dsh-remote-bridge）：
/// - 客户端帧 `{type:'history-questions', sessionId, beforeSeq?, maxQuestions?,
///   maxPages?}`，服务端回 `kind:'history-questions'`（asyncapi.yaml 的
///   `MobileClientFrame` / `MobileServerFrame` 两段说明）；
/// - 应答 `data: {sessionId, questions: [{seq, time, text, images?, truncated?}],
///   hasMore, nextBeforeSeq?, scannedPages}`：服务端自己按 `sessions.history`
///   往前翻（内部每页 200 条 + compact 投影），只留**真提问**
///   （`user/message` 且 `data.source.kind` 缺省或 `user`，注入的
///   runtime-context / skill-catalog / time-context 都不算）。
/// - `time` 是 epoch ms，服务端缺时间写 0；`text` 已按码位截到 200 字，
///   `images` 是纯图提问的部件数。
///
/// 与 HITL 的 `questions` 帧（`questions.dart`，agent 问用户、带 callId 要作答）
/// **不是一回事**：名字像，方向相反。这一帧是只读的目录窄口。
library;

/// 能力位名（bridge `src/host/capabilities.ts`）。
const String historyQuestionsCapability = 'history-questions-v1';

/// 帧名（`hello.frames` 里声明才可用；老桥回 `UNKNOWN_TYPE`）。
const String historyQuestionsFrame = 'history-questions';

/// 一轮用户提问（`data.questions[]` 的一项）。
class SessionQuestion {
  const SessionQuestion({
    required this.seq,
    required this.text,
    this.time,
    this.images = 0,
    this.truncated = false,
  });

  factory SessionQuestion.fromJson(Map<String, dynamic> json) {
    final images = json['images'] is int ? json['images'] as int : 0;
    final time = json['time'];
    return SessionQuestion(
      seq: json['seq'] is int ? json['seq'] as int : -1,
      text: json['text'] is String ? json['text'] as String : '',
      // 服务端缺时间写 0 → 归一成 null：目录的时间列要「留空」，
      // 不能画成 1970 年。
      time: time is int && time > 0 ? time : null,
      images: images > 0 ? images : 0,
      truncated: json['truncated'] == true,
    );
  }

  /// 该提问的 user/message 事件 seq（≥0）。目录用它去重、跳动时按 seq 比对。
  final int seq;

  /// 提问正文（服务端已按码位截到 200 字；空白原样保留，展示前再折叠）。
  final String text;

  /// epoch ms；服务端没给时间时为 null。
  final int? time;

  /// 纯图提问的图片数（`image` / `media` 部件）；纯文字提问为 0。
  final int images;

  /// 服务端截断过（原文超过 200 字）。
  final bool truncated;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'seq': seq,
    'time': time ?? 0,
    'text': text,
    if (images > 0) 'images': images,
    if (truncated) 'truncated': true,
  };

  /// 归一化 `questions[]`：坏条目（seq 缺失/为负、正文与图都为空）直接丢，
  /// 不能让一条脏数据把整份目录读失败。
  static List<SessionQuestion> listFrom(Object? raw) {
    if (raw is! List) return const <SessionQuestion>[];
    final out = <SessionQuestion>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final question = SessionQuestion.fromJson(Map<String, dynamic>.from(item));
      if (question.seq < 0) continue;
      if (question.text.trim().isEmpty && question.images == 0) continue;
      out.add(question);
    }
    return out;
  }

  @override
  String toString() =>
      'SessionQuestion(seq: $seq, images: $images, '
      'text: ${text.length} chars)';
}

/// `history-questions` 的整份应答：升序提问列表 + 续页游标。
class SessionQuestionPage {
  const SessionQuestionPage({
    required this.questions,
    this.sessionId = '',
    this.hasMore = false,
    this.nextBeforeSeq,
    this.scannedPages = 0,
  });

  factory SessionQuestionPage.fromJson(Map<String, dynamic> json) =>
      SessionQuestionPage(
        sessionId: json['sessionId'] is String
            ? json['sessionId'] as String
            : '',
        questions: SessionQuestion.listFrom(json['questions']),
        hasMore: json['hasMore'] == true,
        // 续页游标：`hasMore` 为真才带；拿它当下一页的 beforeSeq。
        nextBeforeSeq: json['nextBeforeSeq'] is int
            ? json['nextBeforeSeq'] as int
            : null,
        scannedPages: json['scannedPages'] is int
            ? json['scannedPages'] as int
            : 0,
      );

  /// 服务端核对回来的会话 id（老桥缺字段时为空串，调用方按自己那份走）。
  final String sessionId;
  final List<SessionQuestion> questions;

  /// 更早的提问还没取完（服务端翻到了硬上限或客户端要的条数上限）。
  final bool hasMore;

  /// 下一页从哪往前（排他：回 seq 严格更小的那些）。
  final int? nextBeforeSeq;

  /// 服务端这次内部翻了几页（每页 200 条事件），用于日志与「慢」的归因。
  final int scannedPages;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'sessionId': sessionId,
    'questions': [for (final q in questions) q.toJson()],
    'hasMore': hasMore,
    if (nextBeforeSeq != null) 'nextBeforeSeq': nextBeforeSeq,
    'scannedPages': scannedPages,
  };
}
