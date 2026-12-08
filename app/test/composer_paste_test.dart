import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/ui/composer_paste.dart';

void main() {
  group('shouldPasteAsFile', () {
    test('短文本不转', () {
      expect(shouldPasteAsFile('hello'), isFalse);
      expect(shouldPasteAsFile(''), isFalse);
      expect(shouldPasteAsFile('a\nb\nc'), isFalse);
    });

    test('超过 8 KB 转', () {
      expect(shouldPasteAsFile('x' * (8 * 1024 - 1)), isFalse);
      expect(shouldPasteAsFile('x' * (8 * 1024)), isTrue);
    });

    test('超过 200 行转（短行也算）', () {
      final lines = List.filled(199, 'a').join('\n');
      expect(shouldPasteAsFile(lines), isFalse);
      final more = List.filled(200, 'a').join('\n');
      expect(shouldPasteAsFile(more), isTrue);
    });
  });

  group('insertedPaste', () {
    test('中间插入', () {
      final r = insertedPaste('abcd', 'abXYcd');
      expect(r, isNotNull);
      expect(r!.text, 'XY');
      expect(r.at, 2);
    });

    test('末尾追加', () {
      final r = insertedPaste('ab', 'abXYZ');
      expect(r!.text, 'XYZ');
      expect(r.at, 2);
    });

    test('替换选择区视为插入（新文本更长）', () {
      final r = insertedPaste('aOLDb', 'aNEWERb');
      expect(r!.text, 'NEWER');
      expect(r.at, 1);
    });

    test('删除或不变返回 null', () {
      expect(insertedPaste('abc', 'ab'), isNull);
      expect(insertedPaste('abc', 'abc'), isNull);
    });
  });

  test('pastedFileName 固定格式', () {
    expect(pastedFileName(DateTime(2026, 12, 8, 21, 45)), '粘贴-20261208-2145.txt');
  });

  test('attachmentSizeLabel', () {
    expect(attachmentSizeLabel(512), '512 B');
    expect(attachmentSizeLabel(1536), '1.5 KB');
    expect(attachmentSizeLabel(2 * 1024 * 1024), '2.0 MB');
  });
}
