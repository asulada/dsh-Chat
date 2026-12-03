package com.dsh.dshchat

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.ArrayDeque
import java.util.HashMap
import java.util.LinkedHashMap
import java.util.concurrent.Executors

/**
 * dshchat/device_tools 的 Android 原生实现。
 *
 * 方法：
 * - describe() → {platform, modules}
 * - invoke({invocationId, tool, arguments, timeoutMs}) → true（结果走 events）
 * - cancel({invocationId}) → bool
 * - requestPermission({module}) → bool（同步等 Activity 回调）
 * 事件（EventChannel）：
 * - {type:result, invocationId, status:success, result}
 * - {type:result, invocationId, status:failure, errorCode, message}
 * - {type:permission, module, state}
 *
 * 结果全部异步投递，任何异常都转成 failure 事件，不向通道外抛。
 */
class DeviceToolsChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newFixedThreadPool(2)
    private val pending = HashMap<String, ToolInvocation>()
    private val timeouts = HashMap<String, Runnable>()
    private val buffer = ArrayDeque<Map<String, Any?>>()
    private val photoPicker = DevicePhotoPicker(activity)

    private var sink: EventChannel.EventSink? = null
    private var disposed = false
    private var permissionResult: MethodChannel.Result? = null
    private var permissionModule: String? = null

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "describe" -> {
                try {
                    result.success(describe())
                } catch (t: Throwable) {
                    result.error(DeviceToolErrorCode.INTERNAL, t.message ?: "describe 失败", null)
                }
            }
            "invoke" -> handleInvoke(call, result)
            "cancel" -> handleCancel(call, result)
            "requestPermission" -> handleRequestPermission(call, result)
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        val callback = permissionResult ?: return true
        permissionResult = null
        val module = permissionModule ?: return true
        permissionModule = null
        val granted = when (module) {
            "calendar" -> permissionGranted(permissions, grantResults, Manifest.permission.READ_CALENDAR) &&
                permissionGranted(permissions, grantResults, Manifest.permission.WRITE_CALENDAR)
            "location" -> permissionGranted(permissions, grantResults, Manifest.permission.ACCESS_COARSE_LOCATION) ||
                permissionGranted(permissions, grantResults, Manifest.permission.ACCESS_FINE_LOCATION)
            "music" -> grantResults.isNotEmpty() && grantResults.all {
                it == PackageManager.PERMISSION_GRANTED
            }
            else -> false
        }
        callback.success(granted)
        emit(permissionEvent(module, if (granted) "granted" else "denied"))
        return true
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean =
        photoPicker.handleActivityResult(requestCode, resultCode, data)

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        android.util.Log.i("DSHTools", "onListen sink=" + (events != null))
        sink = events
        while (buffer.isNotEmpty()) {
            events?.success(buffer.removeFirst())
        }
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun dispose() {
        disposed = true
        photoPicker.dispose()
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        main.removeCallbacksAndMessages(null)
        val snapshot = pending.values.toList()
        pending.clear()
        timeouts.clear()
        snapshot.forEach { it.cancel() }
        permissionResult?.success(false)
        permissionResult = null
        permissionModule = null
        sink = null
        io.shutdownNow()
    }

    private fun handleInvoke(call: MethodCall, result: MethodChannel.Result) {
        val raw = call.arguments as? Map<*, *>
        val invocationId = raw?.get("invocationId") as? String
        val tool = raw?.get("tool") as? String
        if (invocationId.isNullOrBlank() || invocationId.length > 128) {
            result.error(DeviceToolErrorCode.BAD_ARGUMENTS, "invocationId 缺失", null)
            return
        }
        if (tool.isNullOrBlank() || tool.length > 64) {
            result.error(DeviceToolErrorCode.BAD_ARGUMENTS, "tool 缺失", null)
            return
        }
        if (pending.containsKey(invocationId)) {
            result.error(DeviceToolErrorCode.CONFLICT, "invocationId 已在执行", null)
            return
        }

        val values = LinkedHashMap<String, Any?>()
        (raw["arguments"] as? Map<*, *>)?.forEach { (key, value) ->
            if (key is String && key.length <= 64) values[key] = value
        }
        val timeoutMs = (raw["timeoutMs"] as? Number)?.toLong()?.coerceIn(1000L, 120000L)
            ?: 120000L
        val ctx = ToolInvocation(
            invocationId = invocationId,
            tool = tool,
            args = ToolArguments(values),
            deliverEvent = ::emit,
            onFinished = ::finished,
            executor = io,
            main = main,
        )
        pending[invocationId] = ctx
        val timeout = Runnable {
            ctx.failure(DeviceToolErrorCode.TIMEOUT, "工具执行超时（${timeoutMs}ms）")
        }
        timeouts[invocationId] = timeout
        main.postDelayed(timeout, timeoutMs)
        result.success(true)

        try {
            dispatch(ctx)
        } catch (t: Throwable) {
            ctx.failureFrom(t)
        }
    }

    private fun handleCancel(call: MethodCall, result: MethodChannel.Result) {
        val invocationId = (call.arguments as? Map<*, *>)?.get("invocationId") as? String
        if (invocationId.isNullOrBlank()) {
            result.error(DeviceToolErrorCode.BAD_ARGUMENTS, "invocationId 缺失", null)
            return
        }
        val ctx = pending[invocationId]
        result.success(ctx?.cancel() ?: false)
    }

    private fun handleRequestPermission(call: MethodCall, result: MethodChannel.Result) {
        val module = (call.arguments as? Map<*, *>)?.get("module") as? String
        if (module == null) {
            result.error(DeviceToolErrorCode.BAD_ARGUMENTS, "module 缺失", null)
            return
        }
        val permissions = permissionsFor(module)
        if (permissions == null) {
            // health / 未知模块没有可申请的运行时权限。
            result.success(false)
            return
        }
        if (permissions.isEmpty() || permissions.all { activity.hasPermission(it) }) {
            result.success(true)
            return
        }
        if (permissionResult != null) {
            result.success(false)
            return
        }
        permissionResult = result
        permissionModule = module
        DeviceToolStore.markAsked(activity, module)
        try {
            ActivityCompat.requestPermissions(activity, permissions, PERMISSION_REQUEST_CODE)
        } catch (e: Exception) {
            permissionResult = null
            permissionModule = null
            result.success(false)
        }
    }

    private fun dispatch(ctx: ToolInvocation) {
        when (ctx.tool) {
            "calendar.create" -> DeviceCalendarTools.create(activity, ctx)
            "calendar.busy" -> DeviceCalendarTools.busy(activity, ctx)
            "reminders.create" -> DeviceReminderTools.create(activity, ctx)
            "reminders.list" -> DeviceReminderTools.list(activity, ctx)
            "location.precise" -> DeviceLocationTools.precise(activity, ctx)
            "location.current" -> DeviceLocationTools.current(activity, ctx)
            "photos.select" -> photoPicker.request(ctx)
            "music.catalog-search" -> DeviceMusicTools.catalogSearch(activity, ctx)
            "music.library" -> DeviceMusicTools.library(activity, ctx)
            "music.play-library" -> DeviceMusicTools.playLibrary(activity, ctx)
            "music.search" -> DeviceMusicTools.search(activity, ctx)
            "music.state" -> DeviceMusicTools.state(activity, ctx)
            "music.play" -> DeviceMusicTools.play(activity, ctx)
            "music.pause" -> DeviceMusicTools.pause(activity, ctx)
            "music.seek" -> DeviceMusicTools.seek(activity, ctx)
            "health.daily-summary" -> DeviceHealthTools.summary(activity, ctx)
            "alarms.open-create" -> DeviceAlarmTools.openCreate(activity, ctx)
            "alarms.create" -> DeviceAlarmTools.create(activity, ctx)
            "alarms.list" -> DeviceAlarmTools.list(activity, ctx)
            "alarms.cancel" -> DeviceAlarmTools.cancel(activity, ctx)
            "maps.search" -> DeviceMapsTools.search(activity, ctx)
            "maps.geocode" -> DeviceMapsTools.geocode(activity, ctx)
            "maps.reverse-geocode" -> DeviceMapsTools.reverseGeocode(activity, ctx)
            "maps.directions" -> DeviceMapsTools.directions(activity, ctx)
            "maps.open" -> DeviceMapsTools.open(activity, ctx)
            "maps.markers.create" -> DeviceMarkerTools.create(activity, ctx)
            "maps.markers.list" -> DeviceMarkerTools.list(activity, ctx)
            "maps.markers.update" -> DeviceMarkerTools.update(activity, ctx)
            "maps.markers.delete" -> DeviceMarkerTools.delete(activity, ctx)
            else -> ctx.failure(DeviceToolErrorCode.UNSUPPORTED, "未知设备工具：${ctx.tool}")
        }
    }

    private fun describe(): Map<String, Any?> = linkedMapOf(
        "platform" to "android",
        "modules" to linkedMapOf(
            "calendar" to moduleRow(true, CALENDAR_TOOLS, permissionState("calendar")),
            "reminders" to moduleRow(true, REMINDER_TOOLS, permissionState("reminders")),
            "location" to moduleRow(true, LOCATION_TOOLS, permissionState("location")),
            "photos" to moduleRow(true, PHOTO_TOOLS, permissionState("photos")),
            "music" to moduleRow(true, MUSIC_TOOLS, permissionState("music")),
            "health" to moduleRow(false, emptyList(), "unsupported"),
            "alarms" to moduleRow(true, ALARM_TOOLS, permissionState("alarms")),
        ),
    )

    private fun moduleRow(
        available: Boolean,
        tools: List<String>,
        permission: String,
    ): Map<String, Any?> = linkedMapOf(
        "available" to available,
        "tools" to tools,
        "permission" to permission,
    )

    private fun permissionState(module: String): String = when (module) {
        "health" -> "unsupported"
        "photos", "reminders", "alarms" -> "granted"
        "calendar" -> if (
            activity.hasPermission(Manifest.permission.READ_CALENDAR) &&
            activity.hasPermission(Manifest.permission.WRITE_CALENDAR)
        ) {
            "granted"
        } else {
            askedOr(module)
        }
        "location" -> if (
            activity.hasPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ||
            activity.hasPermission(Manifest.permission.ACCESS_FINE_LOCATION)
        ) {
            "granted"
        } else {
            askedOr(module)
        }
        "music" -> if (activity.hasPermission(audioPermission())) "granted" else askedOr(module)
        else -> "unsupported"
    }

    private fun askedOr(module: String): String =
        if (DeviceToolStore.wasAsked(activity, module)) "denied" else "not_determined"

    private fun permissionsFor(module: String): Array<String>? = when (module) {
        "calendar" -> arrayOf(
            Manifest.permission.READ_CALENDAR,
            Manifest.permission.WRITE_CALENDAR,
        )
        "location" -> arrayOf(
            Manifest.permission.ACCESS_COARSE_LOCATION,
            Manifest.permission.ACCESS_FINE_LOCATION,
        )
        "music" -> arrayOf(audioPermission())
        "photos", "reminders", "alarms" -> emptyArray()
        else -> null
    }

    private fun audioPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private fun permissionGranted(
        permissions: Array<out String>,
        grantResults: IntArray,
        permission: String,
    ): Boolean {
        val index = permissions.indexOf(permission)
        return index >= 0 && index < grantResults.size &&
            grantResults[index] == PackageManager.PERMISSION_GRANTED
    }

    private fun permissionEvent(module: String, state: String): Map<String, Any?> =
        linkedMapOf(
            "type" to "permission",
            "module" to module,
            // Dart 侧读 `permission`；通道契约文字写的是 `state`，两个都带，避免任一侧落空。
            "permission" to state,
            "state" to state,
        )

    private fun emit(event: Map<String, Any?>) {
        android.util.Log.i(
            "DSHTools",
            "emit type=" + event["type"] + " id=" + event["invocationId"] +
                " sink=" + (sink != null) + " disposed=" + disposed,
        )
        if (disposed) return
        main.post {
            if (disposed) return@post
            val current = sink
            if (current != null) {
                try {
                    current.success(event)
                } catch (_: Exception) {
                    // Flutter 侧 detach 时忽略。
                }
            } else {
                if (buffer.size >= 64) buffer.removeFirst()
                buffer.addLast(event)
            }
        }
    }

    private fun finished(invocationId: String) {
        main.post {
            pending.remove(invocationId)
            timeouts.remove(invocationId)?.let(main::removeCallbacks)
        }
    }

    companion object {
        const val METHOD_CHANNEL = "dshchat/device_tools"
        const val EVENT_CHANNEL = "dshchat/device_tools/events"
        const val PERMISSION_REQUEST_CODE = 4311

        private val CALENDAR_TOOLS = listOf("calendar.create", "calendar.busy")
        private val REMINDER_TOOLS = listOf("reminders.create", "reminders.list")
        private val LOCATION_TOOLS = listOf(
            "location.current",
            "location.precise",
            "maps.search",
            "maps.geocode",
            "maps.reverse-geocode",
            "maps.open",
            "maps.markers.create",
            "maps.markers.list",
            "maps.markers.update",
            "maps.markers.delete",
        )
        private val PHOTO_TOOLS = listOf("photos.select")
        private val MUSIC_TOOLS = listOf(
            "music.library",
            "music.search",
            "music.state",
            "music.play",
            "music.play-library",
            "music.pause",
        )
        private val ALARM_TOOLS = listOf(
            "alarms.open-create",
            "alarms.create",
            "alarms.list",
            "alarms.cancel",
        )
    }
}
