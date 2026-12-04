// HITL 问答/审批：模型收敛 + 提问卡交互（真机反馈补充：DSH 向用户提问）。
import 'package:dshchat/bridge/gateway.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/hitl_state.dart';
import 'package:dshchat/ui/question_card.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

PendingQuestion _q({bool multiSelect = false, List<UserQuestionOption>? options}) =>
    PendingQuestion(
      callId: 'call-1',
      sessionId: 's1',
      rpcId: 'rpc-1',
      questions: [
        UserQuestion(
          id: 'q1',
          question: '用哪个方案？',
          header: '方案确认',
          detail: '二选一',
          multiSelect: multiSelect,
          options: options ??
              const [
                UserQuestionOption(label: '方案 A', description: '快'),
                UserQuestionOption(label: '方案 B'),
              ],
        ),
      ],
    );

void main() {
  group('HitlState 合流与角标（2026-11-16 待回答修复）', () {
    test('mergeQuestions: REST 条目按 callId upsert，保留已有 rpcId', () {
      final hitl = HitlState()
        ..onQuestionRequested(_q()); // WS 条目带 rpcId=rpc-1
      // REST 镜像（无 rpcId、state=continued）不应把 rpcId 冲掉。
      hitl.mergeQuestions([
        PendingQuestion.from('s1', {
          'callId': 'call-1',
          'state': 'continued',
          'questions': [
            {'id': 'q1', 'question': '用哪个方案？'},
          ],
        }),
      ]);
      expect(hitl.pendingQuestions['call-1']!.rpcId, 'rpc-1');
      expect(hitl.pendingQuestions['call-1']!.state, 'continued');

      // 新 callId 正常入表；空 callId（异常数据）跳过。
      hitl.mergeQuestions([
        PendingQuestion.from('s2', {
          'callId': 'call-2',
          'questions': [
            {'id': 'q2', 'question': '第二问'},
          ],
        }),
        PendingQuestion.from('s2', {'callId': '', 'questions': []}),
      ]);
      expect(hitl.pendingQuestions.keys, containsAll(['call-1', 'call-2']));
      expect(hitl.pendingQuestions.length, 2);
    });

    test('pendingQuestionSessionIds / pendingApprovalSessionIds 派生', () {
      final hitl = HitlState()..onQuestionRequested(_q());
      hitl.onApprovalRequested(
        PendingApproval.from({'sessionId': 's9', 'approvalId': 'ap-9', 'toolName': 'bash'}),
      );
      expect(hitl.pendingQuestionSessionIds, {'s1'});
      expect(hitl.pendingApprovalSessionIds, {'s9'});
      hitl.onQuestionResolved('call-1');
      expect(hitl.pendingQuestionSessionIds, isEmpty);
    });
  });

  group('PendingQuestion / PendingApproval 收敛', () {
    test('parses bridge userQuestions/requested payload', () {
      final q = PendingQuestion.from('s1', {
        'callId': 'call-1',
        'rpcId': 'rpc-1',
        'questions': [
          {
            'id': 'q1',
            'question': '用哪个方案？',
            'header': '方案确认',
            'multiSelect': true,
            'options': [
              {'label': '方案 A', 'description': '快'},
              {'label': '方案 B'},
            ],
          },
        ],
      });
      expect(q.callId, 'call-1');
      expect(q.rpcId, 'rpc-1');
      expect(q.state, 'open');
      expect(q.questions.single.multiSelect, isTrue);
      expect(q.questions.single.options.first.label, '方案 A');
      expect(q.questions.single.options.first.description, '快');
    });

    test('parses approval.requested payload with defaults', () {
      final a = PendingApproval.from({
        'sessionId': 's1',
        'approvalId': 'ap-1',
        'toolName': 'bash',
      });
      expect(a.approvalId, 'ap-1');
      expect(a.toolName, 'bash');
      expect(a.risk, 'standard');
      expect(a.reason, isNull);
    });

    test('QuestionAnswerItem.toJson omits empty custom', () {
      expect(
        const QuestionAnswerItem(id: 'q1', selected: ['方案 A']).toJson(),
        {'id': 'q1', 'selected': ['方案 A']},
      );
      expect(
        const QuestionAnswerItem(id: 'q1', custom: '都行').toJson()['custom'],
        '都行',
      );
    });
  });

  group('HitlState 挂起表', () {
    test('requested/dedup/settle lifecycle', () {
      final hitl = HitlState();
      hitl.onQuestionRequested(_q());
      hitl.onQuestionRequested(_q()); // replay 补推同 callId：去重
      expect(hitl.pendingQuestions.length, 1);
      expect(hitl.sessionQuestions('s1').length, 1);
      expect(hitl.sessionQuestions('other'), isEmpty);
      hitl.onQuestionResolved('call-1');
      expect(hitl.pendingQuestions, isEmpty);
    });

    test('approval lifecycle', () {
      final hitl = HitlState();
      hitl.onApprovalRequested(
        PendingApproval.from({
          'sessionId': 's1',
          'approvalId': 'ap-1',
          'toolName': 'bash',
        }),
      );
      expect(hitl.sessionApprovals('s1').length, 1);
      hitl.onApprovalResolved('ap-1');
      expect(hitl.pendingApprovals, isEmpty);
    });
  });

  group('HitlPanel 交互', () {
    testWidgets('question card: pick option + submit', (tester) async {
      var submitted = false;
      final hitl = HitlState()..onQuestionRequested(_q());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HitlPanel(
              state: hitl,
              sessionId: 's1',
              colors: DsColors(false),
              onAnswer: (q, answers) {
                submitted = true;
                expect(answers.single.id, 'q1');
                expect(answers.single.selected, ['方案 A']);
                expect(answers.single.custom, isNull);
              },
              onDecide: (_, _) {},
            ),
          ),
        ),
      );
      expect(find.text('方案确认'), findsOneWidget);
      expect(find.text('用哪个方案？'), findsOneWidget);
      await tester.tap(find.text('方案 A'));
      await tester.pump();
      await tester.tap(find.text('提交'));
      await tester.pump();
      expect(submitted, isTrue);
    });

    testWidgets('approval card: allow once / reject', (tester) async {
      final decisions = <bool>[];
      final hitl = HitlState()
        ..onApprovalRequested(
          PendingApproval.from({
            'sessionId': 's1',
            'approvalId': 'ap-1',
            'toolName': 'bash',
            'reason': '执行 rm -rf 前确认',
          }),
        );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HitlPanel(
              state: hitl,
              sessionId: 's1',
              colors: DsColors(false),
              onAnswer: (_, _) {},
              onDecide: (_, allow) => decisions.add(allow),
            ),
          ),
        ),
      );
      expect(find.text('DSH 请求使用 bash'), findsOneWidget);
      expect(find.text('执行 rm -rf 前确认'), findsOneWidget);
      await tester.tap(find.text('允许一次'));
      await tester.pump();
      expect(decisions, [true]);
    });

    testWidgets('single-select clears previous pick', (tester) async {
      List<QuestionAnswerItem>? captured;
      final hitl = HitlState()..onQuestionRequested(_q());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HitlPanel(
              state: hitl,
              sessionId: 's1',
              colors: DsColors(false),
              onAnswer: (_, answers) => captured = answers,
              onDecide: (_, _) {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('方案 A'));
      await tester.pump();
      await tester.tap(find.text('方案 B'));
      await tester.pump();
      await tester.tap(find.text('提交'));
      await tester.pump();
      expect(captured?.single.selected, ['方案 B']);
    });

    testWidgets('长选项整句折行显示，不被裁字（2026-12-04 真机）', (tester) async {
      // 真机那三条选项都是整句话，FilterChip 的标签单行 → 右边缘被裁在字形中间。
      const longLabel = '把这份 bunny 工作流转成 API 格式，灌入角色并生成首帧预览';
      final hitl = HitlState()
        ..onQuestionRequested(
          PendingQuestion(
            callId: 'call-long',
            sessionId: 's1',
            questions: const [
              UserQuestion(
                id: 'q1',
                question: '接下来往哪个方向走？',
                options: [UserQuestionOption(label: longLabel)],
              ),
            ],
          ),
        );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              // 窄屏（vivo V2080A 逻辑宽 360 一档）才是裁字的现场。
              child: SizedBox(
                width: 360,
                height: 800,
                child: HitlPanel(
                  state: hitl,
                  sessionId: 's1',
                  colors: DsColors(false),
                  onAnswer: (_, _) {},
                  onDecide: (_, _) {},
                ),
              ),
            ),
          ),
        ),
      );

      final para = tester.renderObject<RenderParagraph>(find.text(longLabel));
      expect(para.didExceedMaxLines, isFalse, reason: '长标签不许被截断');
      expect(
        tester.getSize(find.text(longLabel)).height,
        greaterThanOrEqualTo(48.0),
        reason: 'DsTypography.small 每行 24，两行即 48 —— 360 宽放不下一整句，应当折行',
      );

      // 整行可点：点文字即选中，右侧出现对勾。
      await tester.tap(find.text(longLabel));
      await tester.pump();
      expect(find.byIcon(Icons.check), findsOneWidget);
    });
  });
}
