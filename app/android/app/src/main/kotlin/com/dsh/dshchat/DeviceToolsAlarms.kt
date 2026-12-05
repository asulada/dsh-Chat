package com.dsh.dshchat

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.AlarmClock
import java.util.Calendar
import java.util.UUID

/**
 * alarms.*：
 * - open-create 只向系统时钟发 `AlarmClock.ACTION_SET_ALARM`（handoff），
 *   回执如实说「已请求」，不声称已创建/一定会响；
 * - create/list/cancel 是应用内本地闹钟（SharedPreferences + AlarmManager +
 *   通知），因为 Android 不向第三方提供可查询/可取消的系统闹钟表。
 */
internal object DeviceAlarmTools {

    fun openCreate(activity: Activity, ctx: ToolInvocation) {
        val args = ctx.args
        val operationId = args.requireUuid("operationId")
        val title = args.requireString("title", 500)
        val fireAt = args.requireIsoMillis("fireDate")
        val timeZone = args.optionalString("timeZone") ?: java.util.TimeZone.getDefault().id
        if (timeZone.length > 80) {
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "timeZone 超长")
        }

        val calendar = Calendar.getInstance(DeviceToolTime.zone(timeZone)).apply {
            timeInMillis = fireAt
        }
        val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
            putExtra(AlarmClock.EXTRA_HOUR, calendar.get(Calendar.HOUR_OF_DAY))
            putExtra(AlarmClock.EXTRA_MINUTES, calendar.get(Calendar.MINUTE))
            putExtra(AlarmClock.EXTRA_MESSAGE, title)
            putExtra(AlarmClock.EXTRA_SKIP_UI, true)
        }
        try {
            activity.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            throw failure(DeviceToolErrorCode.UNSUPPORTED, "设备上没有处理 SET_ALARM 的时钟应用")
        } catch (e: SecurityException) {
            throw failure(DeviceToolErrorCode.PERMISSION_DENIED, e.message ?: "无法打开系统时钟")
        }

        ctx.success(
            linkedMapOf(
                "operationId" to operationId,
                "status" to "handoff-requested",
                "skipUIRequested" to true,
                "title" to title,
                "fireDate" to DeviceToolTime.formatIsoDate(fireAt, timeZone),
                "timeZone" to timeZone,
            ),
        )
    }

    fun create(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val operationId = args.requireUuid("operationId")
            val title = args.requireString("title", 500)
            val fireAt = args.requireIsoMillis("fireDate")
            val timeZone = args.optionalString("timeZone") ?: java.util.TimeZone.getDefault().id
            if (timeZone.length > 80) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "timeZone 超长")
            }

            val alarm = LocalAlarm(
                id = UUID.randomUUID().toString(),
                title = title,
                fireAt = fireAt,
                timeZone = timeZone,
                state = "scheduled",
                createdAt = System.currentTimeMillis(),
            )
            synchronized(DeviceToolStore) {
                DeviceToolStore.saveAlarms(activity, DeviceToolStore.alarms(activity).apply { add(alarm) })
            }
            DeviceSchedules.schedule(activity, alarm.id, alarm.fireAt, DeviceSchedules.TYPE_ALARM)

            ctx.success(
                linkedMapOf(
                    "operationId" to operationId,
                    "status" to "created",
                    "id" to alarm.id,
                    "title" to alarm.title,
                    "fireDate" to DeviceToolTime.formatIsoDate(alarm.fireAt, timeZone),
                    "timeZone" to timeZone,
                    "state" to alarm.state,
                ),
            )
        }
    }

    fun list(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val all = DeviceToolStore.alarms(activity).sortedBy { it.fireAt }
            val items = all.take(100).map { alarm ->
                linkedMapOf<String, Any?>(
                    "id" to alarm.id,
                    "title" to alarm.title,
                    "fireDate" to DeviceToolTime.formatIsoDate(alarm.fireAt, alarm.timeZone),
                    "timeZone" to alarm.timeZone,
                    "state" to alarm.state,
                )
            }
            ctx.success(
                linkedMapOf(
                    "items" to items,
                    "truncated" to (all.size > 100),
                    "source" to "whaleness-host-alarms",
                ),
            )
        }
    }

    fun cancel(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val operationId = args.requireUuid("operationId")
            val alarmId = args.requireUuid("alarmId")
            synchronized(DeviceToolStore) {
                val alarms = DeviceToolStore.alarms(activity)
                val remaining = alarms.filterNot { it.id == alarmId }
                if (remaining.size != alarms.size) {
                    DeviceToolStore.saveAlarms(activity, remaining)
                }
            }
            DeviceSchedules.cancel(activity, alarmId, DeviceSchedules.TYPE_ALARM)
            ctx.success(
                linkedMapOf(
                    "id" to alarmId,
                    "operationId" to operationId,
                    "status" to "cancelled",
                ),
            )
        }
    }
}
