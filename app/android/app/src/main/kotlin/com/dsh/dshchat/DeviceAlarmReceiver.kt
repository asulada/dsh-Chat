package com.dsh.dshchat

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

/** 本地提醒 / 本地闹钟的触发入口。 */
class DeviceAlarmReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            DeviceSchedules.ACTION_RESCHEDULE,
            -> DeviceSchedules.rescheduleAll(context)

            else -> fire(context, intent)
        }
    }

    private fun fire(context: Context, intent: Intent) {
        val type = intent.getStringExtra(DeviceSchedules.EXTRA_TYPE) ?: return
        val id = intent.getStringExtra(DeviceSchedules.EXTRA_ID) ?: return
        when (type) {
            DeviceSchedules.TYPE_ALARM -> fireAlarm(context, id)
            DeviceSchedules.TYPE_REMINDER -> fireReminder(context, id)
        }
    }

    private fun fireAlarm(context: Context, id: String) {
        synchronized(DeviceToolStore) {
            val alarms = DeviceToolStore.alarms(context)
            val index = alarms.indexOfFirst { it.id == id }
            if (index < 0) return
            val alarm = alarms[index]
            if (alarm.state != "scheduled") return
            alarms[index] = alarm.copy(state = "alerting")
            DeviceToolStore.saveAlarms(context, alarms)
            notify(context, id, "闹钟", alarm.title)
        }
    }

    private fun fireReminder(context: Context, id: String) {
        val reminder = DeviceToolStore.reminders(context).firstOrNull { it.id == id } ?: return
        if (!reminder.notify) return
        val text = reminder.notes.ifBlank { "提醒时间到了" }
        notify(context, id, reminder.title, text)
    }

    private fun notify(context: Context, id: String, title: String, text: String) {
        try {
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID,
                        "手机能力提醒",
                        NotificationManager.IMPORTANCE_HIGH,
                    ),
                )
            }
            val builder = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle(title)
                .setContentText(text)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
            context.packageManager.getLaunchIntentForPackage(context.packageName)?.let { launch ->
                builder.setContentIntent(
                    PendingIntent.getActivity(
                        context,
                        0,
                        launch,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
            }
            manager.notify(id.hashCode(), builder.build())
        } catch (_: Exception) {
            // 通知失败不影响 AlarmManager 状态；工具回执已在此之前完成。
        }
    }

    private companion object {
        const val CHANNEL_ID = "dsh_device_tools"
    }
}
