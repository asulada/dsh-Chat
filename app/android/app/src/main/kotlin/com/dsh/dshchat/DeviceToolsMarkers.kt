package com.dsh.dshchat

import android.app.Activity
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * maps.markers.*：应用内命名地点。
 *
 * 这套标记是桥侧 Whaleness 语义的宿主存储，不是苹果地图收藏；Android 端
 * 用 SharedPreferences 持久化，卸载即丢失，跨设备不同步（受限实现）。
 * operationId 幂等：同一 operationId 重复调用返回第一次的结果（replayed=true）。
 */
internal object DeviceMarkerTools {
    private const val SOURCE = "whaleness-host-markers"

    fun list(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val query = args.optionalString("query")
            val offset = (args.int("offset") ?: 0).coerceIn(0, 2_147_483_647)
            val limit = (args.int("limit") ?: 20).coerceIn(1, 20)
            val filtered = DeviceToolStore.markers(activity)
                .filter { marker ->
                    query.isNullOrBlank() ||
                        marker.name.contains(query, ignoreCase = true) ||
                        marker.address.contains(query, ignoreCase = true) ||
                        marker.notes.contains(query, ignoreCase = true)
                }
                .sortedByDescending { it.updatedAt }
            val total = filtered.size
            val page = if (offset >= total) {
                emptyList()
            } else {
                filtered.subList(offset, minOf(offset + limit, total))
            }
            val hasMore = offset + page.size < total
            ctx.success(
                linkedMapOf(
                    "items" to page.map { it.toResultMap() },
                    "total" to total,
                    "offset" to offset,
                    "limit" to limit,
                    "hasMore" to hasMore,
                    "nextOffset" to if (hasMore) offset + page.size else null,
                    "source" to SOURCE,
                ),
            )
        }
    }

    fun create(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val operationId = args.requireUuid("operationId")
            replay(activity, operationId)?.let {
                ctx.success(it)
                return@io
            }

            val now = System.currentTimeMillis()
            val (latitude, longitude) = args.requireCoordinatePair()
            val marker = LocalMarker(
                id = UUID.randomUUID().toString(),
                name = args.requireString("name", 200),
                latitude = latitude,
                longitude = longitude,
                address = optionalText(args, "address", 400) ?: "",
                notes = optionalText(args, "notes", 1000) ?: "",
                revision = 1,
                createdAt = now,
                updatedAt = now,
            )
            DeviceToolStore.saveMarkers(activity, DeviceToolStore.markers(activity).apply { add(marker) })
            respond(activity, ctx, marker, operationId, "created")
        }
    }

    fun update(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val operationId = args.requireUuid("operationId")
            replay(activity, operationId)?.let {
                ctx.success(it)
                return@io
            }
            val markerId = args.requireUuid("markerId")
            val markers = DeviceToolStore.markers(activity)
            val index = markers.indexOfFirst { it.id == markerId }
            if (index < 0) {
                throw failure(DeviceToolErrorCode.NOT_FOUND, "标记不存在：$markerId")
            }
            val current = markers[index]
            val expectedRevision = args.int("expectedRevision")
            if (expectedRevision != null && expectedRevision != current.revision) {
                throw failure(DeviceToolErrorCode.CONFLICT, "revision 已变化，请重新读取后再改")
            }

            val name = if (args.raw("name") != null) args.requireString("name", 200) else current.name
            val hasLat = args.raw("latitude") != null
            val hasLon = args.raw("longitude") != null
            if (hasLat != hasLon) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "latitude/longitude 必须同时提供")
            }
            val coordinates = if (hasLat) args.requireCoordinatePair() else current.latitude to current.longitude
            val address = optionalText(args, "address", 400) ?: current.address
            val notes = optionalText(args, "notes", 1000) ?: current.notes
            val updated = current.copy(
                name = name,
                latitude = coordinates.first,
                longitude = coordinates.second,
                address = address,
                notes = notes,
                revision = current.revision + 1,
                updatedAt = System.currentTimeMillis(),
            )
            markers[index] = updated
            DeviceToolStore.saveMarkers(activity, markers)
            respond(activity, ctx, updated, operationId, "updated")
        }
    }

    fun delete(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val operationId = args.requireUuid("operationId")
            replay(activity, operationId)?.let {
                ctx.success(it)
                return@io
            }
            val markerId = args.requireUuid("markerId")
            val markers = DeviceToolStore.markers(activity)
            val index = markers.indexOfFirst { it.id == markerId }
            var existed = false
            if (index >= 0) {
                val expectedRevision = args.int("expectedRevision")
                if (expectedRevision != null && expectedRevision != markers[index].revision) {
                    throw failure(DeviceToolErrorCode.CONFLICT, "revision 已变化，请重新读取后再删")
                }
                markers.removeAt(index)
                DeviceToolStore.saveMarkers(activity, markers)
                existed = true
            }
            val response = linkedMapOf<String, Any?>(
                "markerId" to markerId,
                "operationId" to operationId,
                "status" to "deleted",
                "existed" to existed,
                "replayed" to false,
                "source" to SOURCE,
            )
            DeviceToolStore.rememberMarkerOperation(activity, operationId, JSONObject(response as Map<*, *>))
            ctx.success(response)
        }
    }

    private fun respond(
        activity: Activity,
        ctx: ToolInvocation,
        marker: LocalMarker,
        operationId: String,
        status: String,
    ) {
        val response = linkedMapOf<String, Any?>(
            "marker" to marker.toResultMap(),
            "operationId" to operationId,
            "status" to status,
            "replayed" to false,
            "source" to SOURCE,
        )
        DeviceToolStore.rememberMarkerOperation(activity, operationId, JSONObject(response as Map<*, *>))
        ctx.success(response)
    }

    private fun replay(activity: Activity, operationId: String): Map<String, Any?>? {
        val stored = DeviceToolStore.markerOperation(activity, operationId) ?: return null
        val map = jsonToAny(stored) as? MutableMap<String, Any?> ?: return null
        map["replayed"] = true
        return map
    }

    private fun optionalText(args: ToolArguments, key: String, max: Int): String? {
        val raw = args.raw(key) ?: return null
        if (raw !is String) {
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "$key 必须是字符串")
        }
        return DeviceToolTime.truncate(raw, max)
    }

    private fun jsonToAny(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONObject -> {
            val map = LinkedHashMap<String, Any?>()
            val keys = value.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                map[key] = jsonToAny(value.opt(key))
            }
            map
        }
        is JSONArray -> (0 until value.length()).map { jsonToAny(value.opt(it)) }
        else -> value
    }
}
