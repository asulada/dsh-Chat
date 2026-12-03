/// 分信道头（`split-channels-v1`）单测：解析与出站头形状。
///
/// 事实来源：bridge `src/host/mobile-channel.ts`——
/// 头 `X-DSH-Channel`，值只认 `control` / `conversation`，
/// 缺省或任何别的写法（含大写）都退化成 **legacy**（收全部帧）。
/// 客户端必须与这个口径一致：把 `CONTROL` 当 control 会让老桥/边界版本
/// 静默降级成 legacy 而我们按 control 行为推理，出现「推送丢了」的假 bug。
library;

import 'package:dshchat/bridge/mobile_channel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parse', () {
    test('缺省 / 空 / 空白 → legacy', () {
      expect(MobileChannel.parse(null), MobileChannel.legacy);
      expect(MobileChannel.parse(''), MobileChannel.legacy);
      expect(MobileChannel.parse('   '), MobileChannel.legacy);
    });

    test('control / conversation 精确匹配', () {
      expect(MobileChannel.parse('control'), MobileChannel.control);
      expect(MobileChannel.parse('conversation'), MobileChannel.conversation);
    });

    test('大小写与未知值一律退化成 legacy', () {
      expect(MobileChannel.parse('CONTROL'), MobileChannel.legacy);
      expect(MobileChannel.parse('Control'), MobileChannel.legacy);
      expect(MobileChannel.parse('legacy'), MobileChannel.legacy);
      expect(MobileChannel.parse('foo'), MobileChannel.legacy);
    });

    test('前后空白被裁掉后仍能匹配', () {
      expect(MobileChannel.parse(' control '), MobileChannel.control);
    });
  });

  group('headers', () {
    test('legacy 不带头（老桥看到陌生头可能拒绝连接）', () {
      expect(MobileChannel.legacy.sendsHeader, isFalse);
      expect(MobileChannel.legacy.headers, isEmpty);
    });

    test('control / conversation 带 X-DSH-Channel', () {
      expect(MobileChannel.control.headers, {'X-DSH-Channel': 'control'});
      expect(
        MobileChannel.conversation.headers,
        {'X-DSH-Channel': 'conversation'},
      );
    });
  });
}
