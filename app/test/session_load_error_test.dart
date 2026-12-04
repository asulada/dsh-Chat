// 会话清单加载失败的红条必须能自己撤掉（2026-12-04 真机反馈）。
//
// 现场：启动瞬间 ChatPage.initState 就调 loadSessions()，那时 WS 还没握手 →
// NOT_CONNECTED → 消息列表尾部挂一条「加载会话失败：连接未建立，发送失败」，
// 之后重连成功、清单也拉回来了，红条却再也不消失（=只要出现就不会消失）。
//
// 三道口径（与 chat_history_actions 的既有做法对齐）：
// 1) 断链不算「加载清单失败」——NOT_CONNECTED 不写错误条；
// 2) 主清单 / 归档清单拉成功 → 撤掉上一次同类红条；
// 3) 连接恢复（ready）→ 撤掉任何 code 为 NOT_CONNECTED 的过时红条。
import 'dart:async';

import 'package:dshchat/bridge/gateway.dart'; // 也转出 GatewayState/RequestException
import 'package:dshchat/ui/chat_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只在 request 层做手脚的假网关：连没连通由测试开关决定。
class _FakeGateway extends GatewayClient {
  _FakeGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final _events = StreamController<GatewayEvent>.broadcast();
  final _states = StreamController<GatewayState>.broadcast();

  /// 为 true 时 sessions 帧成功返回空清单，否则抛 NOT_CONNECTED。
  bool connected = false;

  /// 置为非空时，sessions 帧改抛这个错误（测「真失败」仍要红条）。
  String? forceErrorCode;

  @override
  Stream<GatewayEvent> get events => _events.stream;

  @override
  Stream<GatewayState> get state => _states.stream;

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    if (type != 'sessions') return <String, dynamic>{};
    if (!connected) {
      throw RequestException('NOT_CONNECTED', '连接未建立，发送失败');
    }
    final code = forceErrorCode;
    if (code != null) throw RequestException(code, '清单拉取失败');
    return {'sessions': <dynamic>[]};
  }

  void pushState(GatewayState s) => _states.add(s);
}

void main() {
  late _FakeGateway gw;
  late ChatState state;

  setUp(() {
    gw = _FakeGateway();
    state = ChatState(gw);
    // 根名表置非空：跳过 refreshRootLabels 的 REST 请求（与本用例无关）。
    state.rootLabels = const {'r1': '根一'};
  });

  tearDown(() => state.dispose());

  test('断链时 loadSessions 不写红条（重连会自动重拉）', () async {
    await state.loadSessions();

    expect(state.lastError, isNull);
    expect(state.lastErrorCode, isNull);
    expect(state.sessions, isEmpty);
  });

  test('真失败仍要红条；下一次拉成功就把红条撤掉', () async {
    gw.connected = true;
    gw.forceErrorCode = 'HTTP_500';
    await state.loadSessions();
    expect(state.lastError, '加载会话失败：清单拉取失败');
    expect(state.lastErrorCode, 'HTTP_500');

    gw.forceErrorCode = null;
    await state.loadSessions();
    expect(state.lastError, isNull);
    expect(state.lastErrorCode, isNull);
  });

  test('连接恢复（ready）撤掉残留的「连接未建立」红条', () async {
    // 模拟断链期间别处报了同一类错误（例如发送）。
    state.reportError(
      '发送失败',
      RequestException('NOT_CONNECTED', '连接未建立，发送失败'),
    );
    expect(state.lastError, '发送失败：连接未建立，发送失败');

    gw.connected = true;
    gw.pushState(GatewayState.ready);
    await Future<void>.delayed(Duration.zero);

    expect(state.lastError, isNull);
  });

  test('ready 不误伤其它错误（鉴权失败要留着）', () async {
    state.reportError(
      '连接鉴权失败',
      RequestException('AUTH_FAILED', '设备可能已被吊销'),
    );

    gw.connected = true;
    gw.pushState(GatewayState.ready);
    await Future<void>.delayed(Duration.zero);

    expect(state.lastError, '连接鉴权失败：设备可能已被吊销');
  });
}
