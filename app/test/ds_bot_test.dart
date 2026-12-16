/// DS Bot 协议模型单测（能力位 `ds-bot-v1` / `ds-bot-write-v1`）。
///
/// 事实来源：dsh-remote-bridge `src/host/ws-ds-bot.ts`、`ds-bot-filter.ts`。
/// 这里守模型解析的容错与消息分类，防止字段改名/缺席直接把团队页打崩。
library;

import 'package:dshchat/bridge/capabilities.dart';
import 'package:dshchat/bridge/ds_bot.dart';
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/l10n.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/ds_bot_chat_page.dart';
import 'package:dshchat/ui/ds_bot_mention.dart';
import 'package:dshchat/ui/ds_bot_avatar.dart';
import 'package:dshchat/ui/ds_bot_bubble.dart';
import 'package:dshchat/ui/ds_bot_group_panel.dart';
import 'package:dshchat/ui/ds_bot_widgets.dart';
import 'package:dshchat/ui/ds_bot_notices.dart';
import 'package:dshchat/ui/ds_bot_page.dart';
import 'package:dshchat/ui/ds_bot_pending.dart';
import 'package:dshchat/ui/ds_bot_pending_groups.dart';
import 'package:dshchat/ui/ds_bot_room_menu.dart';
import 'package:dshchat/ui/ds_bot_work_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
  group('DS Bot 身份色（DsInks，对齐上游 inks.js 数据契约）', () {
    test('hex 色原样使用，带 alpha 归一', () {
      expect(DsInks.isHex('#3964FE'), isTrue);
      expect(DsInks.isHex('#3964fe'), isTrue);
      expect(DsInks.isHex('rose'), isFalse);
      expect(DsInks.isHex('#fff'), isFalse);
      expect(DsInks.resolve('#3964FE', dark: false),
          const Color(0xFF3964FE));
    });

    test('命名色按明暗取两档，legacy 旧名映射到新名', () {
      expect(DsInks.resolve('rose', dark: false), const Color(0xFFEC2F6B));
      expect(DsInks.resolve('rose', dark: true), const Color(0xFFFF5A7A));
      expect(DsInks.inkName('kimi'), 'charcoal');
      expect(DsInks.resolve('kimi', dark: false),
          DsInks.resolve('charcoal', dark: false));
    });

    test('未知色与空色回落 gray，绝不抛异常', () {
      expect(DsInks.inkName('nope'), 'gray');
      expect(DsInks.inkName(null), 'gray');
      expect(DsInks.resolve('nope', dark: false),
          DsInks.resolve('gray', dark: false));
      expect(DsInks.resolve(null, dark: true),
          DsInks.resolve('gray', dark: true));
    });

    test('DsColors.inkOf 走当前主题，无需 UI 层碰裸色值', () {
      final light = const DsColors(false);
      final dark = const DsColors(true);
      expect(light.inkOf('blue'), const Color(0xFF2563EB));
      expect(dark.inkOf('blue'), const Color(0xFF3B82F6));
    });

    testWidgets('bot 消息按 item.color 染作者名与头像，用户消息不受影响',
        (tester) async {
      final gateway = _RecordingGateway();
      final client = DsBotClient(gateway);
      final botItem = DsBotChatItem(
        kind: 'bot',
        text: 'hi',
        time: null,
        botId: 'b1',
        name: 'RoseBot',
        color: 'rose',
        event: '',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => dsBotBubble(
                context,
                const DsColors(false),
                botItem,
                title: '团队',
                client: client,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // 作者名应染成 rose 的浅色值，而不是固定 labelSecondary。
      final nameText = tester.widget<Text>(find.text('RoseBot'));
      expect(nameText.style?.color, DsInks.resolve('rose', dark: false));
      // 头像首字母圈本色字也应上色。
      final initialText = tester.widget<Text>(find.text('R'));
      expect(initialText.style?.color, DsInks.resolve('rose', dark: false));
    });
  });

  group('DS Bot 能力位', () {
    test('读写能力位常量与桥一致', () {
      expect(DsCapabilities.dsBot, 'ds-bot-v1');
      expect(DsCapabilities.dsBotWrite, 'ds-bot-write-v1');
    });
  });

  group('DsBotFeedFrame 事件分派', () {
    test('8 类事件齐全，聊天级事件不触发团队页重拉', () {
      expect(DsBotFeedKind.all, hasLength(8));
      for (final event in <String>[
        'message', 'stream', 'send-confirmed', 'room',
      ]) {
        final feed = DsBotFeedFrame.fromData(<String, dynamic>{
          'event': event,
          'data': <String, dynamic>{'sessionId': 's1'},
        });
        expect(feed.shouldRefreshTeam(), isFalse, reason: event);
      }
      for (final event in <String>['hello', 'revision', 'live', 'notice']) {
        final feed = DsBotFeedFrame.fromData(<String, dynamic>{
          'event': event,
          'data': <String, dynamic>{},
        });
        expect(feed.shouldRefreshTeam(), isTrue, reason: event);
      }
    });

    test('聊天页只重拉会话/房间匹配的事件，别房间的消息被忽略', () {
      // 当前会话 s1 / 房间 r1。
      final sameSession = DsBotFeedFrame.fromData(<String, dynamic>{
        'event': 'message',
        'data': <String, dynamic>{'sessionId': 's1'},
      });
      expect(
        sameSession.shouldRefreshChat(sessionId: 's1', roomId: null),
        isTrue,
      );
      final otherSession = DsBotFeedFrame.fromData(<String, dynamic>{
        'event': 'message',
        'data': <String, dynamic>{'sessionId': 's-other'},
      });
      expect(
        otherSession.shouldRefreshChat(sessionId: 's1', roomId: null),
        isFalse,
      );
      // room 事件带房间 id：只有房间匹配才重拉。
      final otherRoom = DsBotFeedFrame.fromData(<String, dynamic>{
        'event': 'room',
        'data': <String, dynamic>{'roomId': 'r-other'},
      });
      expect(
        otherRoom.shouldRefreshChat(sessionId: 's-room', roomId: 'r1'),
        isFalse,
      );
      final sameRoom = DsBotFeedFrame.fromData(<String, dynamic>{
        'event': 'room',
        'data': <String, dynamic>{'roomId': 'r1'},
      });
      expect(
        sameRoom.shouldRefreshChat(sessionId: 's-room', roomId: 'r1'),
        isTrue,
      );
    });

    test('结束帧与未知事件：结束帧永不触发，未知事件保守全量刷新', () {
      final ended = DsBotFeedFrame.fromData(<String, dynamic>{
        'event': 'message',
        'ended': true,
        'data': <String, dynamic>{'sessionId': 's1'},
      });
      expect(ended.shouldRefreshTeam(), isFalse);
      expect(ended.shouldRefreshChat(sessionId: 's1'), isFalse);
      final unknown = DsBotFeedFrame.fromData(<String, dynamic>{
        'event': 'future-event',
        'data': <String, dynamic>{},
      });
      expect(unknown.isKnown, isFalse);
      expect(unknown.shouldRefreshTeam(), isTrue);
      expect(unknown.shouldRefreshChat(sessionId: 's1'), isTrue);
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

  group('DsBotWorkSnapshot 工作/目标/待办解析', () {
    test('头像内联 data URI 解析，外部 URL 与非图格式拒绝', () {
      final png = dsBotAvatarBytes(<String, dynamic>{
        'image': 'data:image/png;base64,iVBORw0KGgo=',
      });
      expect(png, isNotNull);
      expect(png!.isNotEmpty, isTrue);
      expect(
        dsBotAvatarBytes(<String, dynamic>{'image': 'https://evil/x.png'}),
        isNull,
      );
      expect(
        dsBotAvatarBytes(<String, dynamic>{'image': 'data:text/html;base64,eA=='}),
        isNull,
      );
      expect(
        dsBotAvatarRef(<String, dynamic>{'imageRef': 'ref-1'}),
        'ref-1',
      );
      expect(
        dsBotAvatarRef(<String, dynamic>{
          'imageRef': 'ref-1',
          'image': 'data:image/png;base64,AA==',
        }),
        isNull,
      );
    });

    test('解析 work.paused 数组、room.goal、room.todos，缺字段回空', () {
      final state = DsBotState.fromJson(<String, dynamic>{
        'work': <String, dynamic>{
          'paused': <dynamic>[
            <String, dynamic>{
              'id': 'w1',
              'question': '等审批',
              'to': 'b1',
              'roomId': 'r1',
            },
          ],
        },
        'rooms': <dynamic>[
          <String, dynamic>{
            'id': 'r1',
            'name': '项目组',
            'goal': <String, dynamic>{
              'id': 'g1',
              'title': '完成重构',
              'status': 'active',
            },
            'todos': <dynamic>[
              <String, dynamic>{'id': 't1', 'text': '写代码', 'done': false},
            ],
          },
        ],
      });
      final snap = state.workSnapshot;
      expect(snap.paused, hasLength(1));
      expect(snap.paused.single.id, 'w1');
      expect(snap.paused.single.summary, '等审批');
      expect(snap.goals, hasLength(1));
      expect(snap.goals.single.isActive, isTrue);
      expect(snap.goals.single.roomId, 'r1');
      expect(snap.todos, hasLength(1));
      expect(snap.todos.single.text, '写代码');

      final empty = DsBotState.fromJson(<String, dynamic>{}).workSnapshot;
      expect(empty.isEmpty, isTrue);
    });

    test('work.paused 为 legacy map 时按 key 补 id', () {
      final state = DsBotState.fromJson(<String, dynamic>{
        'work': <String, dynamic>{
          'paused': <String, dynamic>{
            'w2': <String, dynamic>{'goal': '等超时'},
          },
        },
      });
      final snap = state.workSnapshot;
      expect(snap.paused, hasLength(1));
      expect(snap.paused.single.id, 'w2');
      expect(snap.paused.single.summary, '等超时');
    });
  });

  group('DsBotWorkPanel 工作控制写端点', () {
    testWidgets('暂停工作恢复/取消发 resume-work / cancel-work', (tester) async {
      final writes = <Map<String, dynamic>>[];
      final state = DsBotState.fromJson(<String, dynamic>{
        'work': <String, dynamic>{
          'paused': <dynamic>[
            <String, dynamic>{'id': 'w1', 'question': '等审批'},
          ],
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotWorkPanelBody(
              colors: const DsColors(false),
              state: state,
              onWrite: (endpoint, payload) =>
                  writes.add(<String, dynamic>{'endpoint': endpoint, ...payload}),
              onRefresh: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tr('ds-bot.s84'))); // 恢复
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tr('ds-bot.s83'))); // 取消
      await tester.pumpAndSettle();
      expect(writes.map((w) => w['endpoint']).toList(),
          <String>['resume-work', 'cancel-work']);
      expect(writes.first['id'], 'w1');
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

  group('DsBotChatPage @ 提及', () {
    testWidgets('输入 @ 弹出成员卡片，选中插入 @Name', (tester) async {
      final gateway = _RecordingGateway();
      final client = DsBotClient(gateway);
      final bots = <DsBotInfo>[
        DsBotInfo(
          id: 'b1', name: '小助手', role: '', color: '', sessionId: 's1',
          model: '', instructions: '', brief: '', waiting: '',
          raw: const <String, dynamic>{},
        ),
        DsBotInfo(
          id: 'b2', name: '老王', role: 'Chief', color: '', sessionId: null,
          model: '', instructions: '', brief: '', waiting: '',
          raw: const <String, dynamic>{},
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotChatPage(
              colors: const DsColors(false),
              client: client,
              kind: DsBotChatKind.bot,
              id: 'b1',
              title: '小助手',
              sessionId: 's1',
              readOnly: false,
              bots: bots,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DsMentionMenu), findsNothing);
      await tester.enterText(find.byType(TextField), '@');
      await tester.pumpAndSettle();

      expect(find.byType(DsMentionMenu), findsOneWidget);
      // 私聊列其他 bot（老王），不列自己（小助手）。
      expect(find.text('老王'), findsWidgets);

      await tester.tap(find.text('老王').last);
      await tester.pumpAndSettle();
      expect(find.byType(DsMentionMenu), findsNothing);
      expect((tester.widget<TextField>(find.byType(TextField)).controller?.text), '@老王 ');
    });
  });

  group('DsBotChatPage 发送目标', () {
    testWidgets('send 带 bot.id/room.id，而不是 chat 响应里的 sessionId', (tester) async {
      // 回归：chat 响应里的 sessionId（'s1'）不是 DS Bot send 的合法目标，
      // 桥只认 bot.id/room.id（'b1'）。此前 _send() 传了 _sessionId，
      // 导致客户端 Bot 聊天发消息 100% 失败（ds-bot/not-found）。
      final gateway = _RecordingGateway();
      final client = DsBotClient(gateway);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotChatPage(
              colors: const DsColors(false),
              client: client,
              kind: DsBotChatKind.bot,
              id: 'b1',
              title: '小助手',
              sessionId: 's1',
              readOnly: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'ping');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();

      final writes = gateway.calls
          .where((c) => c.type == 'ds-bot-write')
          .toList();
      expect(writes, hasLength(1));
      expect(writes.single.payload['endpoint'], 'send');
      expect(writes.single.payload['payload']?['sessionId'], 'b1');
    });

    testWidgets('群聊成员菜单发 stop-member-work 帧（带 roomId + botId）',
        (tester) async {
      final gateway = _RecordingGateway();
      final client = DsBotClient(gateway);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotChatPage(
              colors: const DsColors(false),
              client: client,
              kind: DsBotChatKind.room,
              id: 'r1',
              title: '项目组',
              sessionId: 's-room',
              readOnly: false,
              members: const <String>['b1', 'b2'],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.group_off));
      await tester.pumpAndSettle();
      await tester.tap(find.text('停止成员 b2'));
      await tester.pumpAndSettle();
      final writes = gateway.calls
          .where((c) => c.type == 'ds-bot-write')
          .toList();
      expect(writes, hasLength(1));
      expect(writes.single.payload['endpoint'], 'stop-member-work');
      expect(writes.single.payload['payload']?['roomId'], 'r1');
      expect(writes.single.payload['payload']?['botId'], 'b2');
    });
  });

  group('DsBotGroupPanel 群聊协作端点', () {
    testWidgets('四个 Tab 分别发 room-progress / group-rows / group-search / group-relay-replies',
        (tester) async {
      final gateway = _RecordingGateway();
      final client = DsBotClient(gateway);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotGroupPanelBody(
              colors: const DsColors(false),
              client: client,
              roomId: 'r1',
              sessionId: 's-room',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 初始 Tab：进度。
      expect(find.byIcon(Icons.refresh), findsOneWidget);
      await tester.tap(find.text(L10n.tr('ds-bot.s70'))); // 协作行
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tr('ds-bot.s71'))); // 搜索
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tr('ds-bot.s72'))); // 旁聊回复
      await tester.pumpAndSettle();

      final endpoints = gateway.calls
          .where((c) => c.type == 'ds-bot-call')
          .map((c) => c.payload['endpoint'] as String)
          .toList();
      expect(endpoints, containsAll(<String>[
        'room-progress', 'group-rows', 'group-search', 'group-relay-replies',
      ]));
      final relay = gateway.calls
          .where((c) => c.payload['endpoint'] == 'group-relay-replies')
          .single;
      expect(relay.payload['payload']?['sessionId'], 's-room');
      expect(relay.payload['payload']?['preview'], isTrue);
    });
  });

  group('提问卡选项与作答数据', () {
    test('解析选项/多选/自定义标记', () {
      final state = DsBotState.fromJson(<String, dynamic>{
        'questions': <String, dynamic>{
          's1': <dynamic>[
            <String, dynamic>{
              'id': 'q1',
              'question': '选一个',
              'detail': '详情',
              'multiSelect': true,
              'options': <dynamic>[
                'A',
                <String, dynamic>{'label': 'B', 'description': '描述B'},
              ],
            },
          ],
        },
      });
      final card = state.questions.single;
      expect(card.questionText, '选一个');
      expect(card.detailText, '详情');
      expect(card.multiSelect, isTrue);
      expect(card.options, hasLength(2));
      expect(card.options[0]['label'], 'A');
      expect(card.options[1]['label'], 'B');
      expect(card.options[1]['description'], '描述B');
    });

    test('无选项时允许自定义回答', () {
      final state = DsBotState.fromJson(<String, dynamic>{
        'questions': <String, dynamic>{
          's1': <dynamic>[<String, dynamic>{'id': 'q2', 'header': '自由输入'}],
        },
      });
      final card = state.questions.single;
      expect(card.options, isEmpty);
      expect(card.allowCustom, isTrue);
      expect(card.questionText, '自由输入');
    });
  });

  group('DsBotClient 端点封装', () {
    test('answer-question 发出正确 answer 形状', () async {
      final gateway = _RecordingGateway();
      final client = DsBotClient(gateway);
      await client.answerQuestion('s1', 'q1', selected: const <String>['A'], custom: '补充');
      final w = gateway.calls.single;
      expect(w.type, 'ds-bot-write');
      expect(w.payload['endpoint'], 'answer-question');
      expect(w.payload['payload']?['sessionId'], 's1');
      expect(w.payload['payload']?['questionId'], 'q1');
      expect(w.payload['payload']?['answer']?['selected'], <String>['A']);
      expect(w.payload['payload']?['answer']?['custom'], '补充');
    });

    test('view-reply 发出 action/values', () async {
      final gateway = _RecordingGateway();
      final client = DsBotClient(gateway);
      await client.viewReply('s1', 'v1', 'confirm', <String, dynamic>{'field': 'x'});
      final w = gateway.calls.single;
      expect(w.payload['endpoint'], 'view-reply');
      expect(w.payload['payload']?['viewId'], 'v1');
      expect(w.payload['payload']?['action'], 'confirm');
      expect(w.payload['payload']?['values']?['field'], 'x');
    });

    test('其余只读端点封装正确传递 endpoint 与 payload', () async {
      final gateway = _RecordingGateway();
      final client = DsBotClient(gateway);
      await client.roomProgress('r1');
      await client.models();
      await client.notices(boot: 0);
      final calls = gateway.calls.where((c) => c.type == 'ds-bot-call').toList();
      expect(calls.map((c) => c.payload['endpoint']).toList(),
          <String>['room-progress', 'models', 'notices']);
      expect(calls.first.payload['payload']?['roomId'], 'r1');
      expect(calls.last.payload['payload']?['boot'], 0);
      expect(calls.last.payload.containsKey('since'), isFalse);
    });

    test('团队写端点封装全部命中 DS_BOT_WRITE_ENDPOINTS 的 native 字段', () async {
      final gateway = _RecordingGateway();
      final c = DsBotClient(gateway);
      await c.approvalAnswer('a1', 'allow');
      await c.dismissQuestion('s1');
      await c.dismissView('s1');
      await c.stopRoomWork('r1');
      await c.resumeRoomPause('r1');
      await c.stopMemberWork('r1', 'b1');
      await c.stopChat('b1');
      await c.stopSubagent('s1', parentSessionId: 'p1');
      await c.stopAgent('ag1', sessionId: 's1');
      await c.resume('b1', sessionId: 's1', roomId: 'r1');
      await c.resumeWork('w1');
      await c.abandonWork('w1');
      await c.cancelWork('w1', reason: 'done');
      await c.groupNewPart('r1', botIds: const <String>['b1', 'b2']);
      await c.goalDraft('r1', 'goal text');
      await c.goalControl('r1', 'g1', 'pause', stopWork: true);
      await c.taskNote('r1', 't1', 'note');
      await c.taskCancel('r1', 't1');
      await c.roomTodo('r1', action: 'done', id: 't1', done: true);
      await c.createRoom(const <String>['b1', 'b2'], name: 'room', admin: 'b1', greet: true);
      await c.updateRoom('r1', name: 'room2', members: const <String>['b1', 'b2'], sectionId: null);
      await c.deleteRoom('r1');
      await c.createBot('bot', instructions: 'do');
      await c.updateBot('b1', brief: 'b');
      await c.duplicateBot('b1');
      await c.deleteBot('b1');
      await c.setMain('b1', main: true);
      await c.setFlags('b1', pinned: true, sectionId: 'sec1');

      final endpoints = gateway.calls
          .where((x) => x.type == 'ds-bot-write')
          .map((x) => x.payload['endpoint'] as String)
          .toList();
      const expected = <String>[
        'approval-answer', 'dismiss-question', 'dismiss-view', 'stop-room-work',
        'resume-room-pause', 'stop-member-work', 'stop-chat', 'stop-subagent',
        'stop-agent', 'resume', 'resume-work', 'abandon-work', 'cancel-work',
        'group-new-part', 'goal-draft', 'goal-control', 'task-note', 'task-cancel',
        'room-todo', 'create-room', 'update-room', 'delete-room', 'create-bot',
        'update-bot', 'duplicate-bot', 'delete-bot', 'set-main', 'set-flags',
      ];
      expect(endpoints, expected);
      // 字段白名单：set-flags 只发 id/pinned/sectionId，不夹带其它
      final flags = gateway.calls
          .where((x) => x.payload['endpoint'] == 'set-flags')
          .single
          .payload['payload'] as Map<String, dynamic>;
      expect(flags.keys.toSet(), <String>{'id', 'pinned', 'sectionId'});
      expect(flags['sectionId'], 'sec1');
    });
  });

  group('DsBotPage 暂停房间恢复', () {
    testWidgets('暂停房间菜单里有「恢复当前工作」，点击发 resume-room-pause 帧',
        (tester) async {
      final gateway = _RecordingGateway()
        ..capabilities = const <String>[
          DsCapabilities.dsBot,
          DsCapabilities.dsBotWrite,
        ];
      final client = DsBotClient(gateway);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DefaultTabController(
              length: 3,
              child: DsBotPage(colors: const DsColors(false), client: client),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 群聊在第二个 Tab。
      await tester.tap(find.text(L10n.tr('ds-bot.s3')));
      await tester.pumpAndSettle();

      // 群聊卡片（name=项目组）的 trailing 菜单按钮。
      final more = find.descendant(
        of: find.widgetWithText(DsBotListCard, '项目组'),
        matching: find.byIcon(Icons.more_horiz),
      );
      expect(more, findsOneWidget);
      await tester.tap(more);
      await tester.pumpAndSettle();

      expect(find.text('恢复当前工作'), findsOneWidget);
      await tester.tap(find.text('恢复当前工作'));
      await tester.pumpAndSettle();

      final writes = gateway.calls.where((c) => c.type == 'ds-bot-write').toList();
      expect(writes, hasLength(1));
      expect(writes.single.payload['endpoint'], 'resume-room-pause');
      expect(writes.single.payload['payload']?['roomId'], 'r1');
    });

    testWidgets('群聊菜单有「编辑群聊」「新增成员」，编辑发 update-room',
        (tester) async {
      final gateway = _RecordingGateway()
        ..capabilities = const <String>[
          DsCapabilities.dsBot,
          DsCapabilities.dsBotWrite,
        ];
      final client = DsBotClient(gateway);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DefaultTabController(
              length: 3,
              child: DsBotPage(colors: const DsColors(false), client: client),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tr('ds-bot.s3')));
      await tester.pumpAndSettle();
      final more = find.descendant(
        of: find.widgetWithText(DsBotListCard, '项目组'),
        matching: find.byIcon(Icons.more_horiz),
      );
      expect(more, findsOneWidget);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('编辑群聊'), findsOneWidget);
      expect(find.text('新增成员'), findsOneWidget);

      await tester.tap(find.text('编辑群聊'));
      await tester.pumpAndSettle();
      // 编辑弹窗里确认（s16=新建/保存按钮文案）。
      await tester.tap(find.text(L10n.tr('ds-bot.s16')).last);
      await tester.pumpAndSettle();
      final writes = gateway.calls
          .where((c) => c.type == 'ds-bot-write')
          .toList();
      final update = writes
          .where((c) => c.payload['endpoint'] == 'update-room');
      expect(update, hasLength(1));
      expect(update.single.payload['payload']?['id'], 'r1');
    });

    testWidgets('新增成员走 update-room 的 add，而非 group-new-part（内核语义修复）',
        (tester) async {
      final writes = <Map<String, dynamic>>[];
      final room = DsBotRoomInfo.fromJson(<String, dynamic>{
        'id': 'r1',
        'name': '项目组',
        'sessionId': 's-room',
        'members': <dynamic>['b1', 'b2'],
        'mode': 'admin',
        'admin': 'b1',
      });
      final bots = <DsBotInfo>[
        DsBotInfo.fromJson(<String, dynamic>{'id': 'b1', 'name': '小助手'}),
        DsBotInfo.fromJson(<String, dynamic>{'id': 'b2', 'name': '老二'}),
        DsBotInfo.fromJson(<String, dynamic>{'id': 'b3', 'name': '候选三'}),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotRoomMenu(
              colors: const DsColors(false),
              client: DsBotClient(_RecordingGateway()),
              room: room,
              bots: bots,
              writable: true,
              onWrite: (endpoint, payload) =>
                  writes.add(<String, dynamic>{'endpoint': endpoint, ...payload}),
              onRefresh: () async {},
              confirm: (message) async => true,
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新增成员'));
      await tester.pumpAndSettle();
      // 只列不在群里的候选 b3。
      expect(find.text('候选三'), findsOneWidget);
      expect(find.text('小助手'), findsNothing);
      await tester.tap(find.text('候选三'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tr('ds-bot.s16')).last);
      await tester.pumpAndSettle();
      expect(writes, hasLength(1));
      expect(writes.single['endpoint'], 'update-room');
      expect(writes.single['id'], 'r1');
      expect(writes.single['add'], <String>['b3']);
      // 绝不能再用 group-new-part（内核语义是换发言段，不是加人）。
      expect(writes.single.containsKey('botIds'), isFalse);
    });
  });

  group('DsBotPendingList 交互', () {
    testWidgets('点单选选项立即发 answer-question 帧', (tester) async {
      final writes = <Map<String, dynamic>>[];
      final state = DsBotState.fromJson(<String, dynamic>{
        'questions': <String, dynamic>{
          's1': <dynamic>[
            <String, dynamic>{
              'id': 'q1',
              'question': '选哪个？',
              'options': <dynamic>['A', 'B'],
            },
          ],
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotPendingList(
              colors: const DsColors(false),
              state: state,
              client: DsBotClient(_RecordingGateway()),
              writable: true,
              onWrite: (endpoint, payload) =>
                  writes.add(<String, dynamic>{'endpoint': endpoint, ...payload}),
              onRefresh: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('A'));
      await tester.pumpAndSettle();
      expect(writes, hasLength(1));
      expect(writes.single['endpoint'], 'answer-question');
      expect(writes.single['questionId'], 'q1');
      expect((writes.single['answer'] as Map)['selected'], <String>['A']);
    });

    testWidgets('视图卡确认发 view-reply，忽略发 dismiss-view', (tester) async {
      final writes = <String>[];
      final state = DsBotState.fromJson(<String, dynamic>{
        'views': <String, dynamic>{
          's1': <String, dynamic>{'id': 'v1', 'title': '预览'},
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotPendingList(
              colors: const DsColors(false),
              state: state,
              client: DsBotClient(_RecordingGateway()),
              writable: true,
              onWrite: (endpoint, _) => writes.add(endpoint),
              onRefresh: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tr('ds-bot.s17'))); // 确认
      await tester.pumpAndSettle();
      expect(writes, contains('view-reply'));
    });

    testWidgets('视图卡用蓝图里的真实 action（submit）而非写死 confirm', (tester) async {
      final writes = <Map<String, dynamic>>[];
      final state = DsBotState.fromJson(<String, dynamic>{
        'views': <String, dynamic>{
          's1': <String, dynamic>{
            'id': 'v2',
            'title': '审批表单',
            'view': <String, dynamic>{
              'type': 'card',
              'children': <dynamic>[
                <String, dynamic>{
                  'type': 'submit',
                  'id': 'send-form',
                  'label': '提交表单',
                },
              ],
            },
          },
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotPendingList(
              colors: const DsColors(false),
              state: state,
              client: DsBotClient(_RecordingGateway()),
              writable: true,
              onWrite: (endpoint, payload) =>
                  writes.add(<String, dynamic>{'endpoint': endpoint, ...payload}),
              onRefresh: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('提交表单'), findsOneWidget);
      await tester.tap(find.text('提交表单'));
      await tester.pumpAndSettle();
      expect(writes, hasLength(1));
      expect(writes.single['endpoint'], 'view-reply');
      expect(writes.single['action'], 'send-form');
    });
  });

  group('DS Bot 观感与能力补齐（2026-12-16）', () {
    test('filterBots 命中名称/角色/模型，大小写不敏感', () {
      final bots = <DsBotInfo>[
        DsBotInfo.fromJson(<String, dynamic>{'id': 'b1', 'name': 'Writer', 'role': '文案', 'model': 'v4'}),
        DsBotInfo.fromJson(<String, dynamic>{'id': 'b2', 'name': 'Coder', 'role': '开发', 'model': 'v3'}),
      ];
      expect(filterBots(bots, 'writer').single.id, 'b1');
      expect(filterBots(bots, '开发').single.id, 'b2');
      expect(filterBots(bots, 'v4').single.id, 'b1');
      expect(filterBots(bots, 'nonexistent'), isEmpty);
      expect(filterBots(bots, '  ').length, 2);
    });

    test('filterRooms 命中名称/模式/成员名', () {
      final rooms = <DsBotRoomInfo>[
        DsBotRoomInfo.fromJson(<String, dynamic>{'id': 'r1', 'name': '项目组', 'members': ['b1'], 'mode': 'admin'}),
        DsBotRoomInfo.fromJson(<String, dynamic>{'id': 'r2', 'name': '闲聊', 'members': ['b2'], 'mode': 'everyone'}),
      ];
      final names = <String, String>{'b1': '小助手'};
      expect(filterRooms(rooms, '项目', botNames: names).single.id, 'r1');
      expect(filterRooms(rooms, '小助手', botNames: names).single.id, 'r1');
      expect(filterRooms(rooms, 'everyone', botNames: names).single.id, 'r2');
    });

    test('sortBots：默认主 Bot 沉顶、名称排序、有会话优先', () {
      final bots = <DsBotInfo>[
        DsBotInfo.fromJson(<String, dynamic>{'id': 'z', 'name': 'Zed'}),
        DsBotInfo.fromJson(<String, dynamic>{'id': 'm', 'name': 'Main'}),
        DsBotInfo.fromJson(<String, dynamic>{'id': 'p', 'name': 'Pinned', 'sessionId': 's'}),
      ];
      final defaulted = sortBots(bots, DsBotSort.defaultOrder, mainBotId: 'm');
      expect(defaulted.first.id, 'm');
      final named = sortBots(bots, DsBotSort.name, mainBotId: 'm');
      expect(named.map((b) => b.name).toList(), ['Main', 'Pinned', 'Zed']);
      final recent = sortBots(bots, DsBotSort.recent, mainBotId: 'm');
      expect(recent.first.id, 'p');
    });

    test('dsBotBadgeStyle 五种徽章各有文案', () {
      for (final kind in DsBotBadgeKind.values) {
        expect(dsBotBadgeStyle(kind).label, isNotEmpty);
      }
    });

    test('parseDsBotNotices 宽容解析、去重、缺字段不抛', () {
      final notices = parseDsBotNotices(<String, dynamic>{
        'notices': <dynamic>[
          <String, dynamic>{'id': 'n1', 'title': '任务完成', 'text': '已跑完', 'time': 1000},
          <String, dynamic>{'id': 'n1', 'title': '重复'},
          <String, dynamic>{'summary': '无 id', 'message': '正文'},
          'bad',
        ],
      });
      expect(notices.length, 2);
      expect(notices.first.title, '任务完成');
      expect(notices.first.time, 1000);
      expect(notices.last.title, '无 id');
      expect(parseDsBotNotices(<String, dynamic>{}), isEmpty);
      expect(parseDsBotNotices(<String, dynamic>{'notices': 'bad'}), isEmpty);
    });

    testWidgets('DsBotListCard widget 渲染标题/副信息/徽章', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotListCard(
              colors: const DsColors(false),
              avatar: const SizedBox(width: 44, height: 44),
              title: '小助手',
              subtitle: '文案 · v4',
              badges: const [DsBotBadgeKind.main, DsBotBadgeKind.waiting],
              onTap: () {},
            ),
          ),
        ),
      );
      expect(find.text('小助手'), findsOneWidget);
      expect(find.text('文案 · v4'), findsOneWidget);
      expect(find.text(L10n.tr('ds-bot.s88')), findsOneWidget);
      expect(find.text(L10n.tr('ds-bot.s90')), findsOneWidget);
    });

    testWidgets('DsBotEmptyView / DsBotSkeleton widget 不溢出', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DsBotEmptyView(
              colors: const DsColors(false),
              icon: Icons.inbox,
              title: '暂无',
              hint: '试试别的',
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DsBotSkeleton(colors: const DsColors(false))),
        ),
      );
      // 骨架屏是循环动画，pump 一帧即可，不能 pumpAndSettle（永不静止）。
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });
  });

  group('待处理语义分组（2026-12-16）', () {
    test('三组齐全，顺序 decide→fix→suggest，decide 收 approval/question/view', () {
      final sections = groupDsBotPending(DsBotState.fromJson(_stateJson()));
      expect(sections.map((s) => s.group).toList(), <DsBotPendingGroup>[
        DsBotPendingGroup.decide,
        DsBotPendingGroup.fix,
        DsBotPendingGroup.suggest,
      ]);
      expect(sections[0].entries.length, 3);
      expect(sections[0].entries.map((e) => e.card!.kind).toList(),
          <String>['approval', 'question', 'view']);
      // work.approvals 的三张卡都在 decide 组且可作答
      expect(sections[0].entries.every((e) => e.isCard), isTrue);
    });

    test('fix 组收暂停的群聊与暂停派活，去重', () {
      final json = _stateJson();
      // 加一条暂停的派活（work.paused 数组，id 与房间 id 不同）
      (json['work'] as Map<String, dynamic>)['paused'] = <dynamic>[
        <String, dynamic>{'id': 'w1', 'question': '跑测试', 'to': 'b1'},
        <String, dynamic>{'id': 'w1', 'question': '重复项'}, // 同 id 去重
      ];
      final sections = groupDsBotPending(DsBotState.fromJson(json));
      final fix = sections[1].entries;
      // 1 个暂停派活（去重后）+ 1 个暂停房间
      expect(fix.length, 2);
      expect(fix.map((e) => e.key).toList(),
          <String>['work:w1', 'room:r1']);
      expect(fix.first.title, '跑测试');
      expect(fix.first.detail, '指派给 b1');
      expect(fix.last.title, '项目组');
      expect(fix.every((e) => !e.isCard), isTrue);
    });

    test('suggest 组当前为空（桥未暴露 learning 提案，不臆造）', () {
      final sections = groupDsBotPending(DsBotState.fromJson(_stateJson()));
      expect(sections[2].group, DsBotPendingGroup.suggest);
      expect(sections[2].entries, isEmpty);
    });

    testWidgets('待处理页 widget 渲染三组分组头（fix/suggest 由数据决定显隐）', (tester) async {
      final json = _stateJson();
      (json['work'] as Map<String, dynamic>)['paused'] = <dynamic>[
        <String, dynamic>{'id': 'w1', 'question': '跑测试'},
      ];
      final state = DsBotState.fromJson(json);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            // ListView.builder 懒加载：加大视口让分组头与修复卡都进入构建范围。
            body: SizedBox(
              height: 3000,
              child: DsBotPendingList(
                colors: const DsColors(false),
                state: state,
                client: DsBotClient(_RecordingGateway()),
                writable: true,
                onWrite: (String endpoint, Map<String, dynamic> payload) {},
                onRefresh: () async {},
              ),
            ),
          ),
        ),
      );
      // decide 组头先可见（列表顶部）
      expect(find.text(L10n.tr('ds-bot.s116')), findsOneWidget); // 等你决定
      // fix 组在三张大卡之后，滚动到可见再断言；suggest 空组始终不渲染
      await tester.scrollUntilVisible(
        find.text(L10n.tr('ds-bot.s117')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(L10n.tr('ds-bot.s117')), findsOneWidget); // 需要修复
      expect(find.text(L10n.tr('ds-bot.s118')), findsNothing); // Bot 建议（空）
      expect(find.text(L10n.tr('ds-bot.s120')), findsWidgets); // 去处理
    });
  });
}

class _Call {
  _Call(this.type, this.payload);
  final String type;
  final Map<String, dynamic> payload;
}

/// 记录所有 request 的假网关：ds-bot-call 回分页，ds-bot-write 回 ok。
class _RecordingGateway extends GatewayClient {
  _RecordingGateway() : super(baseUrl: 'http://127.0.0.1:1');

  final List<_Call> calls = <_Call>[];

  @override
  Stream<GatewayEvent> get events => const Stream<GatewayEvent>.empty();

  @override
  Stream<GatewayState> get state => const Stream<GatewayState>.empty();

  @override
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) async {
    calls.add(_Call(type, payload));
    if (type == 'ds-bot-call' && payload['endpoint'] == 'chat') {
      return <String, dynamic>{
        'ok': true,
        'value': <String, dynamic>{
          'sessionId': 's1',
          'items': <dynamic>[],
        },
      };
    }
    if (type == 'ds-bot-call' && payload['endpoint'] == 'state') {
      return <String, dynamic>{'ok': true, 'value': _stateJson()};
    }
    return <String, dynamic>{'ok': true, 'value': <String, dynamic>{}};
  }

  @override
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) =>
      request(type, payload);

}
