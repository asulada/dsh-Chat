package com.dsh.dshchat

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * 生成期间的临时前台服务（`dataSync` 类型）。
 *
 * 为什么：手机切后台后系统冻结进程、掐 socket，一轮生成要几分钟——被掐的
 * 只是实时进度流，任务还在桥上跑，但「结束提醒」和「边跑边看」都没了。
 * 只在流式生成期间挂：通知常驻、不可划掉（`setOngoing`），生成收尾由 Dart
 * 侧（`ChatState._syncKeepAlive`）立刻 `stopService`。
 *
 * 权限：Android 14（API 34）起 `dataSync` 前台服务要
 * `FOREGROUND_SERVICE_DATA_SYNC`，manifest 已声明；Android 13 起没有
 * `POST_NOTIFICATIONS` 时服务仍能跑、通知只是不显示（不阻断生成）。
 */
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() }
            ?: "正在生成回答"
        ensureChannel(this)
        val n = build(this, title)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(ID, n)
            }
            running = true
        } catch (e: Exception) {
            // 前台服务被系统拒（配额/权限）：放行生成流程，别把异常抛给 Dart。
            running = false
        }
        // START_NOT_STICKY：进程被杀后不要自己复活（新的一轮生成会重新拉起）。
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    companion object {
        const val ID = 7401
        const val CHANNEL_ID = "keepalive"
        const val EXTRA_TITLE = "title"

        /** 服务是否在跑（诊断/测试）。 */
        @Volatile
        var running: Boolean = false

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL_ID) != null) return
            val ch = NotificationChannel(
                CHANNEL_ID,
                "生成中",
                NotificationManager.IMPORTANCE_LOW,
            )
            ch.description = "生成回答期间保持连接"
            ch.setShowBadge(false)
            nm.createNotificationChannel(ch)
        }

        private fun build(context: Context, title: String): Notification {
            val open = PendingIntent.getActivity(
                context,
                0,
                Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setContentTitle(title)
                .setContentText("切到别的应用也会继续生成，完成后通知你。")
                .setSmallIcon(android.R.drawable.stat_notify_sync)
                .setOngoing(true)
                .setSilent(true)
                .setContentIntent(open)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .build()
        }
    }
}
