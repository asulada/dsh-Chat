package com.dsh.dshchat

import android.app.Activity
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// 全屏视频隐藏/恢复系统栏（dsh/system_ui）。
/// targetSdk 36 的系统忽略 Flutter 引擎的旧 SYSTEM_UI_FLAG_FULLSCREEN，
/// 必须由 WindowInsetsControllerCompat 接管（FlutterPlatformPlugin.mm 的 iOS
/// 路径不受影响，Dart 侧只在 Android 走本通道）。
class SystemUiChannel(activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "dsh/system_ui")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setFullscreen" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    applyFullscreen(activity, enabled)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun applyFullscreen(activity: Activity, enabled: Boolean) {
        activity.runOnUiThread {
            val window = activity.window
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            if (enabled) {
                controller.systemBarsBehavior =
                    WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(WindowInsetsCompat.Type.systemBars())
            } else {
                controller.show(WindowInsetsCompat.Type.systemBars())
            }
        }
    }
}
