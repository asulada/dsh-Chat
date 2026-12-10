import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// 原生平台能力通道：系统 TTS 朗读与系统分享（真机反馈 2026-11-04）。
///
/// 调用系统资源、零第三方依赖：Android 走 TextToSpeech +
/// Intent.ACTION_SEND createChooser（MainActivity.kt 的 dsh/platform）；
/// iOS 走 AVSpeechSynthesizer + UIActivityViewController + PHPickerViewController
/// （AppDelegate 注册的 DshPlatformChannels.swift）。通道不可用时调用方
/// catch 后走「暂不支持」提示（与宪法 §9 未验证不写已完成一致）。
class DshPlatform {
  DshPlatform._();

  static const MethodChannel _channel = MethodChannel('dsh/platform');

  /// 能否在 App 内完成「下载新版 + 拉起安装」全流程。
  ///
  /// 只有 Android 走系统 DownloadManager 能做到。鸿蒙是应用市场审核制
  /// （装 HAP / 升级都要走市场），iOS 是 App Store 分发 —— 两端都只能
  /// 提示用户去对应商店升级（2026-11-25 三端统一口径）。
  static bool get supportsInAppUpdate =>
      defaultTargetPlatform == TargetPlatform.android;

  /// 升级要去的应用商店名（提示文案用；Android 不需要）。
  static String get updateStoreName {
    switch (defaultTargetPlatform) {
      case TargetPlatform.ohos:
        return '华为应用市场（AppGallery）';
      case TargetPlatform.iOS:
        return 'App Store';
      case TargetPlatform.android:
        return '应用商店';
      default:
        return '应用商店';
    }
  }

  /// 本机安装版本（"versionName+versionCode"，如 1.0.14+15）。
  ///
  /// Android 读 gradle versionName/longVersionCode、iOS 读
  /// CFBundleShortVersionString/CFBundleVersion——两者都由 Flutter 工具链从
  /// app/pubspec.yaml 的 version 自动注入，随发版自动同步（2026-11-15
  /// 发版号漂移修复：不再在 Dart 侧写死版本字符串）。
  /// 成功结果缓存（整包生命周期版本不变）；失败（含测试环境无 handler）
  /// 返回 null，调用方降级展示并跳过更新比较。
  static String? _cachedVersion;

  static Future<String?> appVersion() async {
    if (_cachedVersion != null) return _cachedVersion;
    try {
      final r =
          await _channel.invokeMethod<Map<Object?, Object?>>('appVersion');
      final v = r?['version'] as String?;
      final c = r?['code'] as num?;
      if (v != null && v.isNotEmpty && c != null) {
        _cachedVersion = '$v+$c';
      }
    } on PlatformException {
      // 原生侧异常：落 null 降级。
    } on MissingPluginException {
      // 测试环境无 handler：落 null 降级。
    }
    return _cachedVersion;
  }

  /// 用系统 TTS 朗读一段文本。返回是否成功启动（TTS 初始化失败返回 false）。
  static Future<bool> speak(String text) async {
    if (text.trim().isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('speak', text) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 停止朗读（切换消息 / 退出页面时调用；幂等）。
  static Future<void> stopSpeak() async {
    try {
      await _channel.invokeMethod<void>('stopSpeak');
    } on PlatformException {
      // 忽略：停止失败无影响。
    } on MissingPluginException {
      // 同上。
    }
  }

  /// 调起系统分享面板（纯文本）。返回是否有可用接收方。
  static Future<bool> share(String text) async {
    if (text.trim().isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('share', text) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 调起系统分享面板分享**文件字节**（产物卡/交付卡用）。
  ///
  /// 与 [share] 的区别：接收方收到的是文件本体，不是路径字符串。
  /// Android 写应用缓存 + FileProvider + ACTION_SEND；iOS 写 caches +
  /// UIActivityViewController；鸿蒙暂未接入，返回 false，调用方回退路径分享。
  static Future<bool> shareFile({
    required String name,
    required List<int> bytes,
    String? mime,
  }) async {
    if (name.trim().isEmpty || bytes.isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('shareFile', {
            'name': name,
            'mime': mime ?? '',
            'bytes': Uint8List.fromList(bytes),
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  // ── 文件分享/保存接缝（2026-12-09 随上游同步引入）─────────────────────
  // 上游的 `ui/file_actions.dart`（DshFileActions）按 [fileSaveShareSupported]
  // 决定是否在 md/视频/音频页渲染「分享 / 保存到本机」两个按钮；它的原生半边
  // 是 Android `PlatformMedia.kt`（系统下载器 + FileProvider）与鸿蒙
  // `platform/FileTransfer.ets`，本仓尚未接线（Android 的 MainActivity.kt
  // 仍是本仓版本，没有这些 method channel 分支）。
  // 这里先只把 **Dart 接缝**补齐：闸门关着 → 按钮不渲染，调用一律 false，
  // 页面保持本仓原有的「打开 / 分享」行为。接原生时改这三处的实现即可，
  // 调用方（file_actions.dart / md_viewer.dart）不用动。

  /// 用系统浏览器打开外部地址（Gitee 授权页 / 会合服务用）。
  ///
  /// 固定 `LaunchMode.externalApplication`：OAuth 的回环回调（127.0.0.1）只有
  /// 真浏览器能回连，应用内 WebView 拿不到。地址非法或没装浏览器时返回 false，
  /// 调用方（`bridge/gitee_account.dart` 的 `giteeLogin`）据此报中文原因。
  static Future<bool> openUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return false;
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      return false;
    }
  }

  /// 分享与「保存到本机」是否可用：当前三端都未接线 → false。
  static bool get fileSaveShareSupported => false;

  /// 直接分享远程媒体地址（原生流式下载，不进 Dart 内存）。未接线 → false。
  static Future<bool> shareUrl({
    required String name,
    required String url,
    String? mime,
    Map<String, String>? headers,
  }) async => false;

  /// 把远程媒体保存到本机下载目录。未接线 → false。
  static Future<bool> saveUrl({
    required String name,
    required String url,
    String? mime,
    Map<String, String>? headers,
  }) async => false;

  /// 把内存里的字节保存到本机下载目录。未接线 → false。
  static Future<bool> saveFile({
    required String name,
    required List<int> bytes,
    String? mime,
  }) async => false;

  /// 调起系统相册/文件选择器选一张图（真机反馈 2026-11-04 第 2 项，
  /// 零依赖方案：Android ACTION_GET_CONTENT，vivo 拦应用内注入但不拦系统选择器）。
  ///
  /// 返回 {path, name, mediaType}（原生侧已按字节魔数定类型，并把内核不收的
  /// HEIC/HEIF/BMP/AVIF 转码成 JPEG/PNG 后复制进应用缓存目录）；
  /// 失败返回 {error: 中文原因}（不再静默吞掉，docs/huawei-heic-upload-report.md
  /// §4.4）；用户取消返回 null。
  static Future<Map<String, String>?> pickImage() async {
    try {
      final r = await _channel
          .invokeMethod<Map<Object?, Object?>>('pickImage');
      if (r == null) return null;
      final error = r['error'] as String?;
      if (error != null && error.isNotEmpty) {
        return {'error': error};
      }
      final path = r['path'] as String?;
      final name = r['name'] as String?;
      final mediaType = r['mediaType'] as String?;
      if (path == null || path.isEmpty) return null;
      return {
        'path': path,
        'name': name ?? '',
        'mediaType': mediaType ?? '',
      };
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 调起系统相册/文件选择器**多选**图片（2026-12-05 真机反馈「上传图片选择
  /// 要可以多选」）。
  ///
  /// 与 [pickImage] 走同一套原生预处理（字节魔数定类型、HEIC 等转码、复制进
  /// 应用缓存），只是选择器允许多选：
  /// - Android：`ACTION_GET_CONTENT` + `EXTRA_ALLOW_MULTIPLE`，从 `clipData` 逐个取；
  /// - iOS：`PHPickerConfiguration.selectionLimit = limit`；
  /// - 鸿蒙：`PhotoViewPicker.maxSelectNumber = limit`。
  ///
  /// [limit] 是本次最多能选几张（输入条按剩余空位传 6 − 已有张数）。
  /// 返回按选择顺序排好的列表，每条要么是 `{path,name,mediaType}`，要么是
  /// `{error: 中文原因}`（单张失败不影响其它张）；用户取消 / 通道异常返回 null。
  static Future<List<Map<String, String>>?> pickImages({int limit = 6}) async {
    try {
      final r = await _channel.invokeMethod<List<Object?>>('pickImages', {
        'limit': limit,
      });
      if (r == null) return null;
      final out = <Map<String, String>>[];
      for (final item in r) {
        if (item is! Map) continue;
        final error = item['error'] as String?;
        if (error != null && error.isNotEmpty) {
          out.add({'error': error});
          continue;
        }
        final path = item['path'] as String?;
        if (path == null || path.isEmpty) continue;
        out.add({
          'path': path,
          'name': item['name'] as String? ?? '',
          'mediaType': item['mediaType'] as String? ?? '',
        });
      }
      return out;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 拉起系统安装器安装已下好的 APK（2026-12-02：下载改由 Dart 侧带代理完成，
  /// 见 bridge/apk_download.dart，这里只负责「把文件交给安装器」）。
  ///
  /// [path] 是应用自己写的临时文件路径；原生侧会拷进 `cacheDir/install/`
  /// 再经 FileProvider 授权。「安装未知应用」授权由系统安装器向用户索取，
  /// 本 App 不声明 REQUEST_INSTALL_PACKAGES。返回是否成功调起。
  static Future<bool> installApkFile(String path) async {
    if (path.trim().isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('installApkFile', {
            'path': path,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 用系统「打开方式」打开文件字节（文件卡第四轮反馈 6 改进：
  /// 非 md 文件交给系统查看器）。字节写入应用缓存目录后经 FileProvider
  /// 共享——Android ACTION_VIEW，无存储权限。返回是否成功调起。
  static Future<bool> openFile({
    required String name,
    required List<int> bytes,
    String? mime,
  }) async {
    if (name.trim().isEmpty || bytes.isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('openFile', {
            'name': name,
            'mime': mime ?? '',
            'bytes': Uint8List.fromList(bytes),
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
