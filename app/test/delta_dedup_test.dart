// 文本增量双路去重（桥 2026-12-03 起 text 增量同时发二进制块 + JSON 事件）。
//
// 真机依据：华为 JEF-AN20 + 桥 2.21 实测，`reply with exactly: ok` 渲染成 `okok`，
// 18 轮长回答里「第 18/20 轮」渲染成「第 18/20第 18/20 轮」——每段文本整段翻倍。
// 桥 ws-event-bridge.ts:160-172 注释写明「文本事件照旧投递…客户端按需取其一」，
// 且 ws-handler.ts:1248 的 sendDeltaBinaryFrame 不判能力位、对每条连接无条件下发。
import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/delta_dedup.dart';

void main() {
  test('未见过二进制增量时，JSON 文本增量照常应用', () {
    final a = DeltaSourceArbiter();
    expect(a.binaryTextActive, isFalse);
    expect(a.acceptJsonDelta('text'), isTrue);
  });

  test('见过二进制文本增量后，JSON 文本增量被丢弃', () {
    final a = DeltaSourceArbiter();
    a.onBinaryText();
    expect(a.binaryTextActive, isTrue);
    expect(a.acceptJsonDelta('text'), isFalse);
  });

  test('非文本 kind 不受影响（推理/工具调用不做二进制化）', () {
    final a = DeltaSourceArbiter();
    a.onBinaryText();
    expect(a.acceptJsonDelta('reasoning'), isTrue);
    expect(a.acceptJsonDelta('tool-call'), isTrue);
    expect(a.acceptJsonDelta('tool-call-end'), isTrue);
    // 未知 kind 也放行，由上层按老契约忽略
    expect(a.acceptJsonDelta('whatever'), isTrue);
  });

  test('onBinaryText 恒返回 true（这条本身要应用）', () {
    final a = DeltaSourceArbiter();
    expect(a.onBinaryText(), isTrue);
    expect(a.onBinaryText(), isTrue);
  });

  test('binaryCopied 标记：没见过二进制也照样丢弃（确定性路径）', () {
    final a = DeltaSourceArbiter();
    expect(a.acceptJsonDelta('text', binaryCopied: true), isFalse);
  });

  test('binaryCopied 标记优先于 kind：任何 kind 都丢弃这条复本', () {
    final a = DeltaSourceArbiter();
    expect(a.acceptJsonDelta('reasoning', binaryCopied: true), isFalse);
  });

  test('无标记时行为不变（老桥兼容）', () {
    final a = DeltaSourceArbiter();
    expect(a.acceptJsonDelta('text', binaryCopied: false), isTrue);
    a.onBinaryText();
    expect(a.acceptJsonDelta('text', binaryCopied: false), isFalse);
  });

  test('reset 后回到「走 JSON」状态（重连口径）', () {
    final a = DeltaSourceArbiter();
    a.onBinaryText();
    expect(a.acceptJsonDelta('text'), isFalse);
    a.reset();
    expect(a.binaryTextActive, isFalse);
    expect(a.acceptJsonDelta('text'), isTrue);
  });
}
