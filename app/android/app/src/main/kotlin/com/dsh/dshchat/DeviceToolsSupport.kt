package com.dsh.dshchat

import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 设备工具（dshchat/device_tools）原生实现的共享底座。
 *
 * 错误码统一小写：桥的 `DEVICE_ERROR_PATTERN = /^[a-z_]{1,64}$/`（bridge
 * `src/host/device-tools.ts:30`），大写码透传回桥会被替换成 `device_error`。
 * Dart 侧 `DeviceToolError` 的注释同样要求 `cancelled` / `permission_denied`
 * 这类小写形态（`app/lib/bridge/device_tool_outcome.dart`）。
 */
internal object DeviceToolErrorCode {
    const val BAD_ARGUMENTS = "bad_arguments"
    const val UNSUPPORTED = "unsupported"
    const val UNAVAILABLE = "unavailable"
    const val PERMISSION_DENIED = "permission_denied"
    const val TIMEOUT = "timeout"
    const val CANCELLED = "cancelled"
    const val NOT_FOUND = "not_found"
    const val CONFLICT = "conflict"
    const val INTERNAL = "internal_error"
}

/** 工具实现主动抛出的、带稳定错误码的失败。 */
internal class DeviceToolFailure(
    val code: String,
    message: String,
) : Exception(message)

internal fun failure(code: String, message: String): DeviceToolFailure =
    DeviceToolFailure(code, message)

/**
 * 一次调用的上下文。
 *
 * `deliverEvent` 由通道负责投递到 Flutter（一定回主线程）；`onFinished`
 * 让通道清掉 pending / 超时任务。结果只投递一次。
 */
internal class ToolInvocation(
    val invocationId: String,
    val tool: String,
    val args: ToolArguments,
    private val deliverEvent: (Map<String, Any?>) -> Unit,
    private val onFinished: (String) -> Unit,
    private val executor: ExecutorService,
    private val main: Handler,
) {
    private val finished = AtomicBoolean(false)
    val cancelled = AtomicBoolean(false)

    fun success(result: Map<String, Any?>) {
        finish(
            linkedMapOf(
                "type" to "result",
                "invocationId" to invocationId,
                "status" to "success",
                "result" to result,
            ),
        )
    }

    fun failure(code: String, message: String) {
        finish(
            linkedMapOf(
                "type" to "result",
                "invocationId" to invocationId,
                "status" to "failure",
                "errorCode" to code,
                "message" to message,
            ),
        )
    }

    fun failure(error: DeviceToolFailure) = failure(error.code, error.message ?: error.code)

    /** 取消（Dart 侧随后自己回 `device-tool-cancelled`，原生不再投递结果）。 */
    fun cancel(): Boolean {
        cancelled.set(true)
        val won = finished.compareAndSet(false, true)
        if (won) onFinished(invocationId)
        return won
    }

    fun isFinished(): Boolean = finished.get()

    /** 后台执行（Geocoder / MediaStore / ContentResolver 等阻塞调用）。 */
    fun io(block: () -> Unit) {
        executor.execute {
            if (isFinished()) return@execute
            try {
                block()
            } catch (t: Throwable) {
                failureFrom(t)
            }
        }
    }

    /** 回主线程执行（startActivity / picker / LocationManager 回调注册）。 */
    fun ui(block: () -> Unit) {
        main.post {
            if (isFinished()) return@post
            try {
                block()
            } catch (t: Throwable) {
                failureFrom(t)
            }
        }
    }

    fun failureFrom(t: Throwable) {
        when (t) {
            is DeviceToolFailure -> failure(t.code, t.message ?: t.code)
            is SecurityException -> failure(
                DeviceToolErrorCode.PERMISSION_DENIED,
                t.message ?: "缺少系统权限",
            )
            is IllegalArgumentException -> failure(
                DeviceToolErrorCode.BAD_ARGUMENTS,
                t.message ?: "参数不合法",
            )
            is IOException -> failure(
                DeviceToolErrorCode.UNAVAILABLE,
                t.message ?: "系统服务暂不可用",
            )
            else -> failure(DeviceToolErrorCode.INTERNAL, t.message ?: t.javaClass.simpleName)
        }
    }

    private fun finish(event: Map<String, Any?>) {
        if (!finished.compareAndSet(false, true)) return
        deliverEvent(event)
        onFinished(invocationId)
    }
}

/** 入参读取器：缺字段 / 类型不对统一抛 `bad_arguments`。 */
internal class ToolArguments(private val values: Map<String, Any?>) {
    fun string(key: String): String? = values[key] as? String

    fun optionalString(key: String): String? = (values[key] as? String)?.trim()

    fun requireString(key: String, max: Int = 500): String {
        val value = string(key)?.trim()
        if (value.isNullOrEmpty() || value.length > max) {
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "$key 缺失或超长")
        }
        return value
    }

    fun int(key: String): Int? = (values[key] as? Number)?.toInt()

    fun requireInt(key: String): Int {
        return int(key) ?: throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "$key 缺失")
    }

    fun double(key: String): Double? = (values[key] as? Number)?.toDouble()

    fun requireDouble(key: String, key2: String? = null): Double {
        val value = double(key)
        if (value == null) {
            val label = if (key2 == null) key else "$key/$key2"
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "$label 缺失")
        }
        return value
    }

    fun bool(key: String, default: Boolean = false): Boolean =
        values[key] as? Boolean ?: default

    fun requireUuid(key: String): String {
        val raw = requireString(key, 64)
        try {
            // UUID.fromString 对 1-1-1-1-1 这类也放行，再按标准 36 字符形态复检。
            if (raw.length != 36 || UUID.fromString(raw).toString() != raw.lowercase(Locale.US)) {
                throw IllegalArgumentException("bad uuid")
            }
        } catch (_: IllegalArgumentException) {
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "$key 不是合法 UUID")
        }
        return raw
    }

    fun isoMillis(key: String): Long? {
        val raw = string(key) ?: return null
        return DeviceToolTime.parseIsoDate(raw)
            ?: throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "$key 不是带偏移的 ISO8601 时间")
    }

    fun requireIsoMillis(key: String): Long =
        isoMillis(key) ?: throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "$key 缺失")

    fun requireCoordinatePair(): Pair<Double, Double> {
        val lat = double("latitude")
        val lon = double("longitude")
        if (lat == null || lon == null || lat < -90 || lat > 90 || lon < -180 || lon > 180) {
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "经纬度缺失或越界")
        }
        return lat to lon
    }

    fun raw(key: String): Any? = values[key]
}

internal object DeviceToolTime {
    private val PATTERNS = arrayOf(
        "yyyy-MM-dd'T'HH:mm:ss.SSSXXX",
        "yyyy-MM-dd'T'HH:mm:ssXXX",
        "yyyy-MM-dd'T'HH:mm:ss.SSSXX",
        "yyyy-MM-dd'T'HH:mm:ssXX",
    )

    fun parseIsoDate(raw: String): Long? {
        if (raw.length > 40) return null
        for (pattern in PATTERNS) {
            try {
                val format = SimpleDateFormat(pattern, Locale.US)
                format.isLenient = false
                val parsed = format.parse(raw) ?: continue
                return parsed.time
            } catch (_: Exception) {
                // 换下一个 pattern
            }
        }
        return null
    }

    fun formatIsoDate(epochMillis: Long, timeZoneId: String): String {
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US)
        format.timeZone = zone(timeZoneId)
        return format.format(Date(epochMillis))
    }

    fun zone(timeZoneId: String?): TimeZone =
        if (timeZoneId.isNullOrBlank()) TimeZone.getDefault() else TimeZone.getTimeZone(timeZoneId)

    fun truncate(value: String, max: Int): String =
        if (value.length <= max) value else value.substring(0, max)

    /** 本地日期零点对应的 UTC 毫秒（CalendarContract 全天事件用）。 */
    fun utcStartOfDay(epochMillis: Long, timeZoneId: String): Long {
        val local = java.util.Calendar.getInstance(zone(timeZoneId))
        local.timeInMillis = epochMillis
        val utc = java.util.Calendar.getInstance(TimeZone.getTimeZone("UTC"))
        utc.clear()
        utc.set(
            local.get(java.util.Calendar.YEAR),
            local.get(java.util.Calendar.MONTH),
            local.get(java.util.Calendar.DAY_OF_MONTH),
            0,
            0,
            0,
        )
        return utc.timeInMillis
    }
}

internal fun Context.hasPermission(permission: String): Boolean =
    ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

/**
 * 本地小存储（提醒 / 本地闹钟 / 地图标记 / 权限询问标记）。
 *
 * Android 没有系统级「提醒事项」与可查询的闹钟表；这些能力只能在应用内
 * 用 SharedPreferences 持久化 + AlarmManager 触发，属于**受限实现**。
 */
internal object DeviceToolStore {
    private const val PREFS = "dsh_device_tools_v2"
    private const val KEY_REMINDERS = "reminders"
    private const val KEY_ALARMS = "alarms"
    private const val KEY_MARKERS = "markers"
    private const val KEY_MARKER_OPS = "marker_operations"
    private const val KEY_ASKED_PREFIX = "asked_"

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun loadArray(context: Context, key: String): JSONArray {
        val raw = prefs(context).getString(key, "[]") ?: "[]"
        return try {
            JSONArray(raw)
        } catch (_: Exception) {
            JSONArray()
        }
    }

    private fun saveArray(context: Context, key: String, array: JSONArray) {
        prefs(context).edit().putString(key, array.toString()).apply()
    }

    @Synchronized
    fun reminders(context: Context): MutableList<LocalReminder> {
        val array = loadArray(context, KEY_REMINDERS)
        val out = ArrayList<LocalReminder>(array.length())
        for (i in 0 until array.length()) {
            LocalReminder.fromJson(array.optJSONObject(i))?.let(out::add)
        }
        return out
    }

    @Synchronized
    fun saveReminders(context: Context, reminders: List<LocalReminder>) {
        val array = JSONArray()
        reminders.takeLast(200).forEach { array.put(it.toJson()) }
        saveArray(context, KEY_REMINDERS, array)
    }

    @Synchronized
    fun alarms(context: Context): MutableList<LocalAlarm> {
        val array = loadArray(context, KEY_ALARMS)
        val out = ArrayList<LocalAlarm>(array.length())
        for (i in 0 until array.length()) {
            LocalAlarm.fromJson(array.optJSONObject(i))?.let(out::add)
        }
        return out
    }

    @Synchronized
    fun saveAlarms(context: Context, alarms: List<LocalAlarm>) {
        val array = JSONArray()
        alarms.takeLast(100).forEach { array.put(it.toJson()) }
        saveArray(context, KEY_ALARMS, array)
    }

    @Synchronized
    fun markers(context: Context): MutableList<LocalMarker> {
        val array = loadArray(context, KEY_MARKERS)
        val out = ArrayList<LocalMarker>(array.length())
        for (i in 0 until array.length()) {
            LocalMarker.fromJson(array.optJSONObject(i))?.let(out::add)
        }
        return out
    }

    @Synchronized
    fun saveMarkers(context: Context, markers: List<LocalMarker>) {
        val array = JSONArray()
        markers.takeLast(500).forEach { array.put(it.toJson()) }
        saveArray(context, KEY_MARKERS, array)
    }

    @Synchronized
    fun markerOperation(context: Context, operationId: String): JSONObject? {
        val raw = prefs(context).getString(KEY_MARKER_OPS, "{}") ?: "{}"
        return try {
            val root = JSONObject(raw)
            root.optJSONObject(operationId)
        } catch (_: Exception) {
            null
        }
    }

    @Synchronized
    fun rememberMarkerOperation(context: Context, operationId: String, response: JSONObject) {
        val raw = prefs(context).getString(KEY_MARKER_OPS, "{}") ?: "{}"
        val root = try {
            JSONObject(raw)
        } catch (_: Exception) {
            JSONObject()
        }
        // 幂等日志只保留最近 100 条，避免无限膨胀。
        if (root.length() >= 100) {
            val keys = root.keys()
            while (keys.hasNext()) {
                root.remove(keys.next())
                if (root.length() < 80) break
            }
        }
        root.put(operationId, response)
        prefs(context).edit().putString(KEY_MARKER_OPS, root.toString()).apply()
    }

    @Synchronized
    fun wasAsked(context: Context, module: String): Boolean =
        prefs(context).getBoolean(KEY_ASKED_PREFIX + module, false)

    @Synchronized
    fun markAsked(context: Context, module: String) {
        prefs(context).edit().putBoolean(KEY_ASKED_PREFIX + module, true).apply()
    }
}
