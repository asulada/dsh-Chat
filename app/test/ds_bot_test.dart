/// DS Bot 协议模型单测（能力位 `ds-bot-v1` / `ds-bot-write-v1`）。
///
/// 事实来源：dsh-remote-bridge `src/host/ws-ds-bot.ts`、`ds-bot-filter.ts`。
/// 这里守模型解析的容错与消息分类，防止字段改名/缺席直接把团队页打崩。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/ds_bot.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _stateJson() => <String, dynamic>{
  'revision': 7,
  'mainBotId': 'b1',
  'readOnly': false,
  'bots': <dynamic>[
    <String, dynamic>{
      'id': 'b1',
      'name': '小助手',
      'role': '主力',
      'color': '#3964FE',
      'sessionId': 's1',
      'model': 'm', // appliedModel 缺席时回退 model
      'waiting': '空闲',
    },
    <String, dynamic>{
      'id': 'b2',
      'name': '',
      'sessionId': '',
      'appliedModel': 'm2',
    },
  ],
  'rooms': <dynamic>[
    <String, dynamic>{
      'id': 'r1',
      'name': '项目组',
      'sessionId': 's-room',
      'members': <dynamic>['b1', 'b2'],
      'mode': 'admin',
      'paused': true,
      'admin': 'b1',
    },
  ],
  'work': <String, dynamic>{
    'approvals': <dynamic>[
      <String, dynamic>{
        'id': 'a1',
        'sessionId': 's1',
        'tool': 'bash',
        'text': '执行 rm -rf',
      },
    ],
  },
  'questions': <String, dynamic>{
    's1': <dynamic>[
      <String, dynamic>{'id': 'q1', 'prompt': '确认继续？'},
    ],
  },
  'views': <String, dynamic>{
    's1': <String, dynamic>{'id': 'v1', 'title': '预览'},
  },
};

void main() {
  group('DS Bot 能力位', () {
    test('读写能力位常量与桥一致', () {
      expect(DsCapabilities.dsBot, 'ds-bot-v1');
      expect(DsCapabilities.dsBotWrite, 'ds-bot-write-v1');
    });
  });

  group('DsBotState', () {
    test('解析 Bot / 群聊 / 待处理卡片', () {
      final state = DsBotState.fromJson(_stateJson());
      expect(state.revision, 7);
      expect(state.mainBotId, 'b1');
      expect(state.readOnly, isFalse);
      expect(state.bots, hasLength(2));
      expect(state.bots.first.name, '小助手');
      expect(state.bots.first.model, 'm');
      expect(state.bots.first.hasSession, isTrue);
      expect(state.bots[0].role, '主力');
      // 没有 id 字段时 name 回退 id
      expect(state.bots[1].name, 'b2');
      expect(state.bots[1].model, 'm2');
      expect(state.bots[1].hasSession, isFalse);
      expect(state.rooms.single.name, '项目组');
      expect(state.rooms.single.members, <String>['b1', 'b2']);
      expect(state.rooms.single.paused, isTrue);
      expect(state.pending, hasLength(3));
      expect(state.approvals.single.kind, 'approval');
      expect(state.approvals.single.title, 'bash');
      expect(state.approvals.single.detail, '执行 rm -rf');
      expect(state.questions.single.kind, 'question');
      expect(state.questions.single.title, 'question');
      expect(state.questions.single.detail, '确认继续？');
      expect(state.questions.single.sessionId, 's1');
      expect(state.views.single.kind, 'view');
      expect(state.views.single.title, '预览');
      expect(state.pending.map((e) => e.kind).toList(),
          <String>['approval', 'question', 'view']);
      expect(state.botById('b1')?.name, '小助手');
      expect(state.botById('nope'), isNull);
      expect(state.roomById('r1')?.name, '项目组');
    });

    test('缺字段/类型不对不抛异常', () {
      final state = DsBotState.fromJson(<String, dynamic>{
        'revision': 'bad',
        'readOnly': 'yes',
        'bots': 'not-a-list',
        'rooms': <dynamic>[1, 'x'],
        'work': <String, dynamic>{'approvals': <dynamic>['bad']},
        'questions': 'bad',
      });
      expect(state.revision, 0);
      expect(state.readOnly, isFalse);
      expect(state.bots, isEmpty);
      expect(state.rooms, isEmpty);
      expect(state.pending, isEmpty);
    });
  });

  group('DsBotChatSlice / DsBotChatItem', () {
    test('消息分类与游标解析', () {
      final slice = DsBotChatSlice.fromJson(<String, dynamic>{
        'sessionId': 's1',
        'items': <dynamic>[
          <String, dynamic>{'kind': 'user', 'text': '问'},
          <String, dynamic>{
            'kind': 'bot',
            'text': '答',
            'time': 1700000000000,
            'botId': 'b1',
            'name': '小助手',
          },
          <String, dynamic>{'kind': 'event', 'event': 'joined'},
        ],
        'cursor': <String, dynamic>{'seq': 12},
      });
      expect(slice.sessionId, 's1');
      expect(slice.cursor, <String, dynamic>{'seq': 12});
      expect(slice.items, hasLength(3));
      expect(slice.items[0].isUser, isTrue);
      expect(slice.items[1].isBot, isTrue);
      expect(slice.items[1].time, 1700000000000);
      expect(slice.items[1].name, '小助手');
      expect(slice.items[2].isEvent, isTrue);
      expect(slice.items[2].event, 'joined');
    });

    test('空游标归一为 null', () {
      final slice = DsBotChatSlice.fromJson(<String, dynamic>{
        'items': <dynamic>[],
        'cursor': <String, dynamic>{},
      });
      expect(slice.cursor, isNull);
      expect(slice.items, isEmpty);
    });
  });

  group('DsBotPendingCard 回退', () {
    test('id 缺失时按序号补，title/detail 逐级回退', () {
      final state = DsBotState.fromJson(<String, dynamic>{
        'questions': <String, dynamic>{
          's1': <dynamic>[
            <String, dynamic>{'kind': 'confirm', 'summary': '摘要'},
          ],
        },
      });
      final card = state.pending.single;
      expect(card.id, 'question_0');
      expect(card.title, 'confirm');
      expect(card.detail, '摘要');
    });
  });
}
