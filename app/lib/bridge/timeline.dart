/// Timeline（时间线）只读投影解析（纯 Dart，零 Flutter 依赖，便于单测）。
///
/// 忠实移植上游 ds-harness-remote PR #940 的
/// `packages/app-core/src/lib/harness-timeline.ts`：解析内核实验插件
/// `@deepseek-ai/dsh-timeline` 的会话投影 `values.timeline`（wire view）。
/// 数据源：桥 `timeline` 读帧 / `timeline-updated` 推送帧的 `timeline` 字段。
///
/// 设计纪律（与上游一致，fail-closed）：
/// - wire 未版本化：出现 `version` / `viewVersion` 键一律判不可用，不猜格式；
/// - 结构严格：坏图（重复 id / 环 / 缺失父 / 非法 done）、非法权重、未知状态
///   让整棵树/整份视图解析失败，绝不给「看起来合理但内容错了」的半成品；
/// - 上限保护：trees ≤100、tasks/树 ≤1000、reports ≤50400、annotations ≤512、
///   history ≤4096、单段文本 ≤600/4000；超出即视为不可用；
/// - 权重聚合：叶子按 done/steps，父按 timeShare 归一加权，缺权重即整组聚合失效；
///   done 封顶 0.9999（未完成永不显示 100%），percent 未完成时封 99.99%。
///
/// 与上游的唯一差异：TS 返回 undefined 表示「不可用」，这里返回 null。
/// 字段可变（非 final）是为了忠实照搬 TS 的自底向上聚合算法（原地改
/// depth/priority/measure/status），解析完成后 UI 只读不改。
library;

/// 进度四段度量（与内核 measureAll 同形）。
class TimelineMeasure {
  TimelineMeasure({
    required this.status,
    required this.done,
    required this.active,
    required this.blocked,
    required this.pending,
  });

  String status;
  double done;
  double active;
  double blocked;
  double pending;

  double operator [](String key) => switch (key) {
        'done' => done,
        'active' => active,
        'pending' => pending,
        'blocked' => blocked,
        _ => 0,
      };

  void operator []=(String key, double value) {
    switch (key) {
      case 'done':
        done = value;
      case 'active':
        active = value;
      case 'pending':
        pending = value;
      case 'blocked':
        blocked = value;
    }
  }

  void addWeighted(TimelineMeasure m, double weight) {
    done += m.done * weight;
    active += m.active * weight;
    pending += m.pending * weight;
    blocked += m.blocked * weight;
  }
}

/// 一棵任务树解析后的任务节点。
class TimelineTask {
  TimelineTask({
    required this.id,
    required this.parent,
    required this.title,
    required this.description,
    required this.note,
    required this.details,
    required this.priority,
    this.steps,
    this.history,
    this.weight,
    this.status,
    this.measure,
  });

  final String id;
  final String? parent;
  final String title;
  final String description;
  final String note;
  final String details;
  String priority;
  List<num>? steps;
  final List<dynamic>? history;
  final double? weight;
  String? status;
  TimelineMeasure? measure;
  final List<TimelineTask> children = [];
  int depth = 0;
}

/// 一棵树（wire 形状）。
class Tree {
  Tree({
    required this.id,
    required this.title,
    required this.description,
    this.tasks,
  });

  final String id;
  final String title;
  final String description;
  final List<dynamic>? tasks;
}

/// 整份 Timeline 只读视图。
class TimelineView {
  TimelineView({
    required this.trees,
    required this.active,
    required this.reports,
    required this.annotations,
    required this.error,
  });

  final List<Tree> trees;
  final Tree? active;
  final List<dynamic>? reports;
  final List<dynamic>? annotations;
  final bool error;
}

/// 一棵任务树解析结果（任务索引 + 根 + 聚合度量）。
class TimelineTree {
  TimelineTree({
    required this.roots,
    required this.tasks,
    required this.measure,
    required this.blocked,
  });

  final List<TimelineTask> roots;
  final Map<String, TimelineTask> tasks;
  final TimelineMeasure? measure;
  final bool blocked;
}

/// 一条报告。
class TimelineReport {
  TimelineReport({
    required this.id,
    required this.start,
    required this.end,
    required this.level,
    required this.progress,
    required this.uncertainties,
    required this.userActions,
  });

  final String id;
  final num start;
  final num end;
  final int level;
  final List<String> progress;
  final List<String>? uncertainties;
  final List<String>? userActions;
}

/// 一条变更历史。
class TimelineHistoryEntry {
  TimelineHistoryEntry({
    required this.at,
    required this.title,
    required this.note,
    required this.details,
    required this.progress,
    required this.status,
  });

  final num at;
  final String title;
  final String note;
  final String details;
  final String? progress;
  final String? status;
}

/// 一条讨论（含智能体回复）。
class TimelineDiscussion {
  TimelineDiscussion({
    required this.at,
    required this.text,
    required this.reply,
  });

  final num at;
  final String text;
  final String reply;
}

/// 讨论作用域：树 / 任务 / 报告。
sealed class TimelineTarget {
  const TimelineTarget();
}

class TargetTree extends TimelineTarget {
  const TargetTree(this.tree);
  final String tree;
}

class TargetTask extends TimelineTarget {
  const TargetTask(this.tree, this.task);
  final String tree;
  final String task;
}

class TargetReport extends TimelineTarget {
  const TargetReport(this.report);
  final String report;
}

// ── 基础判定（对应 TS 的 row/text/id/list/time/positive/statusOf） ──

bool _row(dynamic v) => v is Map && v is! List;

String _text(dynamic v, [int max = 4000]) =>
    v is String && v.length <= max ? v.trim() : '';

String _id(dynamic v) => _text(v, 80);

List<dynamic>? _list(dynamic v, int max) =>
    v is List && v.length <= max ? List<dynamic>.from(v) : null;

bool _time(dynamic v) => v is num && v >= 0 && v <= 8640000000000000;

bool _positive(dynamic n) => n is num && n.isFinite && n > 0;

const List<String> _statuses = ['done', 'active', 'blocked', 'paused', 'pending'];

String? _statusOf(dynamic v) =>
    v is String && _statuses.contains(v) ? v : null;

// ── 入口：整份视图 ──

TimelineView? readTimeline(dynamic value) {
  if (!_row(value) ||
      value.containsKey('version') ||
      value.containsKey('viewVersion')) {
    return null;
  }
  final map = value as Map;
  final reports = _list(map['reports'], 50400);
  final trees = <Tree>[];
  final ids = <String>{};
  for (final item in (_list(map['trees'], 100) ?? const [])) {
    if (!_row(item)) {
      trees.clear();
      break;
    }
    final m = item as Map;
    final itemId = _id(m['id']);
    final title = _text(m['title'], 120);
    if (itemId.isEmpty || title.isEmpty || ids.contains(itemId)) {
      trees.clear();
      break;
    }
    ids.add(itemId);
    trees.add(Tree(
      id: itemId,
      title: title,
      description: _text(m['description']),
      tasks: _list(m['tasks'], 1000),
    ));
  }
  final error = _text(map['error']).isNotEmpty;
  if (trees.isEmpty && (reports == null || reports.isEmpty) && !error) return null;
  Tree? active;
  final activeTreeId = map['activeTreeId'];
  for (final t in trees) {
    if (t.id == activeTreeId) {
      active = t;
      break;
    }
  }
  return TimelineView(
    trees: trees,
    active: active,
    reports: reports,
    annotations: _list(map['annotations'] ?? const [], 512),
    error: error,
  );
}

// ── 度量 ──

TimelineMeasure _leaf(String status, List<num> steps) {
  final done = status == 'done' ? 1.0 : steps[0] / steps[1];
  final d = done.toDouble();
  return TimelineMeasure(
    status: status,
    done: d,
    active: status == 'active' ? 1 - d : 0,
    blocked: status == 'blocked' ? 1 - d : 0,
    pending: (status == 'paused' || status == 'pending') ? 1 - d : 0,
  );
}

/// 父节点按 timeShare 归一加权聚合；任一子缺 measure/weight 则整组失效。
TimelineMeasure? _group(List<TimelineTask> children) {
  if (children.isEmpty || children.any((t) => t.measure == null || t.weight == null)) {
    return null;
  }
  final max = children.map((t) => t.weight!).reduce((a, b) => a > b ? a : b);
  final total = children.fold<double>(0, (sum, t) => sum + t.weight! / max);
  final status = _statuses.skip(1).firstWhere(
        (s) => children.any((t) => t.measure?.status == s),
        orElse: () => 'done',
      );
  final result = TimelineMeasure(
    status: status, done: 0, active: 0, pending: 0, blocked: 0,
  );
  for (final child in children) {
    final weight = child.weight! / max / total;
    result.addWeighted(child.measure!, weight);
  }
  result.done = status == 'done' ? 1.0 : (result.done > 0.9999 ? 0.9999 : result.done);
  final rest = result.active + result.pending + result.blocked;
  if (rest > 0) {
    for (final key in ['active', 'pending', 'blocked']) {
      result[key] = result[key] / rest * (1 - result.done);
    }
  } else if (status != 'done') {
    final k = status == 'paused' ? 'pending' : status;
    result[k] = 1 - result.done;
  }
  return result;
}

/// 解析一棵任务树。失败返回 null（坏图 / 环 / 非法字段）。
TimelineTree? readTree(Tree? tree) {
  final rawTasks = tree?.tasks;
  if (rawTasks == null) return null;
  final tasks = <String, TimelineTask>{};
  final ids = <String>{};
  for (final raw in rawTasks) {
    if (!_row(raw)) return null;
    final m = raw as Map;
    final rawId = _id(m['id']);
    if (rawId.isEmpty || ids.contains(rawId)) return null;
    ids.add(rawId);
    if (m['status'] == 'retired') continue;
    // TS: raw.parent === null ? null : id(raw.parent)；键缺失时 id(undefined)='' → 非法。
    final String? parent;
    if (!m.containsKey('parent')) {
      parent = '';
    } else if (m['parent'] == null) {
      parent = null;
    } else {
      parent = _id(m['parent']);
    }
    if (parent != null && parent.isEmpty) return null;
    final title = _text(m['title'], 120);
    if (title.isEmpty) return null;
    final done = _list(m['done'], 2);
    List<num>? steps;
    if (done != null &&
        done.length == 2 &&
        _positive(done[1]) &&
        done[0] is num &&
        (done[0] as num) >= 0 &&
        (done[0] as num) <= done[1]) {
      steps = [done[0] as num, done[1] as num];
    }
    final priorityText = _text(m['priority'], 2);
    tasks[rawId] = TimelineTask(
      id: rawId,
      parent: parent,
      title: title,
      description: _text(m['description']),
      note: _text(m['note']),
      details: _text(m['details']),
      priority: RegExp(r'^P[0-3]$').hasMatch(priorityText) ? priorityText : '',
      steps: steps,
      history: _list(m['history'] ?? const [], 4096),
      weight: _positive(m['timeShare']) ? (m['timeShare'] as num).toDouble() : null,
      status: _statusOf(m['status']),
    );
  }
  final roots = <TimelineTask>[];
  for (final task in tasks.values) {
    if (task.parent == null) {
      roots.add(task);
    } else {
      final parent = tasks[task.parent];
      if (parent == null) return null;
      parent.children.add(task);
    }
  }
  // 广度优先，再自底向上；不可达节点即成环。
  final order = <TimelineTask>[...roots];
  for (var i = 0; i < order.length; i++) {
    final task = order[i];
    for (final child in task.children) {
      child.depth = task.depth + 1;
      if (child.priority.isEmpty) child.priority = task.priority;
      order.add(child);
    }
  }
  if (order.length != tasks.length) return null;
  for (final task in order.reversed) {
    if (task.status == null) continue;
    if (task.children.isNotEmpty) {
      task.measure = _group(task.children);
      task.steps = null;
      task.status = task.measure?.status;
    } else if (task.steps != null) {
      task.measure = _leaf(task.status!, task.steps!);
    }
  }
  return TimelineTree(
    roots: roots,
    tasks: tasks,
    measure: _group(roots),
    blocked: order.any((t) => t.status == 'blocked'),
  );
}

/// 可见任务（折叠集内的节点不展开子节点）。
List<TimelineTask> visibleTasks(List<TimelineTask> roots, Set<String> collapsed) {
  final visible = <TimelineTask>[];
  final stack = <TimelineTask>[...roots.reversed];
  while (stack.isNotEmpty) {
    final task = stack.removeLast();
    visible.add(task);
    if (!collapsed.contains(task.id)) {
      stack.addAll(task.children.reversed);
    }
  }
  return visible;
}

/// 完成百分比文案（对齐 TS `Number(Math.min(...).toFixed(2)) + '%'`）。
/// 入参是 0..1 分数；未完成封 99.99%，完成 100%；Number() 会去掉尾部 0。
String percent(num done) {
  final capped = done < 1 ? (done * 100 > 99.99 ? 99.99 : done * 100) : 100.0;
  final fixed = capped.toStringAsFixed(2);
  final trimmed = fixed.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return '$trimmed%';
}

List<String>? _lines(dynamic value) {
  final items = _list(value, 5);
  if (items == null || items.any((item) => _text(item, 600).isEmpty)) return null;
  return items.map((item) => _text(item, 600)).toList();
}

List<TimelineReport> readReports(List<dynamic> input) {
  final ids = <String>{};
  final result = <TimelineReport>[];
  for (final raw in input) {
    if (!_row(raw)) continue;
    final m = raw as Map;
    final reportId = _id(m['id']);
    final start = m['start'];
    final end = m['end'];
    final level = m['level'];
    final summary = m['summary'];
    if (reportId.isEmpty ||
        ids.contains(reportId) ||
        !_time(start) ||
        !_time(end) ||
        (end as num) < (start as num) ||
        level is! int ||
        level < 0 ||
        level > 4 ||
        !_row(summary)) {
      continue;
    }
    final progress = _lines((summary as Map)['progress']);
    if (progress == null || progress.isEmpty) continue;
    ids.add(reportId);
    result.add(TimelineReport(
      id: reportId,
      start: start,
      end: end,
      level: level,
      progress: progress,
      uncertainties: _lines(summary['uncertainties']),
      userActions: _lines(summary['userActions']),
    ));
  }
  result.sort((a, b) {
    final byEnd = b.end.compareTo(a.end);
    return byEnd != 0 ? byEnd : b.level.compareTo(a.level);
  });
  return result;
}

List<TimelineHistoryEntry> readHistory(List<dynamic> history) {
  final result = <TimelineHistoryEntry>[];
  for (final item in history) {
    if (!_row(item)) continue;
    final m = item as Map;
    if (!_time(m['at']) || _text(m['title'], 120).isEmpty) continue;
    final p = m['progress'];
    final progress = (p is num && p >= 0 && p <= 1) ? percent(p) : null;
    result.add(TimelineHistoryEntry(
      at: m['at'] as num,
      title: _text(m['title']),
      note: _text(m['note']),
      details: _text(m['details']),
      progress: progress,
      status: _statusOf(m['status']),
    ));
  }
  return result.reversed.toList();
}

List<TimelineDiscussion> readDiscussion(List<dynamic> items, TimelineTarget target) {
  final result = <TimelineDiscussion>[];
  for (final item in items) {
    if (!_row(item)) continue;
    final m = item as Map;
    final ref = m['target'];
    if (!_row(ref) || !_time(m['createdAt']) || _text(m['text']).isEmpty) continue;
    final r = ref as Map;
    bool matches;
    if (target is TargetReport) {
      matches = r['kind'] == 'report' && r['report'] == target.report;
    } else if (target is TargetTree) {
      matches = r['kind'] == 'tree' && r['tree'] == target.tree;
    } else if (target is TargetTask) {
      matches = r['kind'] == 'task' &&
          r['tree'] == target.tree &&
          r['task'] == target.task;
    } else {
      matches = false;
    }
    if (!matches) continue;
    final reply = _row(m['reply']) ? _text((m['reply'] as Map)['text']) : '';
    result.add(TimelineDiscussion(
      at: m['createdAt'] as num,
      text: _text(m['text']),
      reply: reply,
    ));
  }
  result.sort((a, b) => b.at.compareTo(a.at));
  return result;
}
