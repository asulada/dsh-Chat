/// 大文件下载管理（2026-12-31）：把每条大文件下载登记成任务，供「下载管理」页
/// 查看进度、暂停、继续、删除或打开/分享。
///
/// - 任务编号 = `downloads/` 下的目标文件名（`largeFileTargetName`），与
///   `bridge/large_file_download.dart` 的落盘命名同源，不另造 id。
/// - 元数据落成 `<目标文件>.meta.json`（同目录），进程被杀/重启后
///   `ensureLoaded()` 扫盘恢复：整包在 → 已完成，`.part` 在 → 已暂停，
///   两者都不在且不是失败记录 → 清掉这条。
/// - 真正搬字节的还是 `LargeFileDownload`；本类只管状态、持久化与交付路径。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'gateway.dart';
import 'large_file_download.dart';
import 'platform.dart';

/// 任务状态：运行中 / 用户暂停 / 网络中断（均可续传）/ 已完成 / 失败（如 404、403）。
enum DownloadStatus { running, paused, interrupted, done, failed }

/// 一条大文件下载任务。
class DownloadJob {
  DownloadJob({
    required this.id,
    required this.rootId,
    required this.wirePath,
    required this.name,
    required this.mime,
    required this.expectedBytes,
    required this.createdAt,
    required this.updatedAt,
    this.receivedBytes = 0,
    this.totalBytes,
    this.status = DownloadStatus.running,
    this.error,
  });

  /// `<rootId sha1 前 8 位>-<安全文件名>`：也是 `downloads/` 下的文件名。
  final String id;
  final String rootId;
  final String wirePath;

  /// 安全文件名（显示名与落盘名一致）。
  final String name;
  final String mime;
  int? expectedBytes;
  final int createdAt;
  int updatedAt;
  int receivedBytes;
  int? totalBytes;
  DownloadStatus status;
  String? error;

  /// 已下载比例；总长未知时为 null。
  double? get fraction {
    final total = totalBytes ?? expectedBytes;
    if (total == null || total <= 0) return null;
    return (receivedBytes / total).clamp(0.0, 1.0);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'rootId': rootId,
    'wirePath': wirePath,
    'name': name,
    'mime': mime,
    'expectedBytes': expectedBytes,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'receivedBytes': receivedBytes,
    'totalBytes': totalBytes,
    'status': status.name,
    'error': error,
  };

  static DownloadJob? fromJson(String id, Map<String, Object?> j) {
    final rootId = j['rootId'];
    final wirePath = j['wirePath'];
    final name = j['name'];
    if (rootId is! String || wirePath is! String || name is! String) return null;
    return DownloadJob(
      id: id,
      rootId: rootId,
      wirePath: wirePath,
      name: name,
      mime: j['mime'] is String ? j['mime'] as String : '',
      expectedBytes: _intOrNull(j['expectedBytes']),
      createdAt: _intOrNull(j['createdAt']) ?? 0,
      updatedAt: _intOrNull(j['updatedAt']) ?? 0,
      receivedBytes: _intOrNull(j['receivedBytes']) ?? 0,
      totalBytes: _intOrNull(j['totalBytes']),
      status: DownloadStatus.values.firstWhere(
        (s) => s.name == j['status'],
        orElse: () => DownloadStatus.paused,
      ),
      error: j['error'] is String ? j['error'] as String : null,
    );
  }
}

class _ActiveRun {
  _ActiveRun(this.task, this.done);

  final LargeFileDownload task;
  final Future<LargeFileDownloadResult> done;
}

/// 下载任务中心（全局单例 `DownloadCenter.instance`；测试可 new 独立实例并传 `rootDir`）。
class DownloadCenter extends ChangeNotifier {
  DownloadCenter({Directory? rootDir})
    : rootDir = rootDir ?? Directory.systemTemp;

  static final DownloadCenter instance = DownloadCenter();

  /// 落盘根目录：`<rootDir>/downloads/`。生产 = `Directory.systemTemp`
  /// （Android 上即应用 cacheDir，与原生 `openFilePath`/`shareFilePath` 校验的目录一致）。
  Directory rootDir;

  final List<DownloadJob> _jobs = <DownloadJob>[];
  final Map<String, _ActiveRun> _runs = <String, _ActiveRun>{};
  final Map<String, GatewayClient> _gateways = <String, GatewayClient>{};

  /// 当前任务，按「运行中 → 可继续 → 失败 → 已完成」分组，组内最近更新的在前。
  List<DownloadJob> get jobs {
    final list = List<DownloadJob>.of(_jobs);
    int rank(DownloadStatus s) => switch (s) {
      DownloadStatus.running => 0,
      DownloadStatus.paused || DownloadStatus.interrupted => 1,
      DownloadStatus.failed => 2,
      DownloadStatus.done => 3,
    };
    list.sort((a, b) {
      final r = rank(a.status).compareTo(rank(b.status));
      if (r != 0) return r;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  DownloadJob? byId(String id) {
    for (final job in _jobs) {
      if (job.id == id) return job;
    }
    return null;
  }

  bool isRunning(String id) => _runs.containsKey(id);

  Directory get _downloadsDir =>
      Directory('${rootDir.path}${Platform.pathSeparator}downloads');

  File _targetOf(DownloadJob job) =>
      File('${_downloadsDir.path}${Platform.pathSeparator}${job.id}');

  File _partOf(DownloadJob job) => File('${_targetOf(job).path}.part');

  File _metaOf(DownloadJob job) => File('${_targetOf(job).path}.meta.json');

  bool _loaded = false;

  /// 是否已做过一次扫盘（页面 initState 只在没加载过时触发扫描）。
  bool get loaded => _loaded;

  /// 扫 `downloads/` 下的 `.meta.json`，把盘上已有、内存里还没有的任务捡回来。
  Future<void> ensureLoaded({Directory? dir}) async {
    if (dir != null) rootDir = dir;
    final dirPath = _downloadsDir;
    if (!dirPath.existsSync()) {
      _loaded = true;
      return;
    }
    List<FileSystemEntity> entries;
    try {
      entries = dirPath.listSync();
    } on Object catch (_) {
      _loaded = true;
      return;
    }
    var changed = false;
    for (final entry in entries) {
      if (entry is! File) continue;
      final base = entry.path.replaceAll('\\', '/').split('/').last;
      if (!base.endsWith('.meta.json')) continue;
      final id = base.substring(0, base.length - '.meta.json'.length);
      if (_runs.containsKey(id) || byId(id) != null) continue;
      DownloadJob? job;
      try {
        final raw = jsonDecode(await entry.readAsString());
        if (raw is Map<String, Object?>) job = DownloadJob.fromJson(id, raw);
      } on Object catch (_) {
        job = null;
      }
      if (job == null) continue;
      final target = _targetOf(job);
      final part = _partOf(job);
      if (target.existsSync()) {
        final len = await target.length();
        final expected = job.expectedBytes;
        if (expected != null && len != expected) {
          // 整包在但长度对不上（远端换了文件）：按可续传处理，继续时从头重下。
          job.status = DownloadStatus.interrupted;
          job.receivedBytes = 0;
        } else {
          job.status = DownloadStatus.done;
          job.receivedBytes = len;
          job.totalBytes = len;
          job.error = null;
        }
      } else if (part.existsSync()) {
        job.receivedBytes = await part.length();
        if (job.status == DownloadStatus.running) {
          job.status = DownloadStatus.paused; // 上次进程被杀，断点还在
        }
      } else if (job.status != DownloadStatus.failed) {
        // 盘上既没整包也没 .part：记录已失效，清掉。
        try {
          await entry.delete();
        } on Object catch (_) {}
        continue;
      }
      _jobs.add(job);
      changed = true;
    }
    _loaded = true;
    if (changed) notifyListeners();
  }

  /// 开始（或接着）下载一条大文件；同一文件已在跑时直接等那一次的结果。
  ///
  /// 失败语义与原 `LargeFileDownload.run()` 相同：抛 [LargeFileDownloadCancelled]
  /// （状态→已暂停）、[LargeFileDownloadInterrupted]（→已中断，.part 保留）或
  /// 其它异常（→失败，`job.error` 记中文原因）。
  Future<LargeFileDownloadResult> start({
    required GatewayClient gateway,
    required String rootId,
    required String wirePath,
    required String name,
    String? mime,
    int? expectedBytes,
    LargeFileProgress? onProgress,
  }) async {
    await ensureLoaded();
    final display = name.trim().isNotEmpty ? name : wirePath.split('/').last;
    final safe = largeFileSafeName(display);
    final id = largeFileTargetName(rootId, safe);
    final active = _runs[id];
    if (active != null) return active.done;
    var job = byId(id);
    final now = _now();
    if (job == null) {
      job = DownloadJob(
        id: id,
        rootId: rootId,
        wirePath: wirePath,
        name: safe,
        mime: mime ?? '',
        expectedBytes: expectedBytes,
        createdAt: now,
        updatedAt: now,
        totalBytes: expectedBytes,
      );
      _jobs.add(job);
    } else {
      job.status = DownloadStatus.running;
      job.error = null;
      job.updatedAt = now;
      job.expectedBytes = expectedBytes ?? job.expectedBytes;
      job.totalBytes = expectedBytes ?? job.totalBytes;
      job.receivedBytes = _lengthOf(_partOf(job));
    }
    _gateways[id] = gateway;
    _persist(job);
    notifyListeners();
    return _launch(job, gateway, onProgress);
  }

  /// 暂停（保留 `.part`，之后可 [resume]）。
  Future<void> pause(String id) async {
    final run = _runs[id];
    if (run == null) return;
    await run.task.cancel();
    try {
      await run.done;
    } on Object catch (_) {
      // 取消/中断已写进任务状态，这里只等落盘句柄关干净。
    }
  }

  /// 继续一条已暂停/已中断/失败的任务；[gateway] 不给就用上次启动它的连接。
  ///
  /// 未连接时抛 [StateError]（文案给界面直接显示）。
  Future<void> resume(String id, {GatewayClient? gateway}) async {
    await ensureLoaded();
    final job = byId(id);
    if (job == null || _runs.containsKey(id)) return;
    final gw = gateway ?? _gateways[id];
    if (gw == null) throw StateError('未连接，暂时不能继续下载');
    job.status = DownloadStatus.running;
    job.error = null;
    job.updatedAt = _now();
    _gateways[id] = gw;
    _persist(job);
    notifyListeners();
    try {
      await _launch(job, gw, null);
    } on Object catch (_) {
      // 结果已落到 job.status / job.error，界面靠监听刷新。
    }
  }

  /// 删除一条任务：运行中先暂停，再删整包、`.part` 与元数据。
  Future<void> remove(String id) async {
    await ensureLoaded();
    if (_runs.containsKey(id)) await pause(id);
    final job = byId(id);
    if (job == null) return;
    for (final f in <File>[_targetOf(job), _partOf(job), _metaOf(job)]) {
      try {
        if (f.existsSync()) await f.delete();
      } on Object catch (_) {}
    }
    _jobs.remove(job);
    _gateways.remove(id);
    notifyListeners();
  }

  /// 清掉所有已完成的任务（连同盘上的整包）。
  Future<void> clearDone() async {
    final ids = <String>[
      for (final job in _jobs)
        if (job.status == DownloadStatus.done) job.id,
    ];
    for (final id in ids) {
      await remove(id);
    }
  }

  /// 用系统「打开方式」打开已完成的任务；没下完或没有可打开的应用返回 false。
  Future<bool> open(String id) async {
    final job = byId(id);
    if (job == null || job.status != DownloadStatus.done) return false;
    final file = _targetOf(job);
    if (!file.existsSync()) return false;
    return DshPlatform.openFilePath(
      path: file.path,
      mime: job.mime.isEmpty ? null : job.mime,
    );
  }

  /// 分享已完成的任务；失败返回 false。
  Future<bool> share(String id) async {
    final job = byId(id);
    if (job == null || job.status != DownloadStatus.done) return false;
    final file = _targetOf(job);
    if (!file.existsSync()) return false;
    return DshPlatform.shareFilePath(
      path: file.path,
      mime: job.mime.isEmpty ? null : job.mime,
    );
  }

  Future<LargeFileDownloadResult> _launch(
    DownloadJob job,
    GatewayClient gateway,
    LargeFileProgress? onProgress,
  ) {
    final task = LargeFileDownload(
      gateway: gateway,
      rootId: job.rootId,
      wirePath: job.wirePath,
      dir: rootDir,
      fileName: job.name,
      expectedBytes: job.expectedBytes ?? job.totalBytes,
      onProgress: (got, total) {
        job.receivedBytes = got;
        if (total != null) job.totalBytes = total;
        notifyListeners();
        onProgress?.call(got, total);
      },
    );
    late final _ActiveRun run;
    final done =
        task
            .run()
            .then((result) {
              job.status = DownloadStatus.done;
              job.receivedBytes = result.bytes;
              job.totalBytes = result.bytes;
              job.error = null;
              job.updatedAt = _now();
              _persist(job);
              return result;
            }, onError: (Object e) {
              _onRunError(job, e);
              throw e;
            })
            .whenComplete(() {
              if (identical(_runs[job.id], run)) _runs.remove(job.id);
              notifyListeners();
            });
    run = _ActiveRun(task, done);
    _runs[job.id] = run;
    return done;
  }

  void _onRunError(DownloadJob job, Object e) {
    if (e is LargeFileDownloadCancelled) {
      job.status = DownloadStatus.paused;
    } else if (e is LargeFileDownloadInterrupted) {
      job.status = DownloadStatus.interrupted;
      job.receivedBytes = e.received;
      job.totalBytes = e.total ?? job.totalBytes;
      job.error = null;
    } else {
      job.status = DownloadStatus.failed;
      job.error = e is RequestException ? e.message : e.toString();
    }
    job.updatedAt = _now();
    _persist(job);
    notifyListeners();
  }

  void _persist(DownloadJob job) {
    final file = _metaOf(job);
    try {
      if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(job.toJson()), flush: true);
    } on Object catch (_) {
      // 元数据写不进去不影响这次下载本身，只是重启后恢复不了这条记录。
    }
  }
}

int _now() => DateTime.now().millisecondsSinceEpoch;

int _lengthOf(File f) => f.existsSync() ? f.lengthSync() : 0;

int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
