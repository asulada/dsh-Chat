/// 文本增量的**双路去重**（桥 2026-12-03 的二进制增量副本）。
///
/// 事实来源：dsh-remote-bridge `src/host/ws-event-bridge.ts:160-172` 的 fanOut——
/// 对 `chat.message.delta`（`kind==='text'`）桥会**同时**投递两条：
/// 一条裸字节块（`encodeBinaryDelta`，先发）、一条原样 JSON 事件（后发）。
/// 桥侧注释写明「客户端按需取其一，两条路径不互相依赖」，
/// 且 `sendDeltaBinaryFrame`（`src/host/ws-handler.ts:1248-1255`）**不判能力位**、
/// 对每条连接无条件下发。
///
/// 客户端如果两条都接，每段文本会**原样翻倍**（真机实测：`ok` 渲染成 `okok`，
/// 长回答里「第 18/20 轮」渲染成「第 18/20第 18/20 轮」）。
///
/// 桥 2026-12-03 晚起对**已发二进制副本**的那条文本事件加 `data.binaryCopied: true`
/// （`ws-event-bridge.ts` fanOut），客户端见到这个标记就**确定性丢弃**——这是首选路径。
///
/// 标记之外还留一层**自适应**兜底，而不是查能力位（老桥没有这个标记）：
/// - 桥对同一条 delta 先发二进制、后发 JSON，所以「已收到过二进制文本增量」
///   就是「这条连接的二进制通道确实在用」；
/// - 此后同连接的 JSON 文本增量一律丢弃；非文本 kind（reasoning / tool-call）
///   桥**不做**二进制化，必须继续走 JSON，不能一起丢；
/// - 未见过二进制增量的连接（老桥、或桥没开二进制）照旧走 JSON，不受影响。
///
/// 为什么不用 `binary-framing-v1` 能力位判：能力位说的是「客户端会不会解二进制」，
/// 不等价于「桥这一版对这条连接真的发了二进制副本」；自适应判定按实际收到的帧来，
/// 两种桥、开关中途变化都不会错位。
library;

/// 一条连接上的文本增量来源仲裁。
class DeltaSourceArbiter {
  bool _sawBinaryText = false;

  /// 是否已经收到过二进制编码的文本增量（即二进制通道在用）。
  bool get binaryTextActive => _sawBinaryText;

  /// 收到一条二进制文本增量：登记并返回 true（调用方照常应用这条）。
  bool onBinaryText() {
    _sawBinaryText = true;
    return true;
  }

  /// 收到一条 JSON 事件里的增量：返回 true 表示可以应用。
  ///
  /// [kind] 是 `MessageDelta.kind`（'text' / 'reasoning' / 'tool-call' / …）。
  /// [binaryCopied] 是事件上的 `data.binaryCopied`：桥明确告知「这一份已用二进制块
  /// 发过」，此时无论见过没见过二进制都丢弃（确定性，不依赖到达顺序）。
  bool acceptJsonDelta(String kind, {bool binaryCopied = false}) {
    if (binaryCopied) return false;
    if (_sawBinaryText && kind == 'text') return false;
    return true;
  }

  /// 重连/换连接时重置（新连接要重新观察）。
  void reset() {
    _sawBinaryText = false;
  }
}
