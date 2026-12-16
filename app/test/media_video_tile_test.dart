/// 视频块（`DsVideoTile`）的首帧预览与全屏入口：真解码要平台插件，
/// 这里用假的 [VideoPlayerPlatform] 走完控制器初始化/播放/暂停的调用链。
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

Future<MediaSource> _resolve(ContentMediaRef ref) async => MediaSource(
  uri: Uri.parse(
    'http://127.0.0.1:3090/api/v1/roots/r/content?path=clip.mp4',
  ),
);

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: SizedBox(width: 360, child: child))),
);

/// 假播放平台：创建即发 initialized 事件（有画面尺寸与时长），只记调用。
class _FakeVideoPlatform extends VideoPlayerPlatform {
  int _nextId = 1;
  final Map<int, StreamController<VideoEvent>> _events = {};
  final List<String> calls = [];

  /// 基类默认抛 UnimplementedError；video_player 在取平台实例时会同步调它。
  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    final events = StreamController<VideoEvent>();
    _events[id] = events;
    events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 10),
        size: const Size(320, 180),
      ),
    );
    calls.add('create:$id');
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
  Future<void> play(int playerId) async => calls.add('play:$playerId');

  @override
  Future<void> pause(int playerId) async => calls.add('pause:$playerId');

  @override
  Future<void> seekTo(int playerId, Duration position) async =>
      calls.add('seek:$playerId:${position.inMilliseconds}');

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      SizedBox.expand(key: ValueKey('fake-video-${options.playerId}'));
}

void main() {
  testWidgets('不点也自动出首帧预览：暂停态，带播放与全屏按钮', (tester) async {
    final platform = _FakeVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);

    await tester.pumpWidget(
      _host(
        const DsVideoTile(
          block: _ref,
          colors: DsColors(false),
          resolver: _resolve,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('fake-video-1')), findsOneWidget);
    expect(platform.calls, contains('create:1'));
    expect(platform.calls, contains('seek:1:0'));
    expect(
      platform.calls.where((c) => c.startsWith('play')),
      isEmpty,
      reason: '预览只初始化，不自动播放',
    );
    // 画面上一个播放圆钮 + 控制条一个播放图标。
    expect(find.byIcon(Icons.play_arrow), findsNWidgets(2));
    expect(find.byIcon(Icons.fullscreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('播放中点全屏：内嵌先暂停，再进 FullscreenVideoPage', (tester) async {
    final platform = _FakeVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);

    await tester.pumpWidget(
      _host(
        const DsVideoTile(
          block: _ref,
          colors: DsColors(false),
          resolver: _resolve,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 点画面（避开中央播放圆钮叠层）→ 开始播放。
    final video = find.byKey(const ValueKey('fake-video-1'));
    await tester.tapAt(tester.getTopLeft(video) + const Offset(20, 20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(platform.calls, contains('play:1'));
    expect(find.byIcon(Icons.pause), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen), findsOneWidget);

    await tester.tap(find.byIcon(Icons.fullscreen));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(
      platform.calls,
      contains('pause:1'),
      reason: '进全屏前内嵌要先暂停，免得两路同时出声',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FullscreenVideoPage), findsOneWidget);
    expect(platform.calls, containsAll(<String>['create:2', 'play:2']));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
