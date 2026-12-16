/// DS Bot 工作 / 目标 / 待办的纯解析模型（A9/A10）。
///
/// 事实来源：bridge `ds-bot-filter.ts` 的 `filterWork` / `filterPausedWorks`
/// 与 rooms 的 `goal` / `todos` 字段（cleanValue 递归保留）。shape 未冻结，
/// 这里全部宽容解析，字段缺失回空，绝不抛。
library;

String _str(Object? value) => value is String ? value : '';

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

List<Map<String, dynamic>> _maps(Object? value) => value is List
    ? <Map<String, dynamic>>[
        for (final item in value)
          if (item is Map) Map<String, dynamic>.from(item),
      ]
    : const <Map<String, dynamic>>[];

/// 一条暂停工作（`state.work.paused[]`）。id 即 resume-work/cancel-work 的入参。
class DsBotWork {
  const DsBotWork({
    required this.id,
    required this.summary,
    required this.to,
    required this.roomId,
  });

  final String id;
  final String summary;
  final String to;
  final String roomId;

  factory DsBotWork.fromJson(Map<String, dynamic> json) => DsBotWork(
        id: _str(json['id']),
        summary: <String>[
          for (final key in <String>['question', 'goal', 'reason', 'text'])
            if (_str(json[key]).isNotEmpty) _str(json[key]),
        ].join(' · '),
        to: _str(json['to']),
        roomId: _str(json['roomId']).isEmpty ? _str(json['room']) : _str(json['roomId']),
      );
}

/// 一个群聊目标（`room.goal`）。status active/running 视为进行中。
class DsBotGoal {
  const DsBotGoal({
    required this.id,
    required this.title,
    required this.status,
    required this.roomId,
  });

  final String id;
  final String title;
  final String status;
  final String roomId;

  bool get isActive => status == 'active' || status == 'running';

  factory DsBotGoal.fromJson(Map<String, dynamic> json, String roomId) =>
      DsBotGoal(
        id: _str(json['id']),
        title: _str(json['title']),
        status: _str(json['status']),
        roomId: roomId,
      );
}

/// 一条群聊待办（`room.todos[]`）。
class DsBotTodo {
  const DsBotTodo({
    required this.id,
    required this.text,
    required this.done,
    required this.roomId,
  });

  final String id;
  final String text;
  final bool done;
  final String roomId;

  factory DsBotTodo.fromJson(Map<String, dynamic> json, String roomId) =>
      DsBotTodo(
        id: _str(json['id']),
        text: _str(json['text']).isEmpty ? _str(json['title']) : _str(json['text']),
        done: json['done'] == true,
        roomId: roomId,
      );
}

/// 一个 state 快照里的工作面投影。
class DsBotWorkSnapshot {
  const DsBotWorkSnapshot({
    required this.paused,
    required this.goals,
    required this.todos,
  });

  final List<DsBotWork> paused;
  final List<DsBotGoal> goals;
  final List<DsBotTodo> todos;

  bool get isEmpty => paused.isEmpty && goals.isEmpty && todos.isEmpty;

  static DsBotWorkSnapshot fromState(Map<String, dynamic> state) {
    final work = _map(state['work']);
    // paused 可能是数组（v0.4）或按 id 的 map（legacy）。
    final rawPaused = work['paused'];
    final paused = <DsBotWork>[];
    if (rawPaused is List) {
      for (final item in _maps(rawPaused)) {
        final workItem = DsBotWork.fromJson(item);
        if (workItem.id.isNotEmpty) paused.add(workItem);
      }
    } else if (rawPaused is Map) {
      for (final entry in rawPaused.entries) {
        final item = entry.value is Map
            ? Map<String, dynamic>.from(entry.value as Map)
            : <String, dynamic>{};
        final id = _str(item['id']).isEmpty ? _str(entry.key) : _str(item['id']);
        paused.add(DsBotWork(
          id: id,
          summary: _str(item['question']).isEmpty
              ? _str(item['goal'])
              : _str(item['question']),
          to: _str(item['to']).isEmpty ? _str(entry.key) : _str(item['to']),
          roomId: _str(item['roomId']),
        ));
      }
    }

    final goals = <DsBotGoal>[];
    final todos = <DsBotTodo>[];
    for (final room in _maps(state['rooms'])) {
      final roomId = _str(room['id']);
      final goal = room['goal'];
      if (goal is Map && goal.isNotEmpty) {
        final parsed = DsBotGoal.fromJson(Map<String, dynamic>.from(goal), roomId);
        if (parsed.title.isNotEmpty || parsed.status.isNotEmpty) goals.add(parsed);
      }
      for (final todo in _maps(room['todos'])) {
        final parsed = DsBotTodo.fromJson(todo, roomId);
        if (parsed.id.isNotEmpty || parsed.text.isNotEmpty) todos.add(parsed);
      }
    }
    return DsBotWorkSnapshot(
      paused: paused,
      goals: goals,
      todos: todos,
    );
  }
}
