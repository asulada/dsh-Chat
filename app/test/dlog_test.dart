/// 诊断日志的两个纯判据：窗口内重复抑制 + 超限只留尾部。
///
/// 对应 companion PITFALLS「诊断日志噪音」：每帧同步写、无去重/轮转/上限，
/// 真机上把真正的现场挤出视野，`run-as cat` 整份还会卡住。
library;

import 'dart:convert';
import 'dart:io';

import 'package:dshchat/bridge/dlog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 11, 20, 9, 0, 0);

  test('同一条消息在窗口内重复 → 抑制；换了内容或过了窗口 → 照写', () {
    expect(DshLog.shouldSuppress('a', 'a', t0, t0.add(const Duration(seconds: 1))),
        isTrue);
    expect(DshLog.shouldSuppress('b', 'a', t0, t0.add(const Duration(seconds: 1))),
        isFalse, reason: '内容不同必须写（哪怕只差一个字符）');
    expect(DshLog.shouldSuppress('a', 'a', t0, t0.add(const Duration(seconds: 3))),
        isFalse, reason: '过了窗口要写，否则「一直在重复」这件事没人知道');
    expect(DshLog.shouldSuppress('a', null, null, t0), isFalse,
        reason: '第一次出现必须写');
    // 边界：正好等于窗口不算重复（`<` 而不是 `<=`，避免抖动时全被吞）
    expect(DshLog.shouldSuppress('a', 'a', t0, t0.add(DshLog.dedupeWindow)),
        isFalse);
  });

  test('超限裁剪对齐到行首、保留的不超过上限（按字节算）', () {
    final content = List.generate(500, (i) => 'line $i ${'x' * 20}').join('\n');
    final bytes = utf8.encode(content);
    expect(DshLog.trimByteOffset(bytes, bytes.length), 0, reason: '没超不动');
    final offset = DshLog.trimByteOffset(bytes, 1000);
    expect(offset, greaterThan(0));
    expect(bytes.length - offset, lessThanOrEqualTo(1000));
    expect(bytes[offset - 1], 0x0A, reason: '必须从整行开头保留，别留半行');
    expect(DshLog.trimByteOffset(utf8.encode('abc'), 0), 0,
        reason: 'limit<=0 视为不裁剪');
  });

  test('中文日志按字节裁：2 万汉字（60 KB）不会被当成「没超」', () {
    // 2026-12-04：原先按 UTF-16 码元跟 2 MiB 比，中文永远够不到门槛 →
    // 既不裁剪，还每写一行把整份读出来重写。
    final line = '${'中' * 40}\n';
    final bytes = utf8.encode(line * 500); // ~60 KB
    expect(bytes.length, greaterThan(60000));
    final offset = DshLog.trimByteOffset(bytes, 20000);
    expect(offset, greaterThan(0), reason: '超了 20 KB 就必须裁');
    expect(bytes.length - offset, lessThanOrEqualTo(20000));
    expect(bytes[offset - 1], 0x0A, reason: '裁口对齐到行首，别切半个汉字');
    expect(utf8.decode(bytes.sublist(offset)).startsWith('中'), isTrue);
  });

  test('剪贴板留量够看：copyMaxBytes 在系统上限之内', () {
    expect(DshLog.copyMaxBytes, lessThanOrEqualTo(512 * 1024));
    expect(DshLog.copyMaxBytes, greaterThanOrEqualTo(64 * 1024));
  });

  test('清理日志：清完只剩一行会话分隔，且去重状态一起复位', () {
    final dir = Directory.systemTemp.createTempSync('dshlog_clear');
    final path = '${dir.path}/dsh.log';
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    DshLog.init(path);
    for (var i = 0; i < 20; i++) {
      DshLog.w('line $i ${'y' * 40}');
    }
    expect(DshLog.byteCount(), greaterThan(1000));

    expect(DshLog.clear(), isTrue);
    expect(DshLog.byteCount(), lessThan(200), reason: '清空后只剩会话分隔');
    expect(DshLog.tailText(), contains('---- session '));
    expect(DshLog.tailText(), isNot(contains('line 19')), reason: '旧内容必须没了');

    // 去重状态复位：清空前最后一条正好被抑制时，清空后同一条仍要写进去。
    expect(DshLog.clear(), isTrue, reason: '连续清空是幂等的');
    DshLog.w('after clear');
    final text = DshLog.tailText();
    expect(text.split('after clear').length, 2, reason: '同一条消息只有一份');
    expect(text, contains('after clear'));
  });
}
