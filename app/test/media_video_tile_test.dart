/// 视频块（`DsVideoTile`）的首帧预览与全屏入口：真解码要平台插件，
/// 这里用假的 [VideoPlayerPlatform] 走完控制器初始化/播放/暂停的调用链。
library;

import 'dart:async';

import 'package:flutter/services.dart';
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
  uri: Uri.parse('http://127.0.0.1:3090/api/v1/roots/r/content?path=clip.mp4'),
);

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(child: SizedBox(width: 360, child: child)),
  ),
);

/// 假播放平台：创建即发 initialized 事件（有画面尺寸与时长），只记调用。
class _FakeVideoPlatform extends VideoPlayerPlatform {
  _FakeVideoPlatform({this.size = const Size(320, 180)});

  final Size size;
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
        size: size,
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

  testWidgets('视频加载态与成图共用固定 260×180 盒子，整块高度不变', (tester) async {
    final platform = _FakeVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final gate = Completer<MediaSource>();
    await tester.pumpWidget(
      _host(
        DsVideoTile(
          block: _ref,
          colors: const DsColors(false),
          resolver: (ref) => gate.future,
        ),
      ),
    );
    await tester.pump();
    final box = find.byKey(const ValueKey('video-tile-box'));
    expect(tester.getSize(box), const Size(260, 180));
    final loadingHeight = tester.getSize(find.byType(DsVideoTile)).height;

    gate.complete(
      MediaSource(
        uri: Uri.parse(
          'http://127.0.0.1:3090/api/v1/roots/r/content?path=clip.mp4',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fake-video-1')), findsOneWidget);
    expect(tester.getSize(box), const Size(260, 180));
    expect(
      tester.getSize(find.byType(DsVideoTile)).height,
      loadingHeight,
      reason: '占位预留与成图同形的控制条，初始化完总高不跳',
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('播放中点全屏：复用同一条流，不再重新下载/建第二个解码器', (tester) async {
    final platform = _FakeVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final methodCalls = <MethodCall>[];
    final systemUiCalls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      methodCalls.add(call);
      return null;
    });
    const systemUiChannel = MethodChannel('dsh/system_ui');
    messenger.setMockMethodCallHandler(systemUiChannel, (call) async {
      systemUiCalls.add(call);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(systemUiChannel, null);
    });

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

    final before = platform.calls.length;
    await tester.tap(find.byIcon(Icons.fullscreen));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FullscreenVideoPage), findsOneWidget);
    expect(
      ModalRoute.of(tester.element(find.byType(FullscreenVideoPage)))
          ?.transitionDuration,
      DsMotion.fabFade,
      reason: '全屏转场用短淡入，不用默认 300ms 页面切换',
    );
    final entered = platform.calls.skip(before).toList();
    expect(
      entered.where((c) => c.startsWith('create')).toList(),
      isEmpty,
      reason: '全屏复用内嵌控制器，不许再起第二个解码器/重新拉流',
    );
    expect(entered, isNot(contains('pause:1')), reason: '同一控制器进全屏不暂停');
    expect(entered, isNot(contains('seek:1:0')), reason: '不重头起播，续着播');
    final orientation = methodCalls
        .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
        .toList();
    expect(orientation, isNotEmpty);
    expect((orientation.first.arguments as List).cast<String>(), [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ], reason: '320x180 的横向视频要切横屏');
    expect(systemUiCalls, isNotEmpty, reason: '测试默认平台是 Android');
    expect(systemUiCalls.last.method, 'setFullscreen');
    expect(
      (systemUiCalls.last.arguments as Map)['enabled'],
      true,
      reason: '进入全屏立即隐藏系统栏（targetSdk 36 走原生通道）',
    );

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FullscreenVideoPage), findsNothing);
    expect(
      platform.calls.skip(before),
      contains('pause:1'),
      reason: '退出全屏后停在内嵌',
    );
    expect(
      (systemUiCalls.last.arguments as Map)['enabled'],
      false,
      reason: '退出全屏恢复系统栏',
    );
    expect(
      methodCalls
          .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
          .last
          .arguments,
      hasLength(4),
      reason: '退出全屏恢复四个方向',
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('全屏按视频方向选竖屏', (tester) async {
    final platform = _FakeVideoPlatform(size: const Size(180, 320));
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final methodCalls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      methodCalls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: FullscreenVideoPage(
          block: _ref,
          resolver: _resolve,
          colors: DsColors(false),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    final orientation = methodCalls
        .where((c) => c.method == 'SystemChrome.setPreferredOrientations')
        .toList();
    expect((orientation.first.arguments as List).cast<String>(), [
      'DeviceOrientation.portraitUp',
    ], reason: '180x320 的纵向视频要切竖屏');
  });

  testWidgets('Android 全屏走原生系统栏通道（targetSdk 36 忽略旧 Flutter 标志）', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('dsh/system_ui');
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await applyFullscreenSystemUi(true, androidNative: true);
    await applyFullscreenSystemUi(false, androidNative: true);
    expect(calls.map((c) => c.method).toList(), [
      'setFullscreen',
      'setFullscreen',
    ]);
    expect(calls.map((c) => (c.arguments as Map)['enabled']).toList(), [
      true,
      false,
    ], reason: '进入隐藏、退出恢复系统栏');
  });

  testWidgets('非 Android 全屏走 Flutter SystemChrome 隐藏/恢复系统栏', (tester) async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await applyFullscreenSystemUi(true, androidNative: false);
    await applyFullscreenSystemUi(false, androidNative: false);
    await tester.pump();
    final modes = calls
        .where((c) => c.method == 'SystemChrome.setEnabledSystemUIMode')
        .map((c) => c.arguments)
        .toList();
    expect(modes, ['SystemUiMode.immersiveSticky', 'SystemUiMode.edgeToEdge']);
  });

  testWidgets('全屏播放中 3 秒收起控制层：点中间暂停/继续，点两侧切显隐', (tester) async {
    final platform = _FakeVideoPlatform();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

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

    // 先让内嵌点按起播，再点全屏。
    final video = find.byKey(const ValueKey('fake-video-1'));
    await tester.tapAt(tester.getTopLeft(video) + const Offset(20, 20));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tap(find.byIcon(Icons.fullscreen));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FullscreenVideoPage), findsOneWidget);

    double titleOpacity() {
      final fade = find.ancestor(
        of: find.text('clip.mp4'),
        matching: find.byType(AnimatedOpacity),
      );
      expect(fade, findsOneWidget);
      return tester.widget<AnimatedOpacity>(fade).opacity;
    }

    expect(titleOpacity(), 1);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 250));
    expect(titleOpacity(), 0, reason: '播放 3 秒后标题/进度条自动收起');

    final before = platform.calls.length;
    final rect = tester.getRect(video);
    // 点画面两侧：只把控制层叫回来，不暂停。
    await tester.tapAt(rect.center + Offset(rect.width * 0.35, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(titleOpacity(), 1, reason: '点两侧只把控制层叫回来');
    expect(
      platform.calls.skip(before).where((c) => c.startsWith('pause')),
      isEmpty,
      reason: '点两侧不暂停',
    );

    // 点画面中间：暂停；暂停时控制层保持可见。
    await tester.tapAt(rect.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(platform.calls.skip(before), contains('pause:1'));
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 250));
    expect(titleOpacity(), 1, reason: '暂停时控制层不自动收起');

    // 再点中间：继续播放，3 秒后控制层重新收起。
    final afterPause = platform.calls.length;
    await tester.tapAt(rect.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(platform.calls.skip(afterPause), contains('play:1'));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 250));
    expect(titleOpacity(), 0, reason: '继续播放后控制层再次自动收起');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('全屏加载转圈在整屏正中心', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FullscreenVideoPage(
          block: _ref,
          resolver: (_) => Completer<MediaSource>().future,
          colors: DsColors(false),
        ),
      ),
    );
    await tester.pump();
    final spinner = find.byType(CircularProgressIndicator);
    expect(spinner, findsOneWidget);
    final view = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(
      tester.getCenter(spinner),
      Offset(view.width / 2, view.height / 2),
      reason: '转圈要在整屏正中心，不被顶栏挤偏',
    );
  });
}
