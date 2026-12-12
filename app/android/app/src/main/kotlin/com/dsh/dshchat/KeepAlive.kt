package com.dsh.dshchat

import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * `dsh/keepalive` 通道的实现：开/关生成期间的前台服务。
 *
 * 失败一律吞掉并回 false——保活是锦上添花，挂不上也不能拖垮发送流程
 * （Dart 侧 `DshKeepAlive.setActive` 同样把异常变 false）。
 */
object KeepAlive {
    fun setActive(context: Context, active: Boolean, title: String?): Boolean {
        return try {
            val intent = Intent(context, KeepAliveService::class.java)
                .putExtra(KeepAliveService.EXTRA_TITLE, title)
            if (active) {
                KeepAliveService.ensureChannel(context)
                // API 26+ 必须 startForegroundService；API 34 起系统按 manifest 里
                // 的 FOREGROUND_SERVICE_DATA_SYNC 校验类型。
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                true
            } else {
                context.stopService(intent)
                KeepAliveService.running = false
                true
            }
        } catch (e: Exception) {
            // ForegroundServiceStartNotAllowedException（API 31+ 后台启动）等。
            KeepAliveService.running = false
            false
        }
    }
}
