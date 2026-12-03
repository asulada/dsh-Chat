package com.dsh.dshchat

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.provider.CalendarContract
import java.util.TimeZone
import java.util.UUID

/**
 * calendar.* 与 reminders.*。
 *
 * calendar 用系统 CalendarContract（真实现，但依赖设备上存在可写日历账户）；
 * reminders 在 Android 没有系统级等价物，按桥的语义落到应用内存储 +
 * AlarmManager（受限实现，见 DeviceSchedules）。
 */
internal object DeviceCalendarTools {

    fun create(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val title = args.requireString("title", 500)
            val start = args.requireIsoMillis("start")
            val end = args.requireIsoMillis("end")
            if (end <= start) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "end 必须晚于 start")
            }
            val allDay = args.bool("allDay", false)
            val timeZone = readTimeZone(args)
            val location = args.optionalString("location")?.let { DeviceToolTime.truncate(it, 1000) }
            val notes = args.optionalString("notes")?.let { DeviceToolTime.truncate(it, 10000) }
            val alert = args.int("alertMinutesBefore")?.also {
                if (it < 0 || it > 40320) {
                    throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "alertMinutesBefore 越界")
                }
            }
            val operationId = args.requireUuid("operationId")

            if (!activity.hasPermission(Manifest.permission.READ_CALENDAR) ||
                !activity.hasPermission(Manifest.permission.WRITE_CALENDAR)
            ) {
                throw failure(DeviceToolErrorCode.PERMISSION_DENIED, "未授予日历读写权限")
            }
            val calendarId = writableCalendarId(activity)
                ?: throw failure(
                    DeviceToolErrorCode.UNSUPPORTED,
                    "设备上没有可写日历账户（请在系统日历里登录账户后重试）",
                )

            val storedStart: Long
            val storedEnd: Long
            if (allDay) {
                storedStart = DeviceToolTime.utcStartOfDay(start, timeZone.id)
                storedEnd = DeviceToolTime.utcStartOfDay(end, timeZone.id)
                    .let { if (it <= storedStart) storedStart + 86_400_000L else it }
            } else {
                storedStart = start
                storedEnd = end
            }

            val values = ContentValues()
            values.put(CalendarContract.Events.CALENDAR_ID, calendarId)
            values.put(CalendarContract.Events.TITLE, title)
            values.put(CalendarContract.Events.EVENT_TIMEZONE, timeZone.id)
            values.put(CalendarContract.Events.DTSTART, storedStart)
            values.put(CalendarContract.Events.DTEND, storedEnd)
            values.put(CalendarContract.Events.ALL_DAY, if (allDay) 1 else 0)
            if (location != null) values.put(CalendarContract.Events.EVENT_LOCATION, location)
            if (notes != null) values.put(CalendarContract.Events.DESCRIPTION, notes)
            if (alert != null) values.put(CalendarContract.Events.HAS_ALARM, 1)

            val uri = activity.contentResolver.insert(CalendarContract.Events.CONTENT_URI, values)
                ?: throw failure(DeviceToolErrorCode.UNAVAILABLE, "系统日历拒绝写入")
            val eventId = uri.lastPathSegment?.toLongOrNull()
                ?: throw failure(DeviceToolErrorCode.INTERNAL, "无法解析新建日程 id")

            if (alert != null) {
                // 提醒插入失败不该把「日程已建好」整体判失败。
                try {
                    val reminder = ContentValues().apply {
                        put(CalendarContract.Reminders.EVENT_ID, eventId)
                        put(CalendarContract.Reminders.MINUTES, alert)
                        put(CalendarContract.Reminders.METHOD, CalendarContract.Reminders.METHOD_ALERT)
                    }
                    activity.contentResolver.insert(CalendarContract.Reminders.CONTENT_URI, reminder)
                } catch (_: Exception) {
                    // 忽略：日程本身已创建。
                }
            }

            // 全天事件按 CalendarContract 约定存 UTC 零点，回执也用 UTC 表示日期，
            // 避免用请求时区格式化后显示成 08:00 这类偏移。
            val outputZone = if (allDay) "UTC" else timeZone.id
            ctx.success(
                linkedMapOf(
                    "id" to uri.toString(),
                    "title" to title,
                    "start" to DeviceToolTime.formatIsoDate(storedStart, outputZone),
                    "end" to DeviceToolTime.formatIsoDate(storedEnd, outputZone),
                    "timeZone" to timeZone.id,
                    "allDay" to allDay,
                    "operationId" to operationId,
                    "status" to "created",
                ),
            )
        }
    }

    fun busy(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val start = args.requireIsoMillis("start")
            val end = args.requireIsoMillis("end")
            if (end <= start) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "end 必须晚于 start")
            }
            val timeZone = readTimeZone(args)
            if (!activity.hasPermission(Manifest.permission.READ_CALENDAR)) {
                throw failure(DeviceToolErrorCode.PERMISSION_DENIED, "未授予日历读取权限")
            }

            val builder = CalendarContract.Instances.CONTENT_URI.buildUpon()
                .appendPath(start.toString())
                .appendPath(end.toString())
            val intervals = ArrayList<Map<String, Any?>>()
            var truncated = false
            activity.contentResolver.query(
                builder.build(),
                arrayOf(CalendarContract.Instances.BEGIN, CalendarContract.Instances.END),
                "${CalendarContract.Instances.STATUS} != ?",
                arrayOf(CalendarContract.Instances.STATUS_CANCELED.toString()),
                "${CalendarContract.Instances.BEGIN} ASC",
            )?.use { cursor ->
                val total = cursor.count
                truncated = total > 2000
                val take = minOf(total, 2000)
                while (intervals.size < take && cursor.moveToNext()) {
                    val begin = cursor.getLong(0)
                    val finish = cursor.getLong(1)
                    if (finish <= begin) continue
                    intervals.add(
                        linkedMapOf(
                            "start" to DeviceToolTime.formatIsoDate(begin, timeZone.id),
                            "end" to DeviceToolTime.formatIsoDate(finish, timeZone.id),
                        ),
                    )
                }
            }

            ctx.success(
                linkedMapOf(
                    "collectedAt" to DeviceToolTime.formatIsoDate(System.currentTimeMillis(), "UTC"),
                    "timeZone" to timeZone.id,
                    "coverage" to "calendar-instances",
                    "truncated" to truncated,
                    "source" to "android-calendar",
                    "availability" to "available",
                    "busyIntervals" to intervals,
                ),
            )
        }
    }

    private fun readTimeZone(args: ToolArguments): TimeZone {
        val raw = args.optionalString("timeZone")
        if (raw != null && raw.length > 80) {
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "timeZone 超长")
        }
        return DeviceToolTime.zone(raw)
    }

    private fun writableCalendarId(activity: Activity): Long? {
        val projection = arrayOf(CalendarContract.Calendars._ID)
        val selection =
            "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ? AND " +
                "${CalendarContract.Calendars.VISIBLE} = 1"
        val selectionArgs = arrayOf(CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR.toString())
        val resolver = activity.contentResolver

        fun query(sortOrder: String?): Long? = resolver.query(
            CalendarContract.Calendars.CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            sortOrder,
        )?.use { cursor -> if (cursor.moveToFirst()) cursor.getLong(0) else null }

        return try {
            query("${CalendarContract.Calendars.IS_PRIMARY} DESC") ?: query(null)
        } catch (_: Exception) {
            query(null)
        }
    }
}

internal object DeviceReminderTools {

    fun create(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val title = args.requireString("title", 500)
            val dueAt = args.isoMillis("dueDate")
            val timeZone = args.optionalString("timeZone") ?: TimeZone.getDefault().id
            if (timeZone.length > 80) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "timeZone 超长")
            }
            val priority = args.int("priority") ?: 0
            if (priority !in setOf(0, 1, 5, 9)) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "priority 只支持 0/1/5/9")
            }
            val notify = args.bool("notify", dueAt != null)
            val notes = args.optionalString("notes")?.let { DeviceToolTime.truncate(it, 2000) }.orEmpty()
            val operationId = args.requireUuid("operationId")

            val reminder = LocalReminder(
                id = UUID.randomUUID().toString(),
                title = title,
                dueAt = dueAt,
                timeZone = timeZone,
                notes = notes,
                priority = priority,
                notify = notify,
                createdAt = System.currentTimeMillis(),
            )
            val all = DeviceToolStore.reminders(activity).apply { add(reminder) }
            DeviceToolStore.saveReminders(activity, all)
            if (reminder.dueAt != null && reminder.notify) {
                DeviceSchedules.schedule(activity, reminder.id, reminder.dueAt, DeviceSchedules.TYPE_REMINDER)
            }

            ctx.success(
                linkedMapOf(
                    "id" to reminder.id,
                    "title" to reminder.title,
                    "dueDate" to reminder.dueAt?.let {
                        DeviceToolTime.formatIsoDate(it, timeZone)
                    },
                    "timeZone" to timeZone,
                    "notify" to reminder.notify,
                    "priority" to reminder.priority,
                    "operationId" to operationId,
                    "status" to "created",
                ),
            )
        }
    }

    fun list(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val start = args.isoMillis("start")
            val end = args.isoMillis("end")
            val timeZone = args.optionalString("timeZone") ?: TimeZone.getDefault().id
            val all = DeviceToolStore.reminders(activity)
                .filter { reminder ->
                    val due = reminder.dueAt
                    when {
                        due == null -> true
                        start == null && end == null -> true
                        else -> (start == null || due >= start) && (end == null || due <= end)
                    }
                }
                .sortedWith { left, right ->
                    val a = left.dueAt
                    val b = right.dueAt
                    when {
                        a == null && b == null -> 0
                        a == null -> 1
                        b == null -> -1
                        else -> a.compareTo(b)
                    }
                }

            val items = all.take(100).map { reminder ->
                linkedMapOf<String, Any?>(
                    "title" to reminder.title,
                    "completed" to false,
                    "dueDate" to reminder.dueAt?.let {
                        DeviceToolTime.formatIsoDate(it, timeZone)
                    },
                )
            }
            ctx.success(
                linkedMapOf(
                    "collectedAt" to DeviceToolTime.formatIsoDate(System.currentTimeMillis(), "UTC"),
                    "timeZone" to timeZone,
                    "truncated" to (all.size > 100),
                    "source" to "android-local-reminders",
                    "availability" to "available",
                    "items" to items,
                ),
            )
        }
    }
}
