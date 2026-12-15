/// 文件日志：vivo logcat 会滤掉 flutter/debugPrint，关键链路事件写进
/// app 私有文件（debug 包可用 `adb shell run-as com.dsh.dshchat cat` 读取）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class DshLog {
  DshLog._();

  static File? _file;

  /// 设置页「诊断日志」开关：关闭后只跳过写入，保留文件已有内容。
  /// 默认 true（保持加开关之前的行为，与 companion AppPreferences 默认一致）。
  static bool enabled = true;

  /// 日志文件名（三端一致）。
  static const String fileName = 'dsh.log';

  /// 日志所在目录：Android 走 app 私有 files 目录（debug 包 `run-as` 可读）；
  /// 其它平台（iOS / 鸿蒙）拿不到沙盒绝对路径，退回进程当前工作目录
  /// ——鸿蒙侧 DshLog.init 失败也只静默置 null（宪法：日志绝不影响业务）。
  ///
  /// 2026-11-25：原先这里硬编码 `/data/data/com.dsh.dshchat/files/dsh.log`，
  /// 鸿蒙端没有这个路径 → 文件日志在鸿蒙上一直是空的。
  ///
  /// 鸿蒙端由原生插件回传 `filesDir`（DshDevice.filesDir）→ 日志落在
  /// 沙盒私有目录；拿不到时退回相对路径。
  static String resolvePath({String? filesDir}) {
    if (filesDir != null && filesDir.isNotEmpty) {
      return '$filesDir/$fileName';
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return '/data/data/com.dsh.dshchat/files/$fileName';
    }
    return fileName;
  }

  /// main() 里初始化；失败静默（日志绝不能影响业务）。
  static void init(String path) {
    try {
      _file = File(path);
      _file?.parent.createSync(recursive: true);
      _file?.writeAsStringSync(
        '---- session ${DateTime.now().toIso8601String()} ----\n',
        mode: FileMode.append,
      );
    } catch (_) {
      _file = null;
    }
  }

  /// 单文件上限 2 MiB：超了只保留尾部 —— 诊断关心「刚发生了什么」，
  /// 不是几小时前的全量（真机 debug 包 `run-as cat` 读整份会卡）。
  static const int maxBytes = 2 * 1024 * 1024;

  /// 裁剪不是「一超就剪」：剪完仍可能刚好越线，那样每写一行就要整份读 + 整份写
  /// （2 MiB × 每行 → UI 线程直接卡死，真机表现为 ANR）。留 25% 余量，摊到
  /// 每 ~512 KiB 才重写一次。
  static const int trimAtBytes = maxBytes + maxBytes ~/ 4;

  /// 同一句在这个窗口内重复只计数、不落盘：日志打点在每帧路径上，
  /// 不断重复的帧会把文件刷满并且把真正的现场挤出视野。
  static const Duration dedupeWindow = Duration(seconds: 2);

  static String? _lastMsg;
  static DateTime? _lastAt;
  static int _suppressed = 0;

  /// 纯判据（单测直接喂时间，不碰文件系统）：同一条消息在窗口内重复就抑制。
  static bool shouldSuppress(String msg, String? last, DateTime? lastAt, DateTime now) =>
      last == msg && lastAt != null && now.difference(lastAt) < dedupeWindow;

  /// 纯函数：内容超过 [limit] 时返回「该保留的起点偏移」（对齐到下一行首），否则 0。
  ///
  /// 2026-12-04：按**字节**算，不按字符。原先拿 `content.length`（UTF-16 码元）
  /// 跟 2 MiB 比，中文日志 3 字节/字，文件涨到 2.5 MiB 时才 ~85 万字，
  /// 永远够不到「2 MiB 字」的门槛 → 既不裁剪，还每写一行就把整份读出来重写。
  static int trimByteOffset(List<int> bytes, int limit) {
    if (limit <= 0 || bytes.length <= limit) return 0;
    final cut = bytes.length - limit;
    for (var i = cut; i < bytes.length; i++) {
      if (bytes[i] == 0x0A) return i + 1;
    }
    return bytes.length;
  }

  /// 整份日志的字节数（设置页显示占了多少、以及「复制不全」时用户能自己看）。
  static int byteCount() {
    try {
      final file = _file;
      if (file == null || !file.existsSync()) return 0;
      return file.lengthSync();
    } catch (_) {
      return 0;
    }
  }

  /// `1.2 MB` 这种短标签，给设置页提示用。
  static String sizeLabel() {
    final bytes = byteCount();
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  /// 整份日志的字节（分享文件用；失败返回空）。
  static List<int> bytes() {
    try {
      final file = _file;
      if (file == null || !file.existsSync()) return const [];
      return file.readAsBytesSync();
    } catch (_) {
      return const [];
    }
  }

  /// 清空日志（设置页「清理诊断日志」，2026-12-07 用户要求）。
  ///
  /// 与 [init] 一样只写一行会话分隔：清完 `byteCount()` 是三五十字节而不是 0，
  /// 用户从「已清空」看得出分界，`run-as cat` 也不会读到一个空文件而以为写坏了。
  /// **同时重置去重状态**：否则清空前那条刚被抑制的消息，清空后还会接着被吞。
  /// 失败静默返回 false（宪法：日志绝不影响业务）。
  static bool clear() {
    _lastMsg = null;
    _lastAt = null;
    _suppressed = 0;
    try {
      final file = _file;
      if (file == null) return false;
      file.writeAsStringSync(
        '---- session ${DateTime.now().toIso8601String()} ----\n',
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 剪贴板能装下的量：Android 的 `ClipData` 走 binder，整段文本超过 ~1 MB
  /// 会被系统截断或直接失败（真机 2026-12-04 反馈「读取诊断日志不全」就是这个）。
  /// 留 200 KB 给「够看的最近一段」，全文改走系统分享（[DshPlatform.shareFile]）。
  static const int copyMaxBytes = 200 * 1024;

  /// 日志尾部 [maxBytes] 字节（对齐到行首），给剪贴板复制用；无文件返回空串。
  static String tailText({int maxBytes = copyMaxBytes}) {
    try {
      final file = _file;
      if (file == null || !file.existsSync()) return '';
      final all = file.readAsBytesSync();
      final start = trimByteOffset(all, maxBytes);
      return utf8.decode(all.sublist(start), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  static String _stamp(DateTime now) =>
      now.toIso8601String().substring(11, 23);

  static void w(String msg) {
    if (!enabled) return;
    _write(msg);
  }

  /// 致命异常专用：**无视「诊断日志」开关**照写。
  ///
  /// 理由：开关是给每帧打点降噪/降耗用的（用户会关掉），但「渲染出错只能看到一块灰」
  /// 这种一次性现场不写就等于没有证据（2026-12-12 真机 `diagLog=false`，日志文件里
  /// 只剩会话头）。这条只在未捕获异常时触发，不在任何帧路径上，不参与去重。
  static void fatal(String msg) => _write(msg);

  static void _write(String msg) {
    final now = DateTime.now();
    if (shouldSuppress(msg, _lastMsg, _lastAt, now)) {
      _suppressed++;
      _lastAt = now;
      return;
    }
    _lastMsg = msg;
    _lastAt = now;
    try {
      final file = _file;
      if (file == null) return;
      final buffer = StringBuffer();
      if (_suppressed > 0) {
        buffer.write('${_stamp(now)} （上一条重复 $_suppressed 次）\n');
        _suppressed = 0;
      }
      buffer.write('${_stamp(now)} $msg\n');
      if (file.existsSync() && file.lengthSync() > trimAtBytes) {
        final all = file.readAsBytesSync();
        file.writeAsBytesSync(all.sublist(trimByteOffset(all, maxBytes)));
      }
      file.writeAsStringSync(buffer.toString(), mode: FileMode.append);
    } catch (_) {}
  }
}
