// 「这一轮到底结束了没有」的判据单测。
//
// 真机 2026-12-02：思考中/工具的秒表一直挂在输入条上方。两条修法都靠这里的
// 纯函数——渲染层不认过期的 `streaming`（liveActivityOf 的兜底），状态层用
// 历史里的 turn 边界自我校正（reconcileStreamingFromHistory）。
import 'package:dshchat/bridge/history_page.dart';
import 'package:dshchat/ui/activity_strip.dart';
import 'package:dshchat/ui/tool_present.dart';
import 'package:dshchat/ui/work_steps.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _ev(String type) => <String, dynamic>{
  'type': type,
  'seq': 1,
  'time': 1,
  'data': <String, dynamic>{},
};

ChatMessage _msg({
  String role = 'assistant',
  String text = 'hi',
  int seq = 1,
  int? turnFinishedAt,
}) => ChatMessage(role: role, text: text, seq: seq)
  ..turnFinishedAt = turnFinishedAt;

void main() {
  group('tailTurnEnded', () {
    test('尾部是 turn/end → 已收尾', () {
      expect(
        tailTurnEnded([
          _ev('user/message'),
          _ev('turn/start'),
          _ev('assistant/message'),
          _ev('turn/end'),
        ]),
        isTrue,
      );
    });

    test('turn/end 之后又来 turn/start → 未收尾（下一轮在跑）', () {
      expect(
        tailTurnEnded([_ev('turn/start'), _ev('turn/end'), _ev('turn/start')]),
        isFalse,
      );
    });

    test('只有消息事件、没有边界 → 未收尾', () {
      expect(tailTurnEnded([_ev('user/message')]), isFalse);
    });

    test('空事件列表 → 未收尾', () {
      expect(tailTurnEnded(const <Map<String, dynamic>>[]), isFalse);
    });

    test('工具事件夹在中间不影响判定', () {
      expect(
        tailTurnEnded([
          _ev('turn/start'),
          _ev('tool/call'),
          _ev('tool/result'),
          _ev('turn/end'),
        ]),
        isTrue,
      );
    });
  });

  group('hasPendingLocalMessage', () {
    test('乐观上屏的用户消息（seq<0）算在路上', () {
      expect(hasPendingLocalMessage([_msg(role: 'user', seq: -1)]), isTrue);
    });

    test('命令卡 seq=-1 但不在服务端历史里，不算在路上', () {
      expect(hasPendingLocalMessage([_msg(role: 'command', seq: -1)]), isFalse);
    });

    test('全部已落库 → 没有在路上的', () {
      expect(hasPendingLocalMessage([_msg(seq: 1), _msg(seq: 2)]), isFalse);
    });

    test('空列表 → 没有在路上的', () {
      expect(hasPendingLocalMessage(const <ChatMessage>[]), isFalse);
    });
  });

  group('lastTurnClosedInHistory', () {
    test('末条带 turnFinishedAt → 已收尾', () {
      expect(
        lastTurnClosedInHistory([_msg(seq: 1, turnFinishedAt: 2000)]),
        isTrue,
      );
    });

    test('末条没有 turnFinishedAt（还在生成）→ 未收尾', () {
      expect(lastTurnClosedInHistory([_msg(seq: 1)]), isFalse);
    });

    test('有本端待落库的轮 → 不认上一轮的 turn/end', () {
      expect(
        lastTurnClosedInHistory([
          _msg(seq: 1, turnFinishedAt: 1000),
          _msg(role: 'user', text: '新的问题', seq: -1),
        ]),
        isFalse,
      );
    });

    test('空列表 → 未收尾', () {
      expect(lastTurnClosedInHistory(const <ChatMessage>[]), isFalse);
    });
  });

  group('liveActivityOf 不认过期的 streaming', () {
    test('末轮已收尾 → 即便 streaming 仍为 true 也不显示活动条', () {
      expect(
        liveActivityOf(
          messages: [
            _msg(role: 'user', text: '问', seq: 1),
            _msg(seq: 2, turnFinishedAt: 2000),
          ],
          streaming: true,
        ),
        isNull,
      );
    });

    test('末轮未收尾 → 照常显示思考中', () {
      final a = liveActivityOf(
        messages: [_msg(role: 'user', text: '问', seq: 1)],
        streaming: true,
      );
      expect(a, isNotNull);
      expect(a!.kind, ToolActivityKind.thinking);
    });

    test('本端刚发出、历史还停在上一轮 → 仍显示活动条', () {
      expect(
        liveActivityOf(
          messages: [
            _msg(seq: 1, turnFinishedAt: 1000),
            _msg(role: 'user', text: '新的问题', seq: -1),
          ],
          streaming: true,
        ),
        isNotNull,
      );
    });
  });
}
