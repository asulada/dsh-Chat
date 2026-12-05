package com.dsh.dshchat

import org.json.JSONObject
import java.util.TimeZone

/**
 * 本地存储的数据模型：提醒 / 闹钟 / 地图标记。
 *
 * Android 没有系统级「提醒事项」与可查询的闹钟表，这些只能在应用内用
 * SharedPreferences 持久化 + AlarmManager 触发，属于**受限实现**。
 */
internal data class LocalReminder(
    val id: String,
    val title: String,
    val dueAt: Long?,
    val timeZone: String,
    val notes: String,
    val priority: Int,
    val notify: Boolean,
    val createdAt: Long,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("title", title)
        put("dueAt", dueAt ?: JSONObject.NULL)
        put("timeZone", timeZone)
        put("notes", notes)
        put("priority", priority)
        put("notify", notify)
        put("createdAt", createdAt)
    }

    companion object {
        fun fromJson(json: JSONObject?): LocalReminder? {
            if (json == null) return null
            val id = json.optString("id", "")
            val title = json.optString("title", "")
            if (id.isBlank() || title.isBlank()) return null
            return LocalReminder(
                id = id,
                title = title,
                dueAt = if (json.isNull("dueAt")) null else json.optLong("dueAt", 0L),
                timeZone = json.optString("timeZone", TimeZone.getDefault().id),
                notes = json.optString("notes", ""),
                priority = json.optInt("priority", 0),
                notify = json.optBoolean("notify", false),
                createdAt = json.optLong("createdAt", System.currentTimeMillis()),
            )
        }
    }
}

internal data class LocalAlarm(
    val id: String,
    val title: String,
    val fireAt: Long,
    val timeZone: String,
    val state: String,
    val createdAt: Long,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("title", title)
        put("fireAt", fireAt)
        put("timeZone", timeZone)
        put("state", state)
        put("createdAt", createdAt)
    }

    companion object {
        fun fromJson(json: JSONObject?): LocalAlarm? {
            if (json == null) return null
            val id = json.optString("id", "")
            val title = json.optString("title", "")
            if (id.isBlank() || title.isBlank()) return null
            return LocalAlarm(
                id = id,
                title = title,
                fireAt = json.optLong("fireAt", 0L),
                timeZone = json.optString("timeZone", TimeZone.getDefault().id),
                state = json.optString("state", "scheduled"),
                createdAt = json.optLong("createdAt", System.currentTimeMillis()),
            )
        }
    }
}

internal data class LocalMarker(
    val id: String,
    val name: String,
    val latitude: Double,
    val longitude: Double,
    val address: String,
    val notes: String,
    val revision: Int,
    val createdAt: Long,
    val updatedAt: Long,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("name", name)
        put("latitude", latitude)
        put("longitude", longitude)
        put("address", address)
        put("notes", notes)
        put("revision", revision)
        put("createdAt", createdAt)
        put("updatedAt", updatedAt)
    }

    fun toResultMap(): Map<String, Any?> = linkedMapOf(
        "id" to id,
        "name" to name,
        "latitude" to latitude,
        "longitude" to longitude,
        "address" to address,
        "notes" to notes,
        "revision" to revision,
        "createdAt" to DeviceToolTime.formatIsoDate(createdAt, "UTC"),
        "updatedAt" to DeviceToolTime.formatIsoDate(updatedAt, "UTC"),
    )

    companion object {
        fun fromJson(json: JSONObject?): LocalMarker? {
            if (json == null) return null
            val id = json.optString("id", "")
            val name = json.optString("name", "")
            if (id.isBlank() || name.isBlank()) return null
            return LocalMarker(
                id = id,
                name = name,
                latitude = json.optDouble("latitude", 0.0),
                longitude = json.optDouble("longitude", 0.0),
                address = json.optString("address", ""),
                notes = json.optString("notes", ""),
                revision = json.optInt("revision", 1),
                createdAt = json.optLong("createdAt", 0L),
                updatedAt = json.optLong("updatedAt", 0L),
            )
        }
    }
}
