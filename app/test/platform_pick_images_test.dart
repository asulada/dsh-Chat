// 多选相册的平台通道（2026-12-08）：`DshPlatform.pickImages` 的解析口径。
//
// 原生侧三种返回形状：null（取消）、数组（每项 {path,name,mediaType} 或
// {error}）、异常（插件缺失 → null）。这里用 mock 通道把三种都过一遍。

import 'package:dshchat/bridge/platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('dsh/platform');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('取消返回 null', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    expect(await DshPlatform.pickImages(), isNull);
  });

  test('按勾选顺序解析、跳过没有 path 的条目、保留 error', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickImages');
      expect((call.arguments as Map)['limit'], 6);
      return <Map<String, String>>[
        {'path': '/c/a.jpg', 'name': 'a.jpg', 'mediaType': 'image/jpeg'},
        {'error': '图片超过 8MB 上限'},
        {'path': '/c/b.png', 'name': 'b.png', 'mediaType': 'image/png'},
        {'path': ''},
      ];
    });
    final out = await DshPlatform.pickImages();
    expect(out, isNotNull);
    expect(out!.length, 3);
    expect(out[0]['path'], '/c/a.jpg');
    expect(out[1]['error'], '图片超过 8MB 上限');
    expect(out[2]['path'], '/c/b.png');
  });

  test('limit 透传给原生（按剩余空位）', () async {
    var seen = -1;
    messenger.setMockMethodCallHandler(channel, (call) async {
      seen = (call.arguments as Map)['limit'] as int;
      return <Map<String, String>>[];
    });
    await DshPlatform.pickImages(limit: 2);
    expect(seen, 2);
  });

  test('平台异常回 null（不抛到界面）', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });
    expect(await DshPlatform.pickImages(), isNull);
  });
}
