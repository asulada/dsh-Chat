/// 视频初始化看门狗：原生 `initialize()` 既不 READY 也不报错时（2026-12-26
/// 真机「点视频名一直转圈」），不能永远挂着——超时弃掉这条控制器换直连地址。
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:dshchat/bridge/media.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/media_fullscreen.dart';
import 'package:dshchat/ui/media_player.dart';
import 'package:dshchat/ui/media_video_tile.dart';

const _ref = ContentMediaRef(
  mediaType: 'video/mp4',
  path: 'D:/ai/out/clip.mp4',
  name: 'clip.mp4',
);

final _local = Uri.parse('http://127.0.0.1:55634/v/1');
final _upstream = Uri.parse(
  'http://10.0.0.2:3090/api/v1/roots/r/content?path=clip.mp4',
);

MediaSource _proxied() => MediaSource(
  uri: _local,
  direct: MediaSource(
    uri: _upstream,
    headers: const {'Authorization': 'Bearer t'},
  ),
);

/// 假平台：[hang] 命中的 playerId 创建后**永不发 initialized**（模拟原生挂住）。
class _FakeVideoPlatform extends VideoPlayerPlatform {
  _FakeVideoPlatform({bool Function(int id)? hang})
    : _hang = hang ?? ((_) => false);

  final bool Function(int id) _hang;
  int _nextId = 1;
  final Map<int, StreamController<VideoEvent>> _events = {};
  final List<String> created = [];
  final List<String> calls = [];

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    final events = StreamController<VideoEvent>();
    _events[id] = events;
    created.add(options.dataSource.uri ?? '');
    calls.add('create:$id');
    if (!_hang(id)) {
      events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 10),
          size: const Size(320, 180),
        ),
      );
    }
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      _events[playerId]?.stream ?? const Stream<VideoEvent>.empty();

  @override
  Future<void> dispose(int playerId) async {
    calls.add('dispose:$playerId');
    await _events.remove(playerId)?.close();
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      SizedBox.expand(key: ValueKey('fake-video-${options.playerId}'));
}

void _install(_FakeVideoPlatform platform) {
  final previous = VideoPlayerPlatform.instance;
  VideoPlayerPlatform.instance = platform;
  addTearDown(() => VideoPlayerPlatform.instance = previous);
}

void main() {
  testWidgets('代理地址初始化超时：弃掉它，改直连并成功', (tester) async {
    final platform = _FakeVideoPlatform(hang: (id) => id == 1);
    _install(platform);

    final future = openMediaController(
      _proxied(),
      label: 'clip.mp4',
      allowPlatformView: true,
    );
    await tester.pump(const Duration(seconds: 11));
    // 若 dispose 自己也卡住，2s 看门狗到点后才会换直连地址。
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    final controller = await future;

    expect(platform.created, [_local.toString(), _upstream.toString()],
        reason: '超时后不再等第一条，直接换直连');
    expect(
      platform.calls.where((c) => c == 'create:3'),
      isEmpty,
      reason: '超时不是解码失败：不该据此换 platformView',
    );
    expect(controller.dataSource, _upstream.toString());
    expect(controller.httpHeaders['Authorization'], 'Bearer t');
    // 假平台的单订阅流在 fake-async 里 cancel 不会自然完成，不等它。
    unawaited(controller.dispose());
    await tester.pump();
  });

  testWidgets('代理与直连都超时：抛 TimeoutException，不留永远转圈', (tester) async {
    final platform = _FakeVideoPlatform(hang: (_) => true);
    _install(platform);

    final future = openMediaController(
      _proxied(),
      label: 'clip.mp4',
      allowPlatformView: true,
    );
    Object? error;
    unawaited(
      future.then<void>((_) {}, onError: (Object e) => error = e),
    );
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();

    expect(error, isA<TimeoutException>());
    expect(platform.created, [_local.toString(), _upstream.toString()],
        reason: '两条都试过、都超时，不会无限转圈');
  });

  testWidgets('预览还在加载时点视频名：直接进全屏，不原地干等', (tester) async {
    final platform = _FakeVideoPlatform();
    _install(platform);
    final gate = Completer<MediaSource>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: DsVideoTile(
                block: _ref,
                colors: const DsColors(false),
                resolver: (_) => gate.future,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('video-tile-box')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(FullscreenVideoPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
