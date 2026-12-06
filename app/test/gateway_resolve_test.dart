/// `GET /api/v1/roots/resolve` 应答解析（`ResolvedFile.fromJson`）。
///
/// 2026-12-06 真机：正文图片一直停在「取图中…」，日志里是
/// `_TypeError: type 'double' is not a subtype of type 'int?'` —— 桥把 Node 的
/// `stat.mtimeMs`（带小数的毫秒）原样发出来，而客户端按 openapi 的 `integer` 直接
/// `as int?`。这里钉住「数字字段收 num、绝不为类型抛异常」。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/gateway_rest.dart';

void main() {
  test('modifiedAt / size 带小数也收（桥发的是 stat.mtimeMs）', () {
    final f = ResolvedFile.fromJson(const {
      'rootId': 'r1',
      'path': 'shots/a.png',
      'kind': 'file',
      'size': 43607.0,
      'modifiedAt': 1796516878223.6611,
      'contentType': 'image/png',
    });
    expect(f.rootId, 'r1');
    expect(f.path, 'shots/a.png');
    expect(f.size, 43607);
    expect(f.modifiedAt, 1796516878223);
    expect(f.contentType, 'image/png');
  });

  test('可空字段缺失或为 null 时留空，字符串数字也认', () {
    final f = ResolvedFile.fromJson(const {
      'rootId': 'r2',
      'path': 'a.txt',
      'kind': 'file',
      'size': null,
      'modifiedAt': '1700000000000',
      'contentType': null,
    });
    expect(f.size, isNull);
    expect(f.modifiedAt, 1700000000000);
    expect(f.contentType, isNull);
  });
}
