// 当前活动条（dsh-go activity_strip 移植）的纯逻辑单测。
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/bridge/tool_call.dart';
import 'package:dshchat/ui/activity_strip.dart';
import 'package:dshchat/ui/ai_origin_mark.dart';
import 'package:dshchat/ui/tool_present.dart';
import 'package:flutter_test/flutter_test.dart';

ChatMessage _proc({required List<ToolCallInfo> rows, int? startedAt}) =>
    ChatMessage(
      role: 'process',
      text: '',
      toolCalls: rows,
      startedAt: startedAt,
    );

ChatMessage _user({required String text, int? startedAt}) =>
    ChatMessage(role: 'user', text: text, startedAt: startedAt);

void main() {
  group('liveActivityOf', () {
    test('不在生成时返回 null', () {
      expect(
        liveActivityOf(
          messages: [_proc(rows: const [])],
          streaming: false,
        ),
        isNull,
      );
    });

    test('取最后一条 live 工具作为当前活动', () {
      final a = liveActivityOf(
        messages: [
          _proc(
            rows: const [
              ToolCallInfo(callId: 'a', name: 'bash', phrases: ['运行命令']),
            ],
            startedAt: 1000,
          ),
          _proc(
            rows: const [
              ToolCallInfo(
                callId: 'b',
                name: 'bash',
                phrases: ['运行命令'],
                preparing: true,
              ),
            ],
            startedAt: 5000,
          ),
        ],
        streaming: true,
      );
      expect(a, isNotNull);
      expect(a!.since, 5000);
    });

    test('组里没有 live 调用时退化成思考中', () {
      final a = liveActivityOf(
        messages: [
          _proc(
            rows: const [
              ToolCallInfo(
                callId: 'a',
                name: 'bash',
                phrases: ['运行命令'],
                resultText: 'done',
              ),
            ],
            startedAt: 2000,
          ),
        ],
        streaming: true,
      );
      expect(a!.label, '思考中');
      expect(a.since, 2000);
      expect(a.kind, ToolActivityKind.thinking);
    });
    test('上一轮的过程组不算本轮起点', () {
      final a = liveActivityOf(
        messages: [
          _user(text: '第一问', startedAt: 1000),
          _proc(
            rows: const [
              ToolCallInfo(
                callId: 'a',
                name: 'bash',
                phrases: ['运行命令'],
                resultText: 'done',
              ),
            ],
            startedAt: 2000,
          ),
          _user(text: '第二问', startedAt: 30000),
        ],
        streaming: true,
      );
      expect(a!.label, '思考中');
      expect(a.since, 30000);
    });

    test('本轮 user 消息没有时间时不假造秒表', () {
      final a = liveActivityOf(
        messages: [_user(text: '刚发出')],
        streaming: true,
      );
      expect(a!.label, '思考中');
      expect(a.since, isNull);
    });
  });

  group('LiveActivity.elapsedLabel', () {    const a = LiveActivity(
      kind: ToolActivityKind.thinking,
      label: 'x',
      detail: null,
      since: 10000,
    );

    test('秒级补零', () {
      expect(a.elapsedLabel(10000 + 5000), '0:05');
      expect(a.elapsedLabel(10000 + 65000), '1:05');
    });

    test('超过一小时给 h:mm:ss', () {
      expect(a.elapsedLabel(10000 + 3725000), '1:02:05');
    });

    test('没有起点不给秒表', () {
      const b = LiveActivity(
        kind: ToolActivityKind.thinking,
        label: 'x',
        detail: null,
        since: null,
      );
      expect(b.elapsedLabel(1), isNull);
    });

    test('时钟倒退不显示负值', () {
      expect(a.elapsedLabel(9000), isNull);
    });
  });

  group('LiveActivity.isIdle', () {
    test('没有细节时是空闲态（思考无输出 / 命令无结果 / 等待中）', () {
      const idle = LiveActivity(
        kind: ToolActivityKind.thinking,
        label: '思考中',
        detail: null,
        since: 10000,
      );
      expect(idle.isIdle, isTrue);
    });

    test('细节是空白串也算空闲', () {
      const idle = LiveActivity(
        kind: ToolActivityKind.thinking,
        label: '思考中',
        detail: '   ',
        since: 10000,
      );
      expect(idle.isIdle, isTrue);
    });

    test('有细节时不是空闲', () {
      const busy = LiveActivity(
        kind: ToolActivityKind.commands,
        label: '运行命令',
        detail: 'ls -al',
        since: 10000,
      );
      expect(busy.isIdle, isFalse);
    });
  });

  group('liveActivityOf 流式缓冲（2026-12-01 真机反馈「活动不跟随内容」）', () {
    // 工具行先落 ChatState.streamingProcess，committed 之后才并进持久
    // messages；只扫 messages 时工具正在跑的那几秒会一直显示「思考中」。
    final streaming = _proc(
      rows: const [
        ToolCallInfo(
          callId: 'live',
          name: 'bash',
          phrases: ['运行命令'],
          summary: 'sleep 30',
          rawArguments: '{"command":"sleep 30"}',
        ),
      ],
      startedAt: 9000,
    );

    test('持久组已结束、缓冲组有 live 行时取缓冲那条', () {
      final a = liveActivityOf(
        messages: [
          _proc(
            rows: const [
              ToolCallInfo(
                callId: 'done',
                name: 'bash',
                phrases: ['运行命令'],
                resultText: 'ok',
              ),
            ],
            startedAt: 1000,
          ),
        ],
        streaming: true,
        streamingProcess: streaming,
      );
      expect(a, isNotNull);
      expect(a!.label, '运行命令');
      expect(a.detail, 'sleep 30');
      expect(a.since, 9000);
    });

    test('没有缓冲组时行为不变（退化到思考中）', () {
      final a = liveActivityOf(
        messages: [
          _proc(
            rows: const [
              ToolCallInfo(
                callId: 'done',
                name: 'bash',
                phrases: ['运行命令'],
                resultText: 'ok',
              ),
            ],
            startedAt: 1000,
          ),
        ],
        streaming: true,
      );
      expect(a!.label, '思考中');
    });
  });

  test('空闲提示文案是用户指定的那句', () {
    expect(kAiGeneratedNotice, '内容由AI生成，请注意甄别使用');
  });
}
