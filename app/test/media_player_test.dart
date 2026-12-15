import 'package:flutter_test/flutter_test.dart';
import 'package:dshchat/ui/media_player.dart';

/// 播放器里唯一值得单测的部分是**地址拼装与平台闸门**：
/// 真正的解码要平台插件，单测环境里没有实现（init 会抛 MissingPluginException）。
void main() {
  group('mediaContentUri', () {
    test('尾斜杠被剥掉，拼接成 content 端点', () {
      final uri = mediaContentUri('http://192.168.1.9:3090/', 'root-1', 'docs/a.mp4');
      expect(uri.path, '/api/v1/roots/root-1/content');
      expect(uri.queryParameters['path'], 'docs/a.mp4');
      expect(uri.toString(), 'http://192.168.1.9:3090/api/v1/roots/root-1/content?path=docs%2Fa.mp4');
    });

    test('没有尾斜杠时不多出双斜杠', () {
      final uri = mediaContentUri('http://127.0.0.1:3090', 'r', 'a.webm');
      expect(uri.toString(), 'http://127.0.0.1:3090/api/v1/roots/r/content?path=a.webm');
    });

    test('相对路径里的空格与中文被编码', () {
      final uri = mediaContentUri('https://x.example', 'r', '视频/第一段 1.mp4');
      expect(uri.queryParameters['path'], '视频/第一段 1.mp4');
      expect(uri.toString(), contains('%E8%A7%86%E9%A2%91'));
      expect(uri.toString(), contains('%201.mp4'));
    });

    test('rootId 也作为路径段编码（不能原样塞斜杠）', () {
      final uri = mediaContentUri('http://h:1', 'a/b', 'x.mp4');
      expect(uri.path, '/api/v1/roots/a%2Fb/content');
    });
  });

  group('inlineVideoSupported', () {
    test('Android + 有解析器 → 内嵌播放', () {
      expect(inlineVideoSupported('android', hasResolver: true), isTrue);
    });

    test('Android 但没有解析器 → 退回文件行', () {
      expect(inlineVideoSupported('android', hasResolver: false), isFalse);
    });

    test('鸿蒙 / iOS 也内嵌，桌面不内嵌', () {
      expect(inlineVideoSupported('ohos', hasResolver: true), isTrue);
      expect(inlineVideoSupported('ios', hasResolver: true), isTrue);
      for (final os in ['macos', 'linux', 'windows']) {
        expect(inlineVideoSupported(os, hasResolver: true), isFalse, reason: os);
      }
    });
  });
}
