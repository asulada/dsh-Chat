/// 二进制帧（`binary-framing-v1`）编解码单测。
///
/// 事实来源：bridge `src/host/binary-framing.ts` 的 64 字节大端头布局与
/// `delta` 负载（`utf8(sessionId) NUL utf8(kind) NUL utf8(index) NUL
/// utf8(turn) NUL utf8(step) NUL text`）。这里的用例守的是「与桥字节级一致」，
/// 不是「往返自洽」——只有后者的话，头和负载同时写错也能通过。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dshchat/bridge/binary_frames.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

/// 取出整帧里的负载（`encodeBinaryDelta` 返回的是包好头的完整帧）。
Uint8List _payloadOf(Uint8List frame) {
  final r = decodeBinaryChunk(frame);
  return (r as BinaryDecodeOk).chunk.payload;
}

BinaryDecodeError? _err(Uint8List bytes) {
  final r = decodeBinaryChunk(bytes);
  return r is BinaryDecodeFail ? r.error : null;
}

void main() {
  const uuid = '3f2504e0-4f89-11d3-9a0c-0305e82c3301';

  group('头布局', () {
    test('编码后长度 = 64 + 负载，且字段落在桥规定的位置', () {
      final payload = _bytes('hello');
      final frame = encodeBinaryChunk(
        kBinaryKindUpload,
        uuid,
        payload,
        sequence: 7,
        index: 2,
        count: 5,
        total: 1234,
        offset: 4096,
      );
      expect(frame.length, kBinaryHeaderBytes + payload.length);
      expect(String.fromCharCodes(frame.sublist(0, 4)), 'DSHB');
      expect(frame[4], kBinaryVersion);
      expect(frame[5], kBinaryKindUpload);
      expect(frame[6], 0); // flags 无 eof
      expect(frame[7], 0);
      final bd = ByteData.sublistView(frame);
      expect(bd.getUint64(8), 7);
      expect(bd.getUint32(16), 2);
      expect(bd.getUint32(20), 5);
      expect(bd.getUint32(24), 1234);
      expect(bd.getUint32(28), payload.length);
      expect(bd.getUint64(48), 4096);
      expect(Uint8List.sublistView(frame, 32, 48), uuidToBytes(uuid));
      expect(Uint8List.sublistView(frame, kBinaryHeaderBytes), payload);
    });

    test('eof 走 flags 的 bit0', () {
      final frame = encodeBinaryChunk(
        kBinaryKindDownload,
        uuid,
        const <int>[],
        sequence: 1,
        eof: true,
      );
      expect(frame[6] & 1, 1);
    });

    test('UUID 往返（16 字节原样，不做分组重排）', () {
      expect(bytesToUuid(uuidToBytes(uuid)), uuid);
    });
  });

  group('解码失败分支', () {
    Uint8List frame({
      int? magic,
      int? version,
      int? flags,
      int? reserved,
      int? size,
      List<int>? id,
    }) {
      final b = encodeBinaryChunk(
        kBinaryKindDelta,
        uuid,
        _bytes('x'),
        sequence: 1,
      );
      if (magic != null) b[0] = magic;
      if (version != null) b[4] = version;
      if (flags != null) b[6] = flags;
      if (reserved != null) b[7] = reserved;
      if (size != null) ByteData.sublistView(b).setUint32(28, size);
      if (id != null) b.setRange(32, 48, id);
      return b;
    }

    test('太短', () => expect(_err(Uint8List(10)), BinaryDecodeError.tooShort));
    test(
      '魔数不对',
      () => expect(_err(frame(magic: 0x58)), BinaryDecodeError.badMagic),
    );
    test(
      '版本不对',
      () => expect(_err(frame(version: 9)), BinaryDecodeError.badVersion),
    );
    test(
      'flags 保留位非零',
      () => expect(_err(frame(flags: 0x80)), BinaryDecodeError.badFlags),
    );
    test(
      '第 7 字节保留位非零',
      () => expect(_err(frame(reserved: 1)), BinaryDecodeError.badReserved),
    );
    test(
      'size 与负载长度不符',
      () => expect(_err(frame(size: 99)), BinaryDecodeError.sizeMismatch),
    );
    test('id 任意 16 字节都解成合法 UUID（桥不校验版本位）', () {
      // 0xFF 全部 → ffffffff-ffff-ffff-ffff-ffffffffffff；增量块用全零 id 占位。
      final r = decodeBinaryChunk(frame(id: List.filled(16, 0xff)));
      expect(r, isA<BinaryDecodeOk>());
      expect(
        (r as BinaryDecodeOk).chunk.id,
        'ffffffff-ffff-ffff-ffff-ffffffffffff',
      );
    });
  });

  group('delta 负载', () {
    test('五段 NUL 分隔 + 正文，正文里的换行与中文原样保留', () {
      const text = '第一行\n第二行 with spaces';
      final payload = encodeBinaryDelta(
        const BinaryDeltaMeta(
          sessionId: 's-1',
          index: 0,
          turn: 3,
          step: 1,
          kind: 'text',
        ),
        text,
        sequence: 1,
      );
      final decoded = decodeBinaryDelta(_payloadOf(payload));
      expect(decoded, isNotNull);
      expect(decoded!.meta.sessionId, 's-1');
      expect(decoded.meta.kind, 'text');
      expect(decoded.meta.turn, 3);
      expect(decoded.meta.step, 1);
      expect(decoded.text, text);
    });

    test('分隔不足五段返回 null（不得抛异常）', () {
      expect(decodeBinaryDelta(_bytes('only')), isNull);
    });

    test('正文为空串可解码', () {
      final payload = encodeBinaryDelta(
        const BinaryDeltaMeta(
          sessionId: 's',
          index: 0,
          turn: 0,
          step: 0,
          kind: 'reasoning',
        ),
        '',
        sequence: 1,
      );
      expect(decodeBinaryDelta(_payloadOf(payload))!.text, '');
    });
  });

  test('整帧往返：encodeBinaryChunk -> decodeBinaryChunk 字段一致', () {
    final frame = encodeBinaryChunk(
      kBinaryKindImage,
      uuid,
      List<int>.generate(300, (i) => i % 256),
      sequence: 1,
      eof: true,
    );
    final r = decodeBinaryChunk(frame);
    expect(r, isA<BinaryDecodeOk>());
    final chunk = (r as BinaryDecodeOk).chunk;
    expect(chunk.kind, kBinaryKindImage);
    expect(chunk.id, uuid);
    expect(chunk.eof, isTrue);
    expect(chunk.payload.length, 300);
    expect(chunk.isImage, isTrue);
  });
}
