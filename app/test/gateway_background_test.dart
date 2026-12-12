// 前后台切换（2026-12-12 真机）：「切到后台再回来，总是显示重新连接，后台没有
// 保持网络吗」——后台 socket 被冻结后既没关也没人写，等它被发现时退避已爬到 30s，
// 用户回来看到的「连接中」其实是在干等那个定时器。
//
// 口径：后台不接力重连（suspendForBackground / _backgrounded），回到前台立刻
// 确认或重建（wakeFromBackground）。两例分别覆盖：
// ① 掉线后已排好 1s 退避 → 进后台要掐掉它，回前台立刻连；
// ② 后台期间连接被对端收走 → 不许再排重连，回前台立刻连。
import 'dart:async';
import 'dart:io';

import 'package:dshchat/bridge/gateway.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('掉线后进后台：掐掉已排的退避，回前台立刻连', () async {
    var accepted = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      accepted += 1;
      final ws = await WebSocketTransformer.upgrade(req);
      await ws.close(1000, 'bye');
    });

    final gw = GatewayClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      connectTimeout: const Duration(milliseconds: 500),
      helloTimeout: const Duration(milliseconds: 500),
    )..token = 't0k3n';
    final states = <GatewayState>[];
    final sub = gw.state.listen(states.add);
    addTearDown(() async {
      await sub.cancel();
      gw.dispose();
      await server.close(force: true);
    });

    await expectLater(gw.connect(), throwsA(isA<RequestException>()));
    expect(accepted, 1);

    // 掉线后网关自己排了一次 1s 退避重连：进后台必须把它掐掉。
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gw.suspendForBackground();
    await Future<void>.delayed(const Duration(milliseconds: 20)); // 状态流是异步投递
    expect(
      states.last,
      GatewayState.closed,
      reason: '后台不连就别显示「连接中」',
    );

    final before = accepted;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(accepted, before, reason: '后台期间一次都不该连');

    // 回前台：立刻连（原先是等 1s→30s 的退避）。
    unawaited(gw.wakeFromBackground());
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(accepted, greaterThan(before), reason: '回前台要立刻重连，不等退避');
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('后台期间连接被收走：不排重连，回前台立刻连', () async {
    var accepted = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      accepted += 1;
      final ws = await WebSocketTransformer.upgrade(req);
      // 升级后晾一会儿再关：模拟「切后台那一秒连接被系统收走」。
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await ws.close(1000, 'bye');
    });

    final gw = GatewayClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      connectTimeout: const Duration(seconds: 2),
      helloTimeout: const Duration(seconds: 2),
    )..token = 't0k3n';
    final states = <GatewayState>[];
    final sub = gw.state.listen(states.add);
    addTearDown(() async {
      await sub.cancel();
      gw.dispose();
      await server.close(force: true);
    });

    gw.suspendForBackground(); // 先退后台，再让连接被收走
    await expectLater(gw.connect(), throwsA(isA<RequestException>()));
    expect(accepted, 1);

    // 后台里掉线：_onDown 会调 _scheduleReconnect，必须被 _backgrounded 挡住。
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(accepted, 1, reason: '后台期间掉线不该排重连');
    expect(states.last, GatewayState.closed);

    unawaited(gw.wakeFromBackground());
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(accepted, 2, reason: '回前台要立刻重连');

  }, timeout: const Timeout(Duration(seconds: 20)));

  // 2026-12-12 真机：「切换回来要重新连接，看着让人心急」——回前台那几秒是过渡，
  // 顶栏该说「恢复连接…」。这个信号只在真的去重建连接时出现，落到 ready/开始等
  // 退避就必须撤掉，别一直挂着「恢复中」骗人。
  test('回前台重建连接期间 isResuming 为真，一落定就撤', () async {
    var accepted = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      accepted += 1;
      final ws = await WebSocketTransformer.upgrade(req);
      await ws.close(1000, 'bye');
    });

    final gw = GatewayClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      connectTimeout: const Duration(milliseconds: 300),
      helloTimeout: const Duration(milliseconds: 300),
    )..token = 't0k3n';
    addTearDown(() async {
      gw.dispose();
      await server.close(force: true);
    });

    expect(gw.isResuming, isFalse, reason: '平时不该有这个过渡态');

    await expectLater(gw.connect(), throwsA(isA<RequestException>()));
    gw.suspendForBackground();
    expect(gw.isResuming, isFalse, reason: '后台不连，谈不上恢复');

    unawaited(gw.wakeFromBackground());
    expect(gw.isResuming, isTrue, reason: '回前台正在重建连接：这是过渡，不是故障');

    // 对端立刻关：这次重建注定失败，落回退避后过渡态必须撤掉。
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(accepted, greaterThan(1), reason: '回前台要真的去连');
    expect(gw.isResuming, isFalse, reason: '开始等退避就不是「几秒过渡」了');
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('dispose 之后回前台不动（别再开连接）', () async {
    final gw = GatewayClient(baseUrl: 'http://127.0.0.1:1');
    gw.dispose();
    await gw.wakeFromBackground();
    gw.suspendForBackground();
    expect(await gw.state.isEmpty, isTrue); // 已关流，没有任何状态迁移
  });
}
