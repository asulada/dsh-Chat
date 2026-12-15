// ---------- 消息项（从 chat_page.dart 拆出，宪法 §7 控行数） ----------

library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/l10n.dart';
import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/gateway.dart';
import '../bridge/models.dart';
import '../design/app_settings.dart';
import '../design/tokens.dart';
import 'ai_origin_mark.dart';
import 'chat_expand_state.dart';
import 'chat_history_actions.dart';
import 'chat_image.dart';
import 'chat_media.dart';
import 'media_player.dart';
import 'chat_state.dart';
import 'chat_thinking.dart';
import 'translate_block.dart';
import 'file_open.dart';
import 'md_view.dart';
import 'workspace_link.dart';
import 'message_actions.dart';
import 'message_attachment.dart';
import 'message_time.dart';
import 'process_group.dart';
import 'work_steps.dart';

/// 正文外套一层「译」（能力可用、且这段够长才套）。
///
/// 回复正文 + 「译」胶囊：胶囊**挂在 AI 角标右边同一行**（2026-12-12 用户口径），
/// 正文由 [builder] 产出、把胶囊作为 `aiTail` 传进去。
///
/// 与思考行的区别：思考块是一整段控件，胶囊在它下方（[DsTranslateBlock]）；
/// 回复是 Markdown 流，胶囊必须进流里，否则会另起一行白占高度。
Widget _withTranslation(
  ChatState state,
  DsColors colors,
  String text,
  Widget Function(Widget? aiTail) builder,
) {
  final t = state.translatorIfSupported;
  if (t == null || !shouldOfferTranslation(text)) return builder(null);
  return DsTranslatedBody(
    translator: t,
    text: text,
    colors: colors,
    sessionId: state.sessionId,
    builder: builder,
  );
}

class MessageItem extends StatelessWidget {
  const MessageItem({
    super.key,
    required this.message,
    required this.colors,
    required this.index,
    required this.state,
  });

  final ChatMessage message;
  final DsColors colors;
  final int index;
  final ChatState state;

  /// 这条用户消息还在内核排队（本机乐观消息 + 忙碌发送模式=排队）。
  bool get queued =>
      message.isUser &&
      message.seq < 0 &&
      state.streaming &&
      appSettings.busySendMode == BusySendMode.queue;

  /// 下载器（chat_page build 时注入，见 imageFetcher）。
  static ImageFetcher? imageFetcher;

  /// 媒体块下载器（桥 media-blocks-v1；chat_page 与 [imageFetcher] 同批注入）。
  static MediaBytesFetcher? mediaFetcher;
  /// 当前会话的绝对路径（交付卡补全相对路径用）；找不到就回 null。
  static String? _sessionCwd(ChatState state) {
    for (final session in state.sessions) {
      if (session.id == state.sessionId) return session.cwdAbsolute;
    }
    return null;
  }

  /// 尾部媒体列表：正文里已经内联出图的图片不再重复出现（见 md_view 的 imageBuilder）。
  static List<Widget> _trailingMediaTiles(ChatMessage message, DsColors colors) {
    final inlined = markdownImageTargets(
      message.text,
    ).map(normalizeMediaPath).toSet();
    final rest = inlined.isEmpty
        ? message.media
        : message.media
              .where(
                (block) => !inlined.contains(normalizeMediaPath(block.path)),
              )
              .toList();
    if (rest.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(top: DsSpacing.mediaGap),
        child: DsMediaList(
          blocks: rest,
          colors: colors,
          fetcher: mediaFetcher,
          sourceResolver: mediaSourceResolver,
        ),
      ),
    ];
  }

  /// 视频流式播放的材料来源（ChatPage 注入 gateway）。为 null 或平台不支持 → 文件行。
  static MediaSourceResolver? mediaSourceResolver;

  /// 助手消息文本里的 image-handoff 占位（纯文本模型发图回路）。
  DsImageRef? get _handoff => handoffRefOf(message.text);

  /// ask_user_question 的 answerable：HITL 挂起表里还有同 callId 的提问
  /// （官方 AskQuestionRow 的 answerable 口径；不把整个 HitlState 塞进来）。
  bool _answerable(String callId) => state.hitl
      .sessionQuestions(state.sessionId)
      .any((q) => q.callId == callId);

  /// [index] 所在轮（不在任何轮里返回 null）。
  TurnRange? _turnOfIndex(int index) {
    for (final turn in turnsOf(state.messages)) {
      if (turn.contains(index)) return turn;
    }
    return null;
  }

  /// 运行中组标题的思考流兜底：组之前（同轮内）最近一条带 reasoning 的
  /// 助手消息的最后一段非空文本（官方取组内 thinking 项；我们的过程组
  /// 不携带 reasoning，由上层传）。
  String? _reasoningHint(TurnRange? turn, int index) {
    if (turn == null) return null;
    for (var i = index - 1; i > turn.start; i--) {
      final m = state.messages[i];
      if (m.role == 'assistant' && m.reasoning.trim().isNotEmpty) {
        return m.reasoning;
      }
    }
    return null;
  }

  /// 双击复制整条消息（对照 companion ChatMessageItems.kt 的
  /// combinedClickable onDoubleClick + ClipboardManager）。
  ///
  /// 助手消息是 AI 生成内容：复制出去的文本按《人工智能生成合成内容标识
  /// 办法》第四条须自带显式标识，故追加 [withAiExportMark]；用户消息不加。
  Future<void> _copyAll(BuildContext context) async {
    if (message.text.isEmpty) return;
    final text = message.role == 'assistant'
        ? withAiExportMark(message.text)
        : message.text;
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(L10n.tr('chatui.s28'))));
  }

  @override
  Widget build(BuildContext context) {
    // 工具调用过程组：折叠成聚合标题行（官方 Web 词表，tool_present.dart），
    // 点开展开明细；verbose 平铺逐条 DsToolRow，运行中轮的组 forceOpen。
    if (message.isProcess) {
      final detail = appSettings.workStepsDetail;
      if (detail.stepGrouping == WorkStepGrouping.none) {
        // verbose 完全展开：无组标题，逐条工具行（每条自带详情展开）。
        final calls = message.toolCalls;
        if (calls.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final call in calls)
              DsToolRow(
                call: call,
                colors: colors,
                translator: state.translatorIfSupported,
                sessionId: state.sessionId,
                allowDetail: true,
                answerable: _answerable,
                // verbose 没有过程组包着，单行也要能在滑出屏顶后钉住。
                stickyState: state,
                stickyKey: 'tool${call.callId}',
              ),
          ],
        );
      }
      // 展开态托管在 ChatState（key=首个 callId，跨 reload 稳定）；
      // 运行中轮的组默认展开（官方 alwaysOpen），用户收起过则不再强推。
      final key = processGroupKeyOf(message);
      final turn = _turnOfIndex(index);
      final turnRunning =
          turn != null && turnIsRunning(state.messages, turn, state.streaming);
      final forceOpen =
          turnRunning &&
          detail.foldCompletedTurns &&
          !state.isForceOpenDismissed(key);
      // 粘性收起条只给组内**单条命令行**（用户 2026-12-10：过程组可以不接）。
      bool isOpen() => state.isGroupExpanded(key) || forceOpen;
      return DsProcessGroup(
        group: message,
        colors: colors,
        translator: state.translatorIfSupported,
        sessionId: state.sessionId,
        detail: detail,
        expanded: state.isGroupExpanded(key),
        forceOpen: forceOpen,
        onToggle: () => state.toggleProcessGroup(key, open: isOpen()),
        reasoningHint: _reasoningHint(turn, index),
        answerable: _answerable,
        stickyState: state,
      );
    }
    // 文件卡（第四轮反馈 6）：present 工具交付的文件列表。
    if (message.role == 'files') {
      return DeliverablesCard(
        files: message.files,
        colors: colors,
        gateway: state.gateway,
        cwd: _sessionCwd(state),
      );
    }
    // 命令卡（第六轮反馈 m03878）：斜杠命令执行的本地回执——
    /// 首行命令行（terminal 图标），次行 ✓/✗ 结果。仅本机内存，不入历史。
    if (message.role == 'command') {
      final lines = message.text.split('\n');
      final failed = message.text.contains('\n✗');
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: colors.bgLayer1,
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
          border: Border.all(color: colors.inputBorder),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.terminal,
              size: 15,
              color: failed ? colors.danger : colors.chipSelectedFg,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    lines.first,
                    style: DsTypography.small.copyWith(
                      color: colors.labelPrimary,
                      fontFamily: 'monospace',
                    ),
                  ),
                  if (lines.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        lines.skip(1).join('\n'),
                        style: DsTypography.small.copyWith(
                          color: failed ? colors.danger : colors.labelTertiary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // 复制整张命令卡（首行命令 + 结果全文）：命令输出常在别处要复用，
            // 长按选词对卡里的小字不好使（IKX5MV 验收要求「带复制」）。
            Tooltip(
              message: L10n.tr('chatui.s29'),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: message.text));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(L10n.tr('chatui.s30'))),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    Icons.copy,
                    size: 15,
                    color: colors.labelTertiary,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    // 一轮 turn 失败（模型限流 / 额度 / 网关报错）：官方是红色错误提示，
    // 这里同样用 danger 色块呈现，而不是静默什么都不显示。
    if (message.isError) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: colors.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        ),
        child: Text(
          message.text,
          style: DsTypography.small.copyWith(color: colors.danger),
        ),
      );
    }
    // 双击复制：包在气泡/正文外，不挂 onLongPress（否则选词手柄出不来）。
    // 用户气泡宽度随可见页面宽度缩放（issue #1：固定 280dp 不随屏宽走）。
    // LayoutBuilder 取父级可用宽 × userBubbleMaxFraction，自动涵盖列表
    // padding 与平板分栏；360dp 屏 ≈ 279dp 与官方基准一致。
    // 桥会给用户消息首行拼一段 `[client-brief] …` 环境简报（2026-12-13 实测）；
    // 那是元信息，气泡里只显示用户真正打的字。
    final userShownText = withoutClientBrief(message.text);
    final bubble = message.role == 'user'
        ? LayoutBuilder(
            builder: (context, box) {
              final page = MediaQuery.sizeOf(context).width;
              final avail = box.maxWidth.isFinite ? box.maxWidth : page;
              return Align(
                alignment: Alignment.centerRight,
                child: Container(
                  margin: const EdgeInsets.only(left: DsSpacing.hMargin),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  constraints: BoxConstraints(
                    maxWidth: avail * DsSpacing.userBubbleMaxFraction,
                  ),
                  decoration: BoxDecoration(
                    color: colors.userBubble,
                    borderRadius: BorderRadius.circular(DsSpacing.bubbleRadius),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 历史图片（attachment 引用；真机反馈 2026-11-04 第 1 项）。
                      for (final ref in imageRefsOf(message.images))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: DsChatImage(
                            ref: ref,
                            colors: colors,
                            fetcher: imageFetcher!,
                          ),
                        ),
                      // 随消息发出的附件（粘贴长文 / 选中的文件）：历史里只带
                      // 引用与名字，画成文件卡即可（2026-12-12「自己发的文件
                      // 看不到」）。
                      for (final ref in message.attachments)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: DsAttachmentCard(ref: ref, colors: colors),
                        ),
                      // 排队中的消息：内核等本轮结束才落 user/message，界面先把
                      // 状态说清楚（运行中 + 排队模式 + 尚未落库的用户消息；对照
                      // dsh-go PendingPrompt.queued 的排队气泡）。
                      if (queued)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            L10n.tr('chatui.s31'),
                            style: DsTypography.caption.copyWith(
                              color: colors.userBubbleText.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ),
                      if (userShownText.isNotEmpty)
                        Text(
                          userShownText,
                          style: DsTypography.base.copyWith(
                            color: colors.userBubbleText,
                            height: 24 / 16,
                          ),
                        ),
                    ],
                  ),
                ),
              ); // Align（气泡容器，return 结束）
            },
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (message.reasoning.isNotEmpty)
                ThinkingRow(
                  text: message.reasoning,
                  colors: colors,
                  // concise 档折叠态只留标题，不显示正文预览。
                  showPreview:
                      appSettings.workStepsDetail.settledReasoningPreview,
                  // 粘性收起条：展开的思考全文滑出视口顶后，顶部留快捷收起。
                  stickyState: state,
                  stickyKey: 'think${message.seq}_$index',
                  translator: state.translatorIfSupported,
                  sessionId: state.sessionId,
                ),
              // 助手消息自带的图片块（桥把正文里的图片标记换成 {type:'image'}，
              // 见 bridge chat/assistant-images.ts）。用户气泡早就渲染 message.images，
              // 助手这一侧此前只认交接占位符 —— 于是「助手发图」在手机上永远看不见。
              for (final ref in imageRefsOf(message.images))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: DsChatImage(
                    ref: ref,
                    colors: colors,
                    fetcher: imageFetcher!,
                  ),
                ),
              // 纯文本模型的图片交接（反馈第 8 条手机端显示回路）：
              // 文本里的 [Image: source: .../<sha256>.<ext>] 占位换成取回的图。
              if (_handoff != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: DsChatImage(
                    ref: _handoff!,
                    colors: colors,
                    fetcher: imageFetcher!,
                  ),
                ),
              // AI 显式标识：行内挂在正文最后一个字后面（鸿蒙 50104 §12.17），
              // 见 ui/ai_origin_mark.dart 与 DsMarkdownView 的 aiMark。
              _withTranslation(
                state,
                colors,
                message.text,
                (aiTail) => DsMarkdownView(
                  text: message.text,
                  colors: colors,
                  aiMark: true,
                  // 「译」胶囊跟角标同行（用户 2026-12-12 口径）。
                  aiMarkTail: aiTail,
                  cwd: sessionCwdOf(state),
                  cwdOf: () => sessionCwdOf(state),
                  loadImageBytes: (path) =>
                      loadWorkspaceImageBytes(state, path),
                  // 正文里的工作区路径（`/abs/x.md`、`docs/x.md`）点击进全屏查看；
                  // http/https 仍走系统浏览器（见 md_view 的兜底分支）。
                  onOpenPath: (raw) =>
                      openWorkspacePath(context, state, raw, colors: colors),
                ),
              ),
              // 助手正文里提到的媒体（桥 media-blocks-v1，2026-11-27）：
              // 图片出图、视频/音频出文件行；块里只有路径，字节走
              // roots/resolve → roots/{rootId}/content 两步取。
              ..._trailingMediaTiles(message, colors),
              DsMessageActions(
                colors: colors,
                text: message.text,
                sentAt: message.startedAt,
                // 2026-12-13 用户口径：回复的时间挂在动作条尾（分叉图标后面）。
                showTime: true,
                messageSeq: message.seq,
                onQuote: message.seq >= 0 ? state.quoteFrom : null,
                // 只有已落库的消息才有服务端 seq；流式消息 seq=-1 不给入口。
                // session-fork-v1 缺失时「从此消息分叉」也不给（fork 帧会 404）。
                onFork:
                    message.seq >= 0 &&
                        CapabilityGate.enabled(
                          state.gateway,
                          DsCapabilities.sessionFork,
                        )
                    ? () => state.forkAt(message.seq)
                    : null,
              ),
            ],
          );
    final body = GestureDetector(
      onDoubleTap: () => _copyAll(context),
      child: bubble,
    );
    // 时间戳：用户消息挂气泡下方；助手回复的时间在动作条尾部（分叉图标后），
    // 这里不再重复画（2026-12-13 用户口径）。
    final sentAt = message.startedAt;
    if (message.isUser == false || message.streaming || sentAt == null) {
      return body;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        body,
        MessageTimeLabel(at: sentAt, colors: colors, alignEnd: true),
      ],
    );
  }
}

class StreamingItem extends StatelessWidget {
  const StreamingItem({super.key, required this.state, required this.colors});

  final ChatState state;
  final DsColors colors;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.streamReasoning.isNotEmpty)
          ThinkingRow(
            text: state.streamReasoning,
            colors: colors,
            streaming: true,
            answerStarted: state.streamText.isNotEmpty,
            stickyState: state,
            stickyKey: 'thinkStream',
            translator: state.translatorIfSupported,
            sessionId: state.sessionId,
          ),
        // 流式回复同样带行内 AI 显式标识（内容一边生成一边可读）。
        _withTranslation(
          state,
          colors,
          state.streamText,
          (aiTail) => DsMarkdownView(
            text: state.streamText,
            colors: colors,
            streaming: true,
            aiMark: true,
            aiMarkTail: aiTail,
            cwd: sessionCwdOf(state),
            cwdOf: () => sessionCwdOf(state),
            loadImageBytes: (path) => loadWorkspaceImageBytes(state, path),
            onOpenPath: (raw) =>
                openWorkspacePath(context, state, raw, colors: colors),
          ),
        ),
      ],
    );
  }
}

// ---------- 文件卡（第四轮反馈 6：deliverables/presented） ----------

/// 交付文件卡：图标 + 文件名 + 描述（第四轮反馈 6 + m03452 改进）。
/// 点击：.md/.markdown → 全屏 Markdown 渲染页（resolve + readContent 取字节）；
/// 其他类型 → 系统打开（openFile，FileProvider + ACTION_VIEW）；
/// 都失败回退系统分享。md 渲染页需要 gateway（长文档滚动可读）。
class DeliverablesCard extends StatelessWidget {
  const DeliverablesCard({
    super.key,
    required this.files,
    required this.colors,
    required this.gateway,
    this.cwd,
  });

  final List<DeliverableFile> files;
  final DsColors colors;

  /// 当前会话的 gateway（resolve/readContent/openFile 都要走 REST）。
  final GatewayClient gateway;

  /// 会话绝对路径：卡片里的相对路径靠它补全（见 `absolutizeWorkspacePath`）。
  final String? cwd;

  void _open(BuildContext context, DeliverableFile f) {
    openWorkspaceFile(
      context,
      gateway: gateway,
      path: f.path,
      name: f.name,
      colors: colors,
      cwd: cwd,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: colors.bgLayer1,
        borderRadius: BorderRadius.circular(DsSpacing.bubbleRadius),
        border: Border.all(color: colors.borderL2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final f in files)
            InkWell(
              onTap: () => _open(context, f),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.insert_drive_file_outlined,
                      size: 22,
                      color: colors.brand,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DsTypography.base.copyWith(
                              color: colors.labelPrimary,
                            ),
                          ),
                          if (f.description != null &&
                              f.description!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                f.description!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: DsTypography.small.copyWith(
                                  color: colors.labelTertiary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.ios_share, // md 卡片也用它（点开即预览）
                      size: 16,
                      color: colors.labelTertiary,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
