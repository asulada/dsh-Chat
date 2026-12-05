package com.dsh.dshchat

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * 本地提醒 / 本地闹钟的 AlarmManager 调度。
 *
 * 限制说明：Android 没有系统级「提醒事项」库，也没有可查询的系统闹钟表；
 * 本实现把数据存在应用内（SharedPreferences），用 AlarmManager + 通知触发。
 * 卸载应用即丢失，跨设备不同步；精确闹钟在 Android 12+ 需要用户授予
 * `SCHEDULE_EXACT_ALARM`，未授予时退化为 setAndAllowWhileIdle（可能延迟）。
 */
internal object DeviceSchedules {
    const val TYPE_REMINDER = "reminder"
    const val TYPE_ALARM = "alarm"

    const val ACTION_FIRE = "com.dsh.dshchat.action.DEVICE_TOOL_FIRE"
    const val ACTION_RESCHEDULE = "com.dsh.dshchat.action.DEVICE_TOOL_RESCHEDULE"
    const val EXTRA_ID = "dsh_device_tool_id"
    const val EXTRA_TYPE = "dsh_device_tool_type"

    fun schedule(context: Context, id: String, atMillis: Long, type: String) {
        val pending = pendingIntent(context, id, type, PendingIntent.FLAG_UPDATE_CURRENT) ?: return
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        try {
            val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                manager.canScheduleExactAlarms()
            if (canExact) {
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
            } else {
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
            }
        } catch (_: SecurityException) {
            // 精确闹钟权限被系统收回时退化为非精确，不把工具调用判失败。
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
        }
    }

    fun cancel(context: Context, id: String, type: String) {
        val pending = pendingIntent(context, id, type, PendingIntent.FLAG_NO_CREATE) ?: return
        context.getSystemService(AlarmManager::class.java)?.cancel(pending)
        pending.cancel()
    }

    /** 开机 / 应用升级后重排未来触发项（系统会清空 AlarmManager）。 */
    fun rescheduleAll(context: Context) {
        val now = System.currentTimeMillis()
        DeviceToolStore.reminders(context).forEach { reminder ->
            val due = reminder.dueAt
            if (due != null && due > now && reminder.notify) {
                schedule(context, reminder.id, due, TYPE_REMINDER)
            }
        }
        DeviceToolStore.alarms(context).forEach { alarm ->
            if (alarm.fireAt > now && alarm.state == "scheduled") {
                schedule(context, alarm.id, alarm.fireAt, TYPE_ALARM)
            }
        }
    }

    private fun pendingIntent(
        context: Context,
        id: String,
        type: String,
        extraFlags: Int,
    ): PendingIntent? {
        val intent = Intent(context, DeviceAlarmReceiver::class.java).apply {
            action = ACTION_FIRE
            putExtra(EXTRA_ID, id)
            putExtra(EXTRA_TYPE, type)
        }
        return PendingIntent.getBroadcast(
            context,
            "$type:$id".hashCode(),
            intent,
            extraFlags or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
