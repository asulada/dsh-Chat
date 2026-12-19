// 会话列表：居中锚定的两段滚动。
//
// 结构移植自 dsh-go 的 chat_list.dart（app/lib/ui/chat/chat_list.dart）：
// 用 CustomScrollView 的 center + anchor 把列表拆成两段——
//
//   before 段：打开会话时就有的历史，**反向生长**（最新的那行贴着零滚动线，
//              更早的历史往上长）；
//   center 段：这次会话里新来的内容，**正向生长**（往下长）。
//
// 为什么这样切：反向段前插更早的历史时，老内容的「离零滚动线的距离」不变，
// 可见内容不跳位——不用再手写锚点校正。
// 不变量（探针实测，test/chat_list_geometry_test.dart）：
//   before 段的 delegate 下标 i → 行数组 rows[split-1-i]；
//   前插 n 条更早历史时，行数组头部多 n、split 同样多 n，
//   于是老内容的 delegate 下标不变 → 位置不变。
//
// anchor 由「输入条占了多高」推出：零滚动线落在视口底部往上
// (视口高 - 输入条高) 的位置，正文视口的底部因此和输入条上沿对齐。

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/dlog.dart';
import '../bridge/gateway_api.dart';
import '../bridge/gateway_events.dart';
import '../bridge/history_questions.dart';
import '../bridge/models.dart';
import '../design/app_settings.dart';
import '../design/tokens.dart';
import 'chat_directory.dart';
import 'chat_directory_scan.dart';
import 'chat_expand_state.dart';
import 'chat_list_reveal.dart';
import 'chat_row_gap.dart';
import 'window_class.dart';
import 'chat_row_view.dart';
import 'chat_rows.dart';
import 'chat_state.dart';
import 'chat_sticky_collapse.dart';
import 'jump_hint.dart';
import 'pinned_question.dart';
import 'quote_preview.dart';
import 'scroll_follow.dart';
import 'work_steps.dart';

/// 轮尾行点按：整轮的过程组一起开合。
///
/// 组内任一已展开 → 全部收起；都没展开 → 全部展开。
void toggleTurn(ChatState state, TurnRange turn) {
  final keys = <String>[];
  for (var i = turn.start + 1; i < turn.end; i++) {
    final m = state.messages[i];
    if (m.isProcess) keys.add(processGroupKeyOf(m));
  }
  var anyOpen = false;
  for (final key in keys) {
    if (state.isGroupExpanded(key)) {
      anyOpen = true;
      break;
    }
  }
  for (final key in keys) {
    state.toggleProcessGroup(key, open: !anyOpen);
  }
}

/// 会话列表。
class ChatList extends StatefulWidget {
  const ChatList({
    super.key,
    required this.state,
    required this.colors,
    this.onToggleTurn,
    this.trailing,
  });

  final ChatState state;
  final DsColors colors;

  /// 轮尾行点按：整轮过程组一起开合。
  final void Function(TurnRange turn)? onToggleTurn;

  /// 排在正文流末尾的附加内容（HITL 提问/审批卡）。
  ///
  /// 2026-11-28 起 HITL 卡不再钉在列表上方单独占屏，而是作为一个 sliver 跟着
  /// 大家一起滚——用户滑上去看上下文时它自然滚出视野，键盘弹起也不会把它挤成
  /// 整屏。放在尾部留白之前，滚到底时卡片仍停在渐隐带之上。
  final Widget? trailing;

  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  final _scroll = ScrollController();

  final _centerKey = const ValueKey<String>('chat-list-center');

  /// 列表容器 context（量粘性条/标题行用，零 GlobalKey；见 StickyCollapseWiring）。
  BuildContext? _stackContext;

  /// 同帧多次 ChatState 通知只排一次帧末粘性重算（见 `_onStateChanged`）。
  bool _stickyScheduled = false;

  /// 粘性「想贴底」意图：只有用户真拖拽才撤销，滚回底部才恢复。
  /// 对照 companion ChatScrollDiag.kt:254-273：不用瞬时 isAtBottom 当跟随守卫，
  /// 否则流式每 token 重建列表会让 atBottom 翻 false 后永久自锁。
  bool _wantsBottom = kInitialWantsBottom;
  bool _atBottom = true;
  bool _scrolling = false;

  /// 选区菜单开着的时候不自动贴底。
  ///
  /// 菜单是跟着选区锚点走的浮层，正文一通滚动它就被收起来；而流式生成时每个
  /// delta 都会贴底一次——用户长按正文，菜单刚弹出来就没了（2026-12-05 真机：
  /// 「模型在思考的时候，正文长按，功能框刚弹出来就没了」）。所以只要有选区，
  /// 跟随就暂停；选区收起后再补一次。
  bool _selectionHeld = false;

  /// 上一帧的视口高度：变矮说明底部多了条东西（排队条/思考中条/键盘），
  /// 见 `_onScrollMetrics`。
  double _lastMetricsViewport = 0;

  /// 上一帧的可滚动长度：视口变矮时它会等量变大，用来判「刚才是不是就在底部」。
  ///
  /// 2026-12-05 真机：「不在正文最底部输入文字到输入框，就会自动跳到最底部」——
  /// 输入框随着草稿换行长高，视口就矮一截，列表就当成「贴底被顶掉了」补滚一次。
  /// 只认「刚才真在底部」这一种情形，往上翻着读的时候一律不动。
  double _lastMetricsExtent = 0;

  /// 这一趟下拉在最顶已经拽出去多少逻辑像素（松手归零）。
  ///
  /// 用户口径（2026-12-10）：「翻到『加载更早消息』这一行，再从上往下滑动一次
  /// 就加载」，所以不再要求点按钮——拽够 [kOlderAutoLoadPull] 自动翻一页。
  double _topPull = 0;

  /// 这一趟下拉已经翻过页了：一次手势只翻一页，继续拽不再叠加。
  ///
  /// 不挡的话，一次 120 的下拉会在第 2 步翻一页、第 4 步又翻一页（阈值 48），
  /// 手指还在屏幕上就多拉了一页。松手（`ScrollEndNotification`）才解禁。
  bool _olderPulledInGesture = false;

  /// 本轮滚动开始时的可滚动长度：解冻后只在「内容真的长高了」时才补滚底，
  /// 免得把输入框为了露出光标而做的自滚拽回底部（见 shouldRepinAfterSettle）。
  double _extentAtScrollStart = 0;

  /// 上次看到的 `ChatState.sendEpoch`：变了说明用户刚点了发送。
  ///
  /// 用户往上翻历史时 `_wantsBottom` 被置 false，他自己发的消息进来也不会
  /// 触发跟随——可那条消息本来就是他发的，他要看的是它和随后的回答
  /// （2026-12-04 真机反馈「发送后不会自动拉到正文最底部，还停在原来的地方」）。
  int _seenSendEpoch = 0;

  /// 上次看到的 `ChatState.quoteJumpEpoch`：变了说明用户点了引用横幅。
  int _seenQuoteJump = 0;

  /// 上次看到的 `ChatState.revealEpoch`：变了说明有人要求滚到指定消息（上游新能力）。
  int _seenRevealEpoch = 0;

  /// 刚跳到的那一行（亮一下再灭，见 `_flashRow`）；null = 没有。
  String? _flashKey;

  /// 高亮保持多久：够看清楚是哪一条，又不至于长期糊着正文。
  ///
  /// 与 §4 的动效登记无关（这是「停留时长」不是动效曲线），就近写在这里，
  /// 同本文件既有的 `Duration(milliseconds: 200)`。
  static const _quoteFlashHold = Duration(milliseconds: 1200);

  Timer? _flashTimer;

  Timer? _settleTimer;
  String? _sessionId;

  /// 派生出的行序列（行模型见 chat_rows.dart）。
  List<ChatRow> _rows = const [];
  Map<String, int> _index = const {};

  /// 这一帧真正挂在树上、带 `ValueKey<String>(row.key)` 的行。
  ///
  /// 曾经给每行配一个 GlobalKey（`_rowKeys`）好让跳转 `findRenderObject`，
  /// 但那类 key 一旦被框架「搬」到另一个 sliver（本页是上下两段
  /// `SliverList` 拼的，`_split` 一动同一行就换段），旧 sliver 的
  /// renderObject 这一帧没更新，就会报
  /// `Duplicate GlobalKey detected in widget tree`——2026-12-12 真机
  /// 21:55/21:56 连续两次，排查见 `reports/调查报告-偶发灰块-20261212.md`。
  /// 现在改成按需遍历元素树找行：值 key 不参与框架的身份判定，搬来搬去无害。
  Map<String, BuildContext> _mountedRows() {
    final out = <String, BuildContext>{};
    final root = _stackContext;
    if (root == null) return out;
    void visit(Element e) {
      try {
        final w = e.widget;
        if (w is KeyedSubtree) {
          final k = w.key;
          if (k is ValueKey<String>) out[k.value] = e;
        }
        e.visitChildElements(visit);
      } catch (_) {
        // 停用/失效元素（重建中途）直接跳过：跳转下一轮再说。
      }
    }

    visit(root as Element);
    return out;
  }

  /// 目录条目（按行序列指纹缓存：每条要跑一次空白折叠正则，
  /// 流式期间 build 每帧都来，不能每次现算）。
  List<ChatDirectoryEntry> _dirEntries = const [];
  Object? _dirSignature;

  /// 「读取全部轮次」向服务端扫到的提问（升序，跨会话切换即弃）。
  List<ChatDirectoryEntry> _scannedTurns = const [];
  bool _scanning = false;

  /// 目录/引用跳转正在往前翻页（`_jumpToEntry`）；正文顶上显示进度浮标。
  bool _jumping = false;

  /// 这次跳转已经翻过去的页数（浮标文字用）。
  int _jumpPages = 0;

  /// 目录面板订阅的快照源：翻页时面板就地刷新，不再关掉重开。
  final ValueNotifier<ChatDirectoryView> _dirFeed =
      ValueNotifier<ChatDirectoryView>(
    const ChatDirectoryView(entries: [], hasOlder: false),
  );

  /// 行级 widget 缓存：行对象、上方向距、正文列宽都没变就复用同一个 widget。
  /// 行内容来自行自身的才进缓存（ChatRow.cacheable），流式正文不进。
  final Map<
    String,
    ({ChatRow row, double gap, double columnMax, Widget widget})
  >
  _built = {};

  /// 上一批行的主键，用来判「哪些是新行」（新行播入场动画）。
  Set<String> _previousKeys = const {};

  /// 派生输入指纹：变了才重算。
  Object? _rowsSignature;

  /// 上一次派生的输入行数组（用来判前插）。
  List<ChatMessage> _previousMessages = const [];

  /// 视口高度（anchor 要用）。
  double _viewport = 0;

  @override
  void initState() {
    super.initState();
    _sessionId = widget.state.sessionId;
    _seenSendEpoch = widget.state.sendEpoch;
    _seenQuoteJump = widget.state.quoteJumpEpoch;
    _seenRevealEpoch = widget.state.revealEpoch;
    _scroll.addListener(_onScrollPosition);
    widget.state.addListener(_onStateChanged);
    FocusManager.instance.addListener(_onFocusChanged);
    // 初始打开会话：直接滚到底（官方行为，从最新消息开始看）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void didUpdateWidget(covariant ChatList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      oldWidget.state.removeListener(_onStateChanged);
      widget.state.addListener(_onStateChanged);
      _resetForSession();
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _flashTimer?.cancel();
    widget.state.removeListener(_onStateChanged);
    FocusManager.instance.removeListener(_onFocusChanged);
    _dirFeed.dispose();
    _scroll.removeListener(_onScrollPosition);
    _scroll.dispose();
    super.dispose();
  }

  void _resetForSession() {
    _sessionId = widget.state.sessionId;
    _wantsBottom = kInitialWantsBottom;
    _atBottom = true;
    _scrolling = false;
    _seenSendEpoch = widget.state.sendEpoch;
    _seenQuoteJump = widget.state.quoteJumpEpoch;
    _seenRevealEpoch = widget.state.revealEpoch;
    // 高亮属于上一个会话的某一行，换会话就一起灭掉。
    _flashTimer?.cancel();
    _flashTimer = null;
    _flashKey = null;
    // 视口快照也归零：新会话第一帧只当基准，别拿上一会话的量去判「贴底被顶掉」。
    _lastMetricsViewport = 0;
    _lastMetricsExtent = 0;
    _built.clear();
    _dirSignature = null;
    _scannedTurns = const [];
    _scanning = false;
    _previousKeys = const {};
    // 钉住卡属于上一个会话的提问：一起清（新会话的提问由 _deriveRows 重新认）。
    _questionKey = null;
    _questionText = '';
    _questionImages = 0;
    _questionStuck = false;
    _questionExpanded = false;
    _questionRows = const [];
    _questionSpan.clear();
    // 目录：换会话后「读到的全部轮次」属于上一个会话，必须丢掉
    // （否则新会话的目录里挂着旧会话的提问）。
    _scannedTurns = const [];
    _dirEntries = const [];
    _dirSignature = null;
    _scrollToBottomDeferred(animated: false);
  }

  // ---- 判据入口（全部走 scroll_follow.dart 的可单测纯函数）----

  /// ScrollController 监听：程序滚动与用户滚动都会触发，用同一口径算 atBottom。
  void _onScrollPosition() {
    if (!mounted) return;
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final atBottom = computeAtBottom(
      maxScrollExtent: pos.maxScrollExtent,
      pixels: pos.pixels,
    );
    if (atBottom != _atBottom) {
      final wasAtBottom = _atBottom;
      _atBottom = atBottom;
      // 用户滚回底部 → 恢复粘性意图（唯一恢复通道）。
      if (!wasAtBottom && atBottom) _wantsBottom = true;
      _markListDirty();
    }
    // 滚一下就重新量提问行（钉住卡跟着显隐）。放到帧末量：滚动通知可能发生在
    // 布局阶段，那时 setState 会炸。
    _scheduleQuestionPinSync();
    _updateSticky();
  }

  // ---- 顶部粘性收起条 ----

  /// 粘性条的显示与否：被跟踪块的标题行完全滑出视口顶后接管。
  ///
  /// 只跟一个块（用户 2026-11-30 拍板）：展开新块时旧的解除锁定但保持展开。
  void _updateSticky() {
    try {
      _recomputeSticky();
    } catch (_) {
      // 兜底：粘性条只是视觉装饰，任何取值异常都不许抛进帧回调
      // （2026-12-13 红屏就是帧回调里抛 FlutterError 每帧复发）。
      if (widget.state.stickyVisible) widget.state.setStickyVisible(false);
    }
  }

  void _recomputeSticky() {
    final state = widget.state;
    final entry = state.trackedEntry;
    if (entry == null) {
      if (state.stickyVisible) state.setStickyVisible(false);
      return;
    }
    final stackBox = liveRenderBox(_stackContext);
    if (stackBox == null) {
      if (state.stickyVisible) state.setStickyVisible(false);
      return;
    }
    // 标题行已被列表回收（滑出缓存区）：它只可能在视口上方，直接让顶栏接管。
    // 以前这里直接收顶栏，于是「滚过头」时顶栏闪没（用户 2026-12-10 反馈）。
    final anchor = entry.measureHeader(stackBox);
    if (anchor == null) {
      final visible = entry.isExpanded();
      if (visible != state.stickyVisible) state.setStickyVisible(visible);
      return;
    }
    final visible = anchor.top + anchor.height <= 0;
    if (visible != state.stickyVisible) state.setStickyVisible(visible);
  }

  /// 按 key 找元素再取 RenderBox（不用 GlobalKey，见 StickyCollapseWiring.bodyKey）。
  ///
  /// 遍历只发生在用户点「收起」时，不在滚动帧里，代价可忽略。
  RenderBox? _renderBoxByKey(Key key) {
    final root = _stackContext;
    if (root is! Element) return null;
    Element? hit;
    void visit(Element e) {
      if (hit != null) return;
      if (e.widget.key == key) {
        hit = e;
        return;
      }
      e.visitChildElements(visit);
    }

    visit(root);
    final box = hit?.renderObject as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    return box;
  }

  /// 收起粘性块：折叠后补偿滚动位置，视线不跳。
  void _collapseSticky() {
    final state = widget.state;
    final entry = state.trackedEntry;
    if (entry == null) return;
    // 被折叠掉、且位于视口顶以上的高度 = 折叠后要把滚动位置补回去的量。
    var delta = 0.0;
    final stackBox = liveRenderBox(_stackContext);
    final bodyBox = _renderBoxByKey(entry.bodyKey);
    if (stackBox != null && bodyBox != null && bodyBox.hasSize) {
      final top = bodyBox.localToGlobal(Offset.zero, ancestor: stackBox).dy;
      final h = bodyBox.size.height;
      delta = (-top).clamp(0.0, h);
    }
    entry.onCollapse();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (delta <= 0) return;
      final pos = _scroll.position;
      final target = (pos.pixels + delta).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    });
  }

  /// 点粘性条标题：回到该块的展开处。
  void _jumpToSticky() {
    final state = widget.state;
    final entry = state.trackedEntry;
    if (entry == null) return;
    final ctx = entry.headerContext();
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.0,
      duration: const Duration(milliseconds: 200),
    );
  }

  /// 帧末量一次钉住卡（同一帧里多次请求只排一次）。
  void _scheduleQuestionPinSync() {
    if (_questionSyncScheduled) return;
    _questionSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _questionSyncScheduled = false;
      _syncQuestionPin();
    });
  }

  /// 量提问行的位置，决定顶部钉哪一条（没有就收起卡片）。
  ///
  /// 判据是纯函数 [pickPinnedQuestion]（有单测）；这里只负责取几何、落状态。
  /// 行滚远了会被回收，所以每条量到的位置都按内容坐标记进 [\_questionSpan]，
  /// 回收之后仍能判断它是否已经翻到视口上方。
  void _syncQuestionPin() {
    if (!mounted || !_scroll.hasClients) return;
    if (_questionRows.isEmpty) {
      _applyQuestionPin(null);
      return;
    }
    final viewBox = _scrollViewKey.currentContext?.findRenderObject();
    if (viewBox is! RenderBox || !viewBox.hasSize) return;
    final offset = _scroll.offset;
    // 先记下「最靠前那条还在场的行」的下标：列表按行序连续构建，比它更靠前的
    // 行一定在视口上方（已被回收），这样没构建出来的提问行也能判出方位。
    final mountedRows = _mountedRows();
    var firstBuiltIndex = -1;
    for (final entry in mountedRows.entries) {
      final index = _index[entry.key];
      if (index == null) continue;
      final box = liveRenderBox(entry.value);
      if (box == null) continue;
      if (firstBuiltIndex < 0 || index < firstBuiltIndex) {
        firstBuiltIndex = index;
      }
    }
    // 再把当前真被构建的提问行量一遍（回收后靠 [_questionSpan] 继续判断）。
    for (final q in _questionRows) {
      final box = liveRenderBox(mountedRows[q.key]);
      if (box == null) continue;
      final top = offset + box.localToGlobal(Offset.zero, ancestor: viewBox).dy;
      _questionSpan[q.key] = (top: top, bottom: top + box.size.height);
    }
    // 一行都没构建出来时判不了，保持现状，别把卡片无端撤掉。
    if (firstBuiltIndex < 0) return;
    final candidates = <QuestionPinCandidate>[];
    for (final q in _questionRows) {
      final span = _questionSpan[q.key];
      if (span != null) {
        candidates.add(
          QuestionPinCandidate(key: q.key, top: span.top, bottom: span.bottom),
        );
      } else if ((_index[q.key] ?? -1) >= 0 && _index[q.key]! < firstBuiltIndex) {
        // 从没被构建过、但排在最前那条在场行之前 —— 它一定在视口上方。
        // （2026-12-03 真机反馈：从没构建过的更早提问会让卡片整个不出现；
        //  2026-12-04 真机反馈：只有一条提问且它就被回收时同样不出现，
        //  所以判据从「比最前的已构建提问行更前」放宽到「比最前的已构建行更前」。）
        candidates.add(
          QuestionPinCandidate(
            key: q.key,
            top: double.negativeInfinity,
            bottom: double.negativeInfinity,
          ),
        );
      }
    }
    _applyQuestionPin(
      pickPinnedQuestion(candidates: candidates, scrollOffset: offset),
    );
  }

  /// 把「该钉哪条」落到状态上；只有真的变了才重建。
  void _applyQuestionPin(String? key) {
    ({String key, String text, int images})? row;
    for (final q in _questionRows) {
      if (q.key == key) {
        row = q;
        break;
      }
    }
    final stuck = row != null;
    final changed = row?.key != _questionKey;
    if (!changed && stuck == _questionStuck) return;
    setState(() {
      _questionKey = row?.key;
      _questionText = row?.text ?? '';
      _questionImages = row?.images ?? 0;
      _questionStuck = stuck;
      // 换了内容、或提问又回到视野：卡片收起，别拿旧展开态挡着正文。
      if (changed || !stuck) _questionExpanded = false;
    });
  }

  /// 目录条目（按行序列指纹缓存）。
  ///
  /// 每条要跑一次空白折叠正则；流式期间 build 每帧都来，不能每次现算。
  List<ChatDirectoryEntry> _directoryEntries() {
    final signature = '$_rowsSignature|${_scannedTurns.length}';
    if (_dirSignature != signature) {
      _dirSignature = signature;
      final loaded = chatDirectoryEntries(_rows);
      _dirEntries = _scannedTurns.isEmpty
          ? loaded
          : mergeDirectoryEntries(loaded, _scannedTurns);
    }
    return _dirEntries;
  }

  /// 打开正文目录，点某条就跳过去。
  ///
  /// 面板订阅 [_dirFeed]：点「加载更早的消息」就地翻页、条目自己长出来，
  /// 不再关掉重开（2026-12-02）。
  Future<void> _openDirectory() async {
    if (_directoryEntries().isEmpty) return;
    final picked = await showChatDirectory(
      context,
      colors: widget.colors,
      feed: _dirFeed,
      onScan: _scanAllTurns,
    );
    if (picked == null || !mounted) return;
    await _jumpToEntry(picked);
    if (!mounted) return;
    // 翻到底也没把那一轮带进正文（更早的历史被桥裁剪过）：明确说一句，
    // 否则浮标消失、界面没动，用户不知道是失败了还是跳错了（2026-12-11）。
    if (!_index.containsKey(picked)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('没能在正文里找到这一轮（更早的历史可能已被裁剪）')),
      );
    }
  }

  /// 向服务端把这一会话的全部提问读一遍（目录顶部「读取全部轮次」）。
  ///
  /// 只读：不往正文里塞消息，点某一轮时才由 [_jumpToEntry] 按需翻页。
  Future<void> _scanAllTurns() async {
    final state = widget.state;
    final id = state.sessionId;
    if (id == null || id.isEmpty || _scanning) return;
    final before = _oldestSeq(state);
    if (before == null) return;
    setState(() => _scanning = true);
    _publishDirectory(_dirEntries);
    try {
      final turns = await _scanTurns(state, id, before);
      if (!mounted || state.sessionId != id) return;
      _scannedTurns = turns;
      DshLog.w('ui directory scan id=$id turns=${turns.length}');
    } catch (e) {
      DshLog.w('ui directory scan failed id=$id $e');
    } finally {
      if (mounted && state.sessionId == id) {
        setState(() => _scanning = false);
        _publishDirectory(_directoryEntries());
      }
    }
  }

  /// 扫这一会话更早的提问：优先窄口帧，被拒就退回逐页 history。
  ///
  /// `history-questions`（能力位 `history-questions-v1`）由服务端自己翻页、
  /// 只回每轮那句提问，比逐页拉全文便宜一个量级；只有老桥**在帧上回
  /// `UNKNOWN_TYPE` / `NOT_IMPLEMENTED`** 时才回到逐页那条路（宪法「客户端
  /// 先帧、后回落」，且回落原因要说得清）。
  Future<List<ChatDirectoryEntry>> _scanTurns(
    ChatState state,
    String id,
    int before,
  ) async {
    final gateway = state.gateway;
    if (gateway.hasFrame(historyQuestionsFrame)) {
      try {
        return await scanSessionQuestions(
          fetch: (cursor) => gateway.historyQuestions(id, beforeSeq: cursor),
          beforeSeq: before,
        );
      } on RequestException catch (e) {
        if (e.code != 'UNKNOWN_TYPE' && e.code != 'NOT_IMPLEMENTED') rethrow;
        DshLog.w('ui directory scan 帧被拒 ${e.code}，回退逐页 history');
      }
    }
    return scanSessionTurns(
      // compact:true（能力位 history-compact-v1）：超长字符串被桥压成
      // 「首 512 + …truncated… + 尾 512」，一整段历史的字节数能小一个量级；
      // 目录只要提问前 42 个字，摘要够用（2026-12-02 用户反馈翻全部轮次太慢）。
      fetch: (cursor) => gateway.history(
        id,
        maxMessages: 200,
        beforeSeq: cursor,
        compact: true,
      ),
      beforeSeq: before,
    );
  }

  /// 已加载消息里最老的 seq（扫描起点）。
  int? _oldestSeq(ChatState state) {
    int? oldest;
    for (final m in state.messages) {
      final seq = m.seq;
      if (seq < 0) continue;
      if (oldest == null || seq < oldest) oldest = seq;
    }
    return oldest;
  }

  /// 跳到目录点中的那一轮：目标行还没进正文时先往前翻页，翻到了再跳。
  ///
  /// 2026-12-11 用户反馈：「正文目录点击用户回答进行跳转，加载数据没有任何提示，
  /// 过一段时间才跳过去」——翻页期间界面一动不动，所以这段路要挂浮标
  /// ([JumpProgressHint])：`_jumping` 期间正文顶上显示「正在向前翻页… 已翻 N 页」。
  Future<void> _jumpToEntry(String key) async {
    // 目标行就在正文里（含引用横幅那种「已加载但没构建」）：不用翻，直接跳。
    if (_index.containsKey(key) || !widget.state.historyHasMore) {
      await _jumpToRow(key);
      return;
    }
    final state = widget.state;
    final id = state.sessionId;
    setState(() {
      _jumping = true;
      _jumpPages = 0;
    });
    var round = 0;
    try {
      while (!_index.containsKey(key) && state.historyHasMore && round++ < 12) {
        final before = state.messages.length;
        await state.loadOlder();
        if (!mounted) return;
        // 翻页期间切了会话：别再往前够别人的历史。
        if (state.sessionId != id) return;
        if (!state.loadingOlder) setState(() => _jumpPages = round);
        // 这一页一条都没带进来（请求失败、或服务端回了个空页）：
        // 再往前够也是白跑，立刻收手，别把 12 次往返全打完。
        if (state.messages.length == before) break;
      }
    } finally {
      // 失败（连翻 12 页仍没签到）/ 目标被裁剪时也要撤掉浮标，
      // 否则它会永远挂在顶上转圈。
      if (mounted) setState(() => _jumping = false);
    }
    await _jumpToRow(key);
  }

  /// 引用横幅被点（2026-12-08）：正文滚到被引用的那条消息再亮一下。
  ///
  /// 用户的原话是「引用的太多，看不到引用的完整内容」——横幅只有两行，
  /// 与其把横幅撑高，不如让他一眼跳回原文。
  Future<void> _jumpToQuote(QuoteTarget quote) async {
    final key = quote.rowKey;
    if (key == null || !_scroll.hasClients) return;
    // 先把「想贴底」撤掉：_onStateChanged 紧接着还会调一次 _followBottom()，
    // 而这次跳转在翻页时会让出执行权，不先撤就会被拽回最底部再跳回来。
    _wantsBottom = false;
    await _jumpToEntry(key);
    if (!mounted) return;
    if (!_index.containsKey(key)) {
      _quoteJumpMissed();
      return;
    }
    _flashRow(key);
  }

  /// 让 [key] 这一行闪一下底色：一堆相似气泡里，只说「跳过去了」看不出来是哪条。
  void _flashRow(String key) {
    _flashTimer?.cancel();
    if (!mounted) return;
    _built.remove(key);
    setState(() => _flashKey = key);
    _flashTimer = Timer(_quoteFlashHold, () {
      if (!mounted) return;
      _built.remove(key);
      setState(() => _flashKey = null);
    });
  }

  /// 被引用的那条不在当前正文里（中途回复被收起 / 历史被裁剪）：给一句实话。
  void _quoteJumpMissed() {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('被引用的消息不在正文里（可能已收起或被裁剪）')),
    );
  }

  /// 跳过去之后的底色高亮；[flashing] 为假时原样返回。
  Widget _flashBand(bool flashing, Widget child) {
    if (!flashing) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: widget.colors.mdCitationBg,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
      ),
      child: child,
    );
  }

  /// 把目录快照推给面板。
  ///
  /// 必须帧后再推：build 期间给 ValueNotifier 赋值会同步通知监听者，面板就得
  /// 在自己的 build 里 markNeedsBuild——Flutter 不允许。晚一帧对目录无感。
  void _publishDirectory(List<ChatDirectoryEntry> entries) {
    final state = widget.state;
    final view = ChatDirectoryView(
      entries: entries,
      hasOlder: state.historyHasMore,
      loading: state.loadingOlder,
      scanning: _scanning,
      full: _scannedTurns.isNotEmpty,
    );
    final old = _dirFeed.value;
    if (identical(old.entries, view.entries) &&
        old.hasOlder == view.hasOlder &&
        old.loading == view.loading &&
        old.scanning == view.scanning &&
        old.full == view.full) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _dirFeed.value = view;
    });
  }

  /// 滚到第 [index] 行，把它的上沿对到正文区上沿。
  ///
  /// **2026-12-02 二次修正**：用户反馈「跳到的位置在目标消息上方，还得再往上
  /// 拉才能看到」。原因是懒加载列表里 `getOffsetToReveal` 给的偏移会偏——跳
  /// 过去之后上方的行才陆续构建，内容高度一变，目标就被推到视口下方，而循环
  /// 又因为「像素已经等于旧 want」提前退出。改成伺服：每轮直接量目标行与视口
  /// 的全局坐标差，差多少补多少，行一挂上树就必然收敛（最多十轮）。
  /// 行还没构建时，仍按最近已构建行 + 平均行高外推一段，保证每轮都在往目标走。
  ///
  /// 全程按「行主键」定位而非旧下标：流式追加会让 `_rows` 变长，旧下标会指到
  /// 别的行上去。
  Future<void> _jumpToRow(String key) async {
    final start = _index[key];
    if (start == null || !_scroll.hasClients) return;
    // 用户主动跳到历史，就别再被新内容拽回底部。
    _wantsBottom = false;

    _scroll.position.jumpTo(
      _estimateOffsetFor(start).clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      ),
    );

    for (var round = 0; round < 10; round++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final row = _index[key];
      if (row == null) return; // 这一行没了（会话被清空/被折叠）

      final box = liveRenderBox(_mountedRows()[key]);
      if (box != null) {
        // 目标行上沿离视口上沿还有多远：正数 = 在下方（要往下滚），负数反之。
        // 以视口为坐标系原点量，避开 RenderAbstractViewport 与 RenderBox
        // 无继承关系、不能相互类型提升的坑（CI 曾报 unchecked_use_of_nullable_value）。
        final viewport = RenderAbstractViewport.of(box);
        final gap = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (gap.abs() < 1) return;
        pos.jumpTo(
          (pos.pixels + gap).clamp(pos.minScrollExtent, pos.maxScrollExtent),
        );
        continue;
      }

      // 正在前插更早的历史：这一帧别按估值外推（行缓存刚被清空、行还在重建，
      // 目标行的 box 可能暂时为空），等它落定再量。锚定不变量保证前插本身
      // 不会让可见内容跳位（before 段下标不变），所以原地等一帧是安全的。
      if (widget.state.loadingOlder) continue;

      // 目标行这一帧还没构建：拿最近的已构建行 + 平均行高外推一段。
      final nearest = _nearestBuiltIndex(row);
      if (nearest == null) return;
      final nearBox = liveRenderBox(_mountedRows()[_rows[nearest].key]);
      if (nearBox == null) return;
      final nearOffset = RenderAbstractViewport.of(nearBox)
          .getOffsetToReveal(nearBox, 0.0)
          .offset;
      final step = nearOffset + (row - nearest) * _averageRowExtent();
      pos.jumpTo(step.clamp(pos.minScrollExtent, pos.maxScrollExtent));
    }
  }

  /// 按行号在两极之间线性插值：0 → 最旧（`minScrollExtent`，负方向），
  /// 末行 → 最新（`maxScrollExtent`）。只是估值，用来把目标行滚进构建范围。
  double _estimateOffsetFor(int index) => estimateRowOffset(
    index: index,
    rowCount: _rows.length,
    minExtent: _scroll.position.minScrollExtent,
    maxExtent: _scroll.position.maxScrollExtent,
  );

  /// 离 [index] 最近、且这一帧挂在树上的行下标。
  int? _nearestBuiltIndex(int index, {Map<String, BuildContext>? mounted}) {
    int? best;
    var bestGap = 1 << 30;
    for (final key in (mounted ?? _mountedRows()).keys) {
      final i = _index[key];
      if (i == null) continue;
      final gap = (i - index).abs();
      if (gap < bestGap) {
        bestGap = gap;
        best = i;
      }
    }
    return best;
  }

  /// 平均行高（整段可滚区域 / 行数），只当外推步长用。
  double _averageRowExtent() {
    if (_rows.isEmpty) return 0;
    final pos = _scroll.position;
    final total = pos.maxScrollExtent - pos.minScrollExtent;
    if (total <= 0) return 0;
    return total / _rows.length;
  }

  /// 视口高度变了（底部条冒出来/收起来、键盘弹起）但滚动位置没变：
  /// 原本贴着底的那一行就被推到新条下面去了，这里补一次贴底。
  bool _onScrollMetrics(ScrollMetricsNotification n) {
    final m = n.metrics;
    final prev = _lastMetricsViewport;
    final prevExtent = _lastMetricsExtent;
    _lastMetricsViewport = m.viewportDimension;
    _lastMetricsExtent = m.maxScrollExtent;
    if (prev <= 0 || m.viewportDimension >= prev - 0.5) return false;
    // 选中正文时不滚：滚一下选区菜单就收起来了（见 `_selectionHeld`）。
    if (_selectionHeld) return false;
    // 用户关掉了「输入时自动滚到底部」：只有发送才跳。
    if (!appSettings.inputJumpToBottom) return false;
    if (!_wantsBottom || !_scroll.hasClients) return false;
    final pos = _scroll.position;
    // 视口变矮的必要代价是 maxScrollExtent 等量变大。只有「变矮之前就贴着底」
    // 才该跟；往上翻着读的时候距离远大于这一截，说明用户在看旧内容——不拽他下来
    // （2026-12-05 真机：输入框随草稿换行长高，正文就自己跳到最底部）。
    if (prevExtent - pos.pixels > kAtBottomTolerance) return false;
    _scrollToBottomDeferred(animated: false);
    return false;
  }

  bool _onScrollNotification(ScrollNotification n) {
    // 只有 DragScrollActivity 发出的通知带 dragDetails（程序滚动为 null）。
    if (isUserScrollGesture(n)) {
      _wantsBottom = false;
    }
    // 最顶继续往下拽：不用点「加载更早消息」，拽够一截就翻页
    // （2026-12-10 用户口径）。
    final pull = topPullOf(n);
    if (pull > 0) _pullForOlder(pull);
    if (n is ScrollEndNotification) {
      _topPull = 0;
      _olderPulledInGesture = false;
    }
    if (n is ScrollStartNotification ||
        n is ScrollUpdateNotification ||
        n is ScrollEndNotification) {
      if (!_scrolling) {
        _scrolling = true;
        _extentAtScrollStart = _scroll.hasClients
            ? _scroll.position.maxScrollExtent
            : 0;
        _markListDirty();
      }
      _restartSettleTimer();
    }
    return false;
  }

  /// 列表状态变更要走帧末刷新。
  ///
  /// `ScrollStartNotification` 不一定来自手势：内容尺寸一变，
  /// `ScrollPosition.applyNewDimensions` 也会 `beginActivity` 派发一次，
  /// 而那时正处在**布局阶段**——此时直接 `setState` 会撞
  /// 「Build scheduled during frame」（debug 断言；release 下只会白白多排一帧）。
  /// 2026-12-12 展开思考全文 + 流式追加时真机复现，修法与上游 asulada/dsh-Chat
  /// `496c202` 一致。
  void _markListDirty() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  /// 最顶再往下拽够 [kOlderAutoLoadPull] 就翻更早的一页。
  ///
  /// 与按钮同一个入口（`ChatState.loadOlder` → `loadOlderMessages`），所以
  /// 等待态、失败提示、翻页后的不跟随（`historyPageJustLoaded`）全都复用。
  /// 没开 history-v1 或已经翻到底时什么都不做——按钮本来也不出现。
  void _pullForOlder(double pull) {
    if (_olderPulledInGesture) return;
    final state = widget.state;
    if (!state.historyHasMore ||
        state.loadingOlder ||
        !CapabilityGate.enabled(state.gateway, DsCapabilities.history)) {
      _topPull = 0;
      return;
    }
    _topPull += pull;
    if (_topPull < kOlderAutoLoadPull) return;
    _topPull = 0;
    _olderPulledInGesture = true;
    unawaited(state.loadOlder());
  }

  void _restartSettleTimer() {
    _settleTimer?.cancel();
    _settleTimer = Timer(DsMotion.freezeSettle, () {
      if (!mounted) return;
      setState(() {
        _scrolling = false;
      });
      // 解冻后若仍想贴底且内容在滚动期间长高了，补一次滚底；内容没变就不动，
      // 那是输入框把光标滚进视野一类的自滚，拽回去会让正文一沉一浮。
      final extentNow = _scroll.hasClients
          ? _scroll.position.maxScrollExtent
          : 0.0;
      if (shouldRepinAfterSettle(
        wantsBottom: _wantsBottom,
        atBottom: _atBottom,
        extentWhenScrollStarted: _extentAtScrollStart,
        extentNow: extentNow,
      ) &&
          // 同上：关掉「输入时自动滚到底部」后，只为流式正文补滚底。
          (appSettings.inputJumpToBottom || widget.state.streaming)) {
        _scrollToBottomDeferred(animated: false);
      }
    });
  }

  // ---- 列表里的输入框（提问卡的自定义回答框）获得焦点 / 键盘弹起 ----

  /// 列表里的输入框拿到焦点就主动滚到底。
  ///
  /// 键盘弹起后 Flutter 只把光标「勉强塞进视口底边」，而正文视口底边正好压在
  /// 输入条上沿之下 6dp（`chatListOverlap`）并叠着渐隐羽化——塞进去的那一行
  /// 仍然被输入条盖住。2026-12-04 真机反馈「输入自定义回答，输入框被下面的
  /// 思考栏遮挡」。滚到底之后提问卡整体落在渐隐带之上，输入框自然露出来。
  void _onFocusChanged() {
    if (!mounted) return;
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return;
    // 只认列表内部的输入控件。主输入条是列表的兄弟节点，不在这个子树里；
    // 沿着祖先链一路走到它也会碰到 EditableText，必须先确认在 ChatList 内
    // （2026-12-19：点输入条把正在看旧内容的正文直接拽回底部）。
    var editableInside = false;
    var insideList = false;
    ctx.visitAncestorElements((e) {
      if (e == context) {
        insideList = true;
        return false;
      }
      if (e.widget is EditableText) editableInside = true;
      return true;
    });
    if (!insideList || !editableInside) return;
    _wantsBottom = true;
    _scrollToBottomDeferred(animated: false);
  }

  /// 列表里的输入框要求「把光标滚进视口」（`ListRevealSink` 截下来的请求）。
  ///
  /// 框架那套 `getOffsetToReveal` 在两段滚动的列表上会算错方向，把正文往下推、
  /// 输入框正好塞到输入条底下（见 `chat_list_reveal.dart` 头注释）。这里统一
  /// 换成列表自己的口径：贴底——滚到底时 trailing 最后一块停在渐隐带之上。
  ///
  /// 只在框架主动要 reveal 的那一下跳一次：拖拽滚动的路径根本不调
  /// `showOnScreen`，所以不会跟用户往上翻打架。关掉「输入时自动滚到底部」
  /// 的人连这一下也不要。
  void _revealInnerEditable() {
    if (!mounted) return;
    if (!appSettings.inputJumpToBottom) return;
    _wantsBottom = true;
    // 同步跳：这里跟框架自己那一下 `offset.moveTo(...)` 同一时机（都在
    // `EditableText` 的帧末回调里），改成 post-frame 反而要多等一帧，
    // 期间若没有新帧排进来，这跳就丢了。
    _scrollToBottom(animated: false);
  }

  /// ChatState 每次 notifyListeners（流式 delta / 提交 / 会话切换）都到这里。
  void _onStateChanged() {
    // 停用/卸载期间还可能有通知在飞（会话切换、页面退场）：越过它，
    // 否则下面排的帧回调会对着已失效的元素找 renderObject。
    if (!mounted) return;
    final sid = widget.state.sessionId;
    if (sid != _sessionId) _resetForSession();
    // 点了引用横幅（2026-12-08）：滚到被引用的那条消息再亮一下。
    // 这条要走「翻页找行」，是异步的，不能挡住后面的贴底判据。
    if (widget.state.quoteJumpEpoch != _seenQuoteJump) {
      _seenQuoteJump = widget.state.quoteJumpEpoch;
      final target = widget.state.quoteJumpTarget;
      if (target != null) unawaited(_jumpToQuote(target));
    }
    // 上游的 revealMessage：按 (seq, fromUser) 推出行主键去跳。
    if (widget.state.revealEpoch != _seenRevealEpoch) {
      _seenRevealEpoch = widget.state.revealEpoch;
      final target = widget.state.revealTarget;
      if (target != null) {
        final key = '${target.fromUser ? 'u' : 'a'}${target.seq}';
        unawaited(_jumpToEntry(key));
      }
    }
    // 用户自己刚发了消息：把「想贴底」重新点起来，并直接滚过去。
    // 不这样做的话，往上翻历史时发的消息会被「用户在看旧内容」的粘性意图拦住
    // （2026-12-04 真机反馈「发送后不会自动拉到正文最底部，还停在原来的地方」）。
    if (widget.state.sendEpoch != _seenSendEpoch) {
      _seenSendEpoch = widget.state.sendEpoch;
      _wantsBottom = true;
      _scrollToBottomDeferred(animated: true);
    }
    _followBottom();
    // 展开/收起会改块的高度与位置，粘性条的可见性要跟着重算。
    // 同帧多次通知只排一次（见 `_stickyScheduled`）。
    if (_stickyScheduled) return;
    _stickyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stickyScheduled = false;
      if (!mounted) return;
      _updateSticky();
    });
  }

  void _followBottom() {
    // 历史翻页 prepend（第二轮反馈 A）：点「加载更早消息」时用户意图是
    // 向上看旧内容，不是贴底——此时 _wantsBottom 多半仍为 true（还站在
    // 底部点的按钮），prepend 后 maxScrollExtent 暴涨会触发跳底，视觉上
    // 「新消息把旧历史冲没了」。跳过一次跟随。
    if (widget.state.historyPageJustLoaded) {
      widget.state.historyPageJustLoaded = false;
      return;
    }
    // 有选区（菜单可能正开着）就别滚：滚动会把选区菜单收掉。
    if (_selectionHeld) return;
    // 用户关掉了「输入时自动滚到底部」：状态变一下就跟过去（历史重拉、草稿换行
    // 把输入条撑高…）这件事只在他自己开着时才做。发送走 sendEpoch 那条路，
    // 模型回复是 streaming，两者都不受这个开关影响。
    if (!appSettings.inputJumpToBottom && !widget.state.streaming) return;
    final hasItems = widget.state.messages.isNotEmpty || widget.state.streaming;
    if (!shouldAutoFollow(
      wantsBottom: _wantsBottom,
      hasItems: hasItems,
      streaming: widget.state.streaming,
    )) {
      return;
    }
    _scrollToBottomDeferred(
      animated: shouldAnimateFollow(widget.state.streaming),
    );
  }

  void _scrollToBottomDeferred({required bool animated}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scrollToBottom(animated: animated);
    });
  }

  void _scrollToBottom({required bool animated}) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final target = pos.maxScrollExtent;
    if (target - pos.pixels <= kAtBottomTolerance) return;
    if (animated) {
      _scroll.animateTo(
        target,
        duration: DsMotion.scrollSettle,
        curve: Curves.easeOut,
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  // ---- 行派生与缓存 ----

  /// 选区里当前的文字（由 `SelectionArea.onSelectionChanged` 记下来）。
  ///
  /// 不在菜单回调里读 `SelectableRegionState`：Flutter-OH 3.50 的
  /// `SelectableRegionState` 没有 `getSelectedContent()`（CI 2026-12-01
  /// 报 `undefined_method`），而 widget 层的 `onSelectionChanged` 是稳定
  /// 契约，回调参数自带 `plainText`，不用碰内部状态。
  String _selectedText = '';

  /// 长按选中正文时的系统菜单：系统默认那几项照旧，我们只多一条「引用」，
  /// 并且**排在最前面**（顺序由 [selectionQuoteMenuItems] 定）。
  ///
  /// 不重写平台项：`contextMenuButtonItems` 就是当前平台的默认按钮
  /// （复制 / 全选 / iOS 的翻译与检索…），用户 2026-12-01 反馈「app 端不能
  /// 引用正文进行对话」，同时提醒过「别跟系统长按菜单冲突」——多一项、不改语义
  /// 就是不冲突的做法。
  Widget _buildSelectionMenu(
    BuildContext context,
    SelectableRegionState selectableRegionState,
  ) {
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: selectableRegionState.contextMenuAnchors,
      buttonItems: selectionQuoteMenuItems(
        selectableRegionState.contextMenuButtonItems,
        _quoteSelection,
      ),
    );
  }

  /// 把选中的文字挂到输入条上方（空选区什么都不做）。
  void _quoteSelection() {
    final picked = _selectedText.trim();
    if (picked.isNotEmpty) {
      widget.state.quoteFrom(QuoteTarget.selection(picked));
    }
    ContextMenuController.removeAny();
  }

  /// 重算行序列（输入指纹没变就不重算）。
  void _deriveRows(ChatState state) {
    final values = state.projections?['values'];
    final sessionTokens = values is Map
        ? tokenUsageTotalOf(values['tokenUsage'])
        : null;
    int? lastTurnTokens;
    for (var i = state.messages.length - 1; i >= 0; i--) {
      final m = state.messages[i];
      if (m.role == 'command') continue;
      lastTurnTokens = m.turnTokens;
      break;
    }
    final input = ChatRowsInput(
      messages: state.messages,
      folded: appSettings.foldedReplies,
      streaming: state.streaming,
      // history-v1 缺失时「加载更早消息」不出现：点下去只会 404，
      // 首屏历史本身已由老桥按旧口径返回。
      hasMoreHistory: state.historyHasMore &&
          CapabilityGate.enabled(state.gateway, DsCapabilities.history),
      historyTruncated: state.historyTruncated,
      streamingProcess: state.streamingProcess,
      streamReasoning: state.streamReasoning,
      maxTokensNotice: state.maxTokensNotice,
      linkError: state.lastError,
      // B：仅 bridge 明确 retryable 的错误给动作；429 已由 reportError 转成
      // 等待提示，不会挂可点的「重试」。
      errorRetry: state.lastErrorRetryable ? state.lastErrorRetry : null,
      sessionTokens: sessionTokens,
      lastTurnTokens: lastTurnTokens,
    );
    final signature = input.signature;
    if (signature == _rowsSignature) return;
    _rowsSignature = signature;

    final previousKeys = _previousKeys;
    final rows = deriveRows(input);
    _rows = rows;
    _index = {for (var i = 0; i < rows.length; i++) rows[i].key: i};
    _previousKeys = {for (final row in rows) row.key};

    // 前插更早历史：老行的 delegate 下标不变，可见内容不跳位
    // （见文件头的不变量说明），所以这里不需要额外的锚点校正。
    // 但缓存要清：行数组下标变了，缓存里的控件是按行对象记的。
    final previousMessages = _previousMessages;
    _previousMessages = state.messages;
    final prepended = didPrependHistory(previousMessages, state.messages);
    if (prepended) {
      _built.clear();
    } else {
      // 行序列变了：只清掉已经不存在的行。
      _built.removeWhere((key, _) => !_index.containsKey(key));
    }
    // 新行集合：用来播入场动画。
    _freshKeys = {
      for (final row in rows)
        if (!previousKeys.contains(row.key)) row.key,
    };

    // 提问行清单（钉住卡用）：按行序先旧后新，位置在帧末再量。
    // 卡片钉哪一条不是「最后一条提问」，而是「已经翻到视口上方的那一条」——
    // 用户往上翻历史时，顶部该跟着换成那一轮的提问（2026-12-03 追加口径）。
    _questionRows = [
      for (final row in rows)
        if (row is UserRow)
          (
            key: row.key,
            text: row.message.text,
            images: row.message.images.length,
          ),
    ];
    final questionKeys = {for (final q in _questionRows) q.key};
    _questionSpan.removeWhere((key, _) => !questionKeys.contains(key));
  }

  /// 本批新出现的主键（新行播入场动画）。
  Set<String> _freshKeys = const {};

  // ---- 钉住的本轮提问（2026-12-03）----
  //
  // 用户要求：提问滑出视口后，正文最上方留一张小字卡片显示它，点一下看全文。
  // 卡片只是浮在列表上面，不进 sliver 布局——多一行会改动滚动几何和目录估值，
  // 而卡片出现本身不该让正文跳位。

  /// 提问行清单（按行序先旧后新），卡片要从里面挑「已经翻到视口上方」的那条。
  List<({String key, String text, int images})> _questionRows = const [];

  /// 量过的提问行位置（内容坐标）。行被回收后靠它继续判断，别让卡片忽然消失。
  final Map<String, ({double top, double bottom})> _questionSpan = {};

  /// 当前钉住的提问行主键（null = 不钉，卡片收起）。
  String? _questionKey;

  /// 提问原文与附图张数（卡片直接显示，不必回头读行模型）。
  String _questionText = '';
  int _questionImages = 0;

  /// 提问行已经整块滑出视口 → 卡片挂在正文顶部。
  bool _questionStuck = false;

  /// 卡片展开态（用户点开看全文）。
  bool _questionExpanded = false;

  /// 量提问行位置用的参照坐标系（滚动视图自己的 RenderBox）。
  final _scrollViewKey = GlobalKey();

  /// 本帧是否已经排过一次帧末测量。
  bool _questionSyncScheduled = false;

  /// 取一行的控件。
  ///
  /// 缓存整行（含行框与间距），见 [_buildRow]：行内容来自行自身的
  /// 才进缓存（ChatRow.cacheable），流式正文每次重建。
  Widget _rowWidget(ChatRow row, ChatState state) {
    return chatRowView(
      row,
      state: state,
      colors: widget.colors,
      onToggleTurn: (turn) => widget.onToggleTurn?.call(turn),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final colors = widget.colors;
    _deriveRows(state);
    // 目录快照每帧推给面板（帧后生效，面板订阅它做就地刷新）。
    _publishDirectory(_directoryEntries());

    final showFab = shouldShowFab(atBottom: _atBottom, scrolling: _scrolling);

    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.maxHeight;
        // 正文列宽按这一块**实际拿到的宽度**算（§4.16）：抽屉打开时页面被
        // 缩窄，列宽跟着收；用 MediaQuery 的整窗宽会算出比页面还宽的列。
        final columnMax = readableColumnWidth(constraints.maxWidth);
        // 零滚动线落在视口底部往上「输入条占高」的位置。
        // anchor = (视口高 - 底部留白) / 视口高；底部留白 = 渐隐带 + 输入条。
        final bottomPad = DsSpacing.chatListOverlap + DsSpacing.chatVeilFeather;
        final anchor = _viewport <= 0
            ? 1.0
            : ((_viewport - bottomPad) / _viewport).clamp(0.0, 1.0);
        // 目录条目：至少两轮才有「跳」的意义，一条都列不满就别开边条。
        final entries = _directoryEntries();
        _publishDirectory(entries);

        // 钉住卡：每帧布局完量一次（行可能刚被构建/回收，位置只有这时才准）。
        _scheduleQuestionPinSync();

        // 顶部已经有粘性收起条时让位给它：两块都钉在顶栏下沿会叠在一起
        // （2026-12-03 让位改造时顺手排掉）。
        final stickyShown = state.stickyVisible && state.trackedEntry != null;
        final pinVisible = _questionStuck && !stickyShown;

        return Builder(
          builder: (stackContext) {
            // 记下容器的 context（下帧及帧回调里量粘性条用），零 GlobalKey。
            _stackContext = stackContext;
            return Stack(
              children: [
              // 视口被挤矮（排队条/思考中条冒出来、键盘弹起）时重新贴底：
              // 那时 ScrollPosition.pixels 没变，原本贴底的最后一行就被推到
              // 新冒出来的条下面（2026-12-05 真机「排队任务把自定义输入框
              // 遮住了」）。只在原本贴着底时补，用户正往上翻就什么都不做。
              NotificationListener<ScrollMetricsNotification>(
                onNotification: _onScrollMetrics,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScrollNotification,
                // 钉住卡不吃正文的点击（2026-12-03 真机反馈）：卡片出现时正文视口
                // 整体让出一条 lane，内容从卡片下方开始，行本身不被盖住。
                child: AnimatedPadding(
                  duration: DsMotion.fabFade,
                  curve: DsMotion.composerExpandCurve,
                  padding: EdgeInsets.only(
                    top: pinVisible ? DsSpacing.questionPinLaneHeight : 0,
                  ),
                  // SelectionArea（第二轮反馈 E）：长按可选字复制，assistant 的
                  // gpt_markdown 内部 SelectableAdapter 注册到最近的 SelectionContainer。
                  // 2026-12-01：菜单里补「引用」，选中片段挂到输入条上方追问。
                  child: SelectionArea(
                    contextMenuBuilder: _buildSelectionMenu,
                    // 选区一变就把文字存下来：菜单回调触发时选区往往已经收起。
                    // 只记非空值——点菜单按钮可能先清空选区、再执行 onPressed，
                    // 若把空串也记进去，「引用」就拿到空文本了。
                    onSelectionChanged: (content) {
                      final text = content?.plainText ?? '';
                      final wasHeld = _selectionHeld;
                      _selectionHeld = text.isNotEmpty;
                      if (text.isNotEmpty) _selectedText = text;
                      // 选区收起（点了别处、或者菜单项已经执行完）后把攒下的
                      // 跟随补上：长按期间正文一直在长，不补就停在半路了。
                      if (wasHeld && !_selectionHeld) _followBottom();
                    },
                    child: CustomScrollView(
                      key: _scrollViewKey,
                      controller: _scroll,
                      center: _centerKey,
                      anchor: anchor,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.manual,
                      slivers: [
                        // 顶部呼吸空间：正文与顶栏下沿留一点空
                        // （dsh-go 的 topInset + AppSpace.sm；这里顶栏已吃安全区，
                        // 只留间距本身）。
                        const SliverToBoxAdapter(
                          child: SizedBox(height: DsSpacing.chatListTopGap),
                        ),
                        // before 段：反向生长。delegate 下标 i → rows[split-1-i]。
                        // 不挂任何 key：这段会在会话切换/prepend 时整段插入删除，
                        // 挂 GlobalKey 就是「跨 sliver retake」那条红线的入口。
                        SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, i) =>
                                _buildRow(_split - 1 - i, state, columnMax),
                            findChildIndexCallback: _beforeIndexOfKey,
                            childCount: _split,
                          ),
                        ),
                        // center 段：正向生长，从零滚动线往下长。
                        SliverList(
                          key: _centerKey,
                          delegate: SliverChildBuilderDelegate(
                            (context, i) =>
                                _buildRow(_split + i, state, columnMax),
                            findChildIndexCallback: _centerIndexOfKey,
                            childCount: _rows.length - _split,
                          ),
                        ),
                        // 尾部留白：滚到底时最后一条消息停在渐隐带之上，不贴着
                        // 输入条上沿被吃掉一截（dsh-go 的
                        // `SliverToBoxAdapter(SizedBox(height: bottomPad))`；
                        // 与 anchor 用同一个数，两处几何就自洽）。
                        // 正文流末尾的附加内容（HITL 提问/审批卡）：跟消息一起滚，
                        // 不钉在列表上方占屏（2026-11-28）。
                        //
                        // 外面套一层 SelectionContainer.disabled：卡里有 TextField，
                        // 留在页面级 SelectionArea 里会跟选区抢手势/焦点——输入自定义
                        // 回答时键盘反复弹起落下（2026-12-01 反馈）。输入框本身有自己
                        // 的选区菜单，不需要页面级选区再管它。
                        //
                        // 再外面套 ListRevealSink：输入框要「把光标滚进视口」时，
                        // 框架的 getOffsetToReveal 在两段滚动上会算错方向（把正文
                        // 往下推、输入框塞进输入条底下，2026-12-08 真机反馈），
                        // 截下来换成「贴底」，见 chat_list_reveal.dart。
                        if (widget.trailing != null)
                          SliverToBoxAdapter(
                            child: ListRevealSink(
                              onReveal: _revealInnerEditable,
                              child: SelectionContainer.disabled(
                                child: widget.trailing!,
                              ),
                            ),
                          ),
                        SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
              // 右侧把手：点一下弹「正文目录」（按轮次列出、点一条跳过去）。
              // 2026-12-02 用户反馈「右侧完全没有提示」——原来只有一条透明的
              // 命中区，等于没有入口；现在挂一颗看得见的小胶囊，命中区覆盖
              // 整条右缘（translucent 让拖动照旧落到下层滚动视图）。
              if (_rows.length > 1)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: DsSpacing.chatDirectoryStripWidth,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _openDirectory,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: ChatDirectoryHandle(colors: colors),
                    ),
                  ),
                ),
              // 顶部粘性收起条：被跟踪块的标题行滑出视口顶后接管「收起」。
              ListenableBuilder(
                listenable: state,
                builder: (context, _) {
                  final entry = state.trackedEntry;
                  if (!state.stickyVisible || entry == null) {
                    return const SizedBox.shrink();
                  }
                  return Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: StickyCollapseBar(
                      colors: colors,
                      title: entry.title,
                      onCollapse: _collapseSticky,
                      onTapTitle: _jumpToSticky,
                    ),
                  );
                },
              ),
              // 跳转最新 FAB：!atBottom && !scrolling 时渐显，点击只滚到底。
              Positioned(
                right: DsSpacing.fabMargin,
                bottom: DsSpacing.fabMargin,
                child: IgnorePointer(
                  ignoring: !showFab,
                  child: AnimatedOpacity(
                    opacity: showFab ? DsMotion.fabOpacity : 0.0,
                    duration: DsMotion.fabFade,
                    child: _JumpToLatestFab(
                      colors: colors,
                      onTap: () => _scrollToBottom(animated: true),
                    ),
                  ),
                ),
              ),
              // 钉住的本轮提问（2026-12-03）：提问行整块滑出视口后，正文最上方
              // 浮一张小字卡片。它不进 sliver 布局，正文不会因为卡片出现而跳位。
              if (_questionKey != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: DsSpacing.questionPinTopGap,
                  child: IgnorePointer(
                    ignoring: !pinVisible,
                    child: AnimatedOpacity(
                      opacity: pinVisible ? 1.0 : 0.0,
                      duration: DsMotion.fabFade,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: columnMax),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: DsSpacing.screenPad,
                            ),
                            child: PinnedQuestionCard(
                              text: _questionText,
                              images: _questionImages,
                              colors: colors,
                              expanded: _questionExpanded,
                              maxExpandedHeight: _viewport > 0
                                  ? _viewport * DsSpacing.questionPinMaxFraction
                                  : 0,
                              onToggle: () => setState(() {
                                _questionExpanded = !_questionExpanded;
                              }),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              // 跳转进度浮标（2026-12-11）：目录/引用点中还没进正文的那一轮时，
              // 要一页页往前翻才能把它带进来；翻页期间界面一动不动，用户以为
              // 点空了。浮标挂在最上层，让位给粘性条与钉住的提问卡。
              if (_jumping)
                Positioned(
                  left: 0,
                  right: 0,
                  top: (stickyShown ? DsSpacing.stickyBarHeight : 0.0) +
                      (pinVisible
                          ? DsSpacing.questionPinLaneHeight
                          : DsSpacing.jumpHintTopGap),
                  child: IgnorePointer(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: DsSpacing.screenPad,
                        ),
                        child: JumpProgressHint(
                          colors: colors,
                          pages: _jumpPages,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// before 段与 center 段的分界（行数组下标）。
  ///
  /// 分界选「最后一条稳定行」：用户消息、助手正文、轮尾行——
  /// 这些行以后不会被合并或替换，可以放心当锚点。
  /// 找不到就分界 0（全部在 center 段）。
  int get _split {
    for (var i = _rows.length - 1; i >= 0; i--) {
      if (_rows[i].stable) return i + 1;
    }
    return 0;
  }

  /// 子项移位时按值 key 找回它在 before 段的新 delegate 下标。
  ///
  /// 不挂这个回调时框架按 index 配对子项：`_split` 每加一条稳定消息（新
  /// assistant 消息落库）就把 before 段所有旧行的下标整体推后 1，元素对不上
  /// 旧 key 就全段销毁重建——正文图片重新走占位/解码、高度塌一下再弹回，
  /// 展开状态也一起丢。见 test/chat_list_row_reuse_test.dart。
  int? _beforeIndexOfKey(Key key) {
    if (key is! ValueKey<String>) return null;
    final index = _index[key.value];
    final split = _split;
    if (index == null || index >= split) return null;
    return split - 1 - index;
  }

  /// 子项移位时按值 key 找回它在 center 段的新 delegate 下标。
  ///
  /// 流式思考行/工具过程行出现或消失会把后面的流式正文行在 center 段里
  /// 挪下标；没有这个回调，正文行（含其中图片）被整行重建。
  int? _centerIndexOfKey(Key key) {
    if (key is! ValueKey<String>) return null;
    final index = _index[key.value];
    final split = _split;
    if (index == null || index < split) return null;
    return index - split;
  }

  // ---- 正文目录（按轮次列出、点一条跳过去）----

  Widget _buildRow(int index, ChatState state, double columnMax) {
    if (index < 0 || index >= _rows.length) return const SizedBox.shrink();
    final row = _rows[index];
    final previous = index > 0 ? _rows[index - 1] : null;
    final gap = chatRowGapBefore(row, previous);
    final fresh = _freshKeys.contains(row.key);
    if (fresh) _freshKeys = {..._freshKeys}..remove(row.key);
    // 高亮中的行别走缓存：缓存里那份是不带底色的旧 widget。
    final flashing = _flashKey == row.key;

    // 行内容来自行自身的才进缓存；间距变了也要重建（间距在行框上）。
    if (row.cacheable) {
      final cached = _built[row.key];
      if (cached != null &&
          identical(cached.row, row) &&
          cached.gap == gap &&
          cached.columnMax == columnMax &&
          !fresh &&
          !flashing) {
        return cached.widget;
      }
    }

    final body = _rowWidget(row, state);
    // 正文可读列（§4.16）：≤720 用满，更宽按 0.9 缩放；居中对齐。
    // 行框挂 ValueKey（零 GlobalKey）：目录跳转按元素树遍历找行，见 `_mountedRows`。
    final keyed = KeyedSubtree(
      key: ValueKey<String>(row.key),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: columnMax),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              DsSpacing.screenPad,
              gap,
              DsSpacing.screenPad,
              0,
            ),
            child: _flashBand(
              flashing,
              fresh ? RowFadeIn(child: body) : body,
            ),
          ),
        ),
      ),
    );
    if (row.cacheable && !fresh && !flashing) {
      _built[row.key] = (
        row: row,
        gap: gap,
        columnMax: columnMax,
        widget: keyed,
      );
    }
    return keyed;
  }
}

/// 跳转最新 FAB（对照 companion ChatDetail.kt:691-717）。
class _JumpToLatestFab extends StatelessWidget {
  const _JumpToLatestFab({required this.colors, required this.onTap});

  final DsColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '跳转到最新',
      child: InkResponse(
        onTap: onTap,
        radius: DsSpacing.fabSize / 2,
        child: Container(
          width: DsSpacing.fabSize,
          height: DsSpacing.fabSize,
          decoration: BoxDecoration(
            color: colors.bgLayer2,
            borderRadius: BorderRadius.circular(DsSpacing.fabSize / 2),
            border: Border.all(color: colors.borderL2),
          ),
          child: Icon(
            Icons.keyboard_arrow_down,
            size: DsSpacing.fabIconSize,
            color: colors.brand,
          ),
        ),
      ),
    );
  }
}
