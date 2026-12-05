package com.dsh.dshchat

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.location.Address
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.io.IOException
import java.util.Locale

/** location.*（GPS/网络定位）。 */
internal object DeviceLocationTools {

    fun precise(activity: Activity, ctx: ToolInvocation) = locate(activity, ctx, precise = true)

    fun current(activity: Activity, ctx: ToolInvocation) = locate(activity, ctx, precise = false)

    private fun locate(activity: Activity, ctx: ToolInvocation, precise: Boolean) {
        val fine = activity.hasPermission(Manifest.permission.ACCESS_FINE_LOCATION)
        val coarse = activity.hasPermission(Manifest.permission.ACCESS_COARSE_LOCATION)
        if (precise && !fine) {
            throw failure(DeviceToolErrorCode.PERMISSION_DENIED, "精确位置需要 ACCESS_FINE_LOCATION")
        }
        if (!precise && !fine && !coarse) {
            throw failure(DeviceToolErrorCode.PERMISSION_DENIED, "位置权限未授予")
        }
        val manager = activity.getSystemService(LocationManager::class.java)
            ?: throw failure(DeviceToolErrorCode.UNSUPPORTED, "设备没有 LocationManager")
        val maxAgeSeconds = ctx.args.int("maxAgeSeconds")

        ctx.ui { start(activity, ctx, manager, precise, maxAgeSeconds) }
    }

    private fun start(
        activity: Activity,
        ctx: ToolInvocation,
        manager: LocationManager,
        precise: Boolean,
        maxAgeSeconds: Int?,
    ) {
        val candidates = if (precise) {
            arrayOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
        } else {
            arrayOf(LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER, LocationManager.PASSIVE_PROVIDER)
        }
        val enabled = candidates.filter { providerEnabled(manager, it) }
        var best: Location? = null
        for (provider in enabled) {
            val last = lastKnown(manager, provider)
            if (last != null && (best == null || last.time > best.time)) best = last
        }
        if (best != null && fresh(best, precise, maxAgeSeconds)) {
            ctx.success(toResult(best, precise))
            return
        }
        if (enabled.isEmpty()) {
            if (best != null) {
                ctx.success(toResult(best, precise))
            } else {
                throw failure(DeviceToolErrorCode.UNAVAILABLE, "定位服务未开启或没有可用 provider")
            }
            return
        }

        var completed = false
        val handler = Handler(Looper.getMainLooper())
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (completed) return
                completed = true
                try {
                    manager.removeUpdates(this)
                } catch (_: Exception) {
                }
                handler.removeCallbacksAndMessages(null)
                ctx.success(toResult(location, precise))
            }

            override fun onProviderEnabled(provider: String) = Unit

            override fun onProviderDisabled(provider: String) = Unit

            @Deprecated("Android 29+ 不再回调")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
        }

        try {
            manager.requestSingleUpdate(enabled.first(), listener, Looper.getMainLooper())
        } catch (e: Exception) {
            if (best != null) {
                ctx.success(toResult(best, precise))
            } else {
                throw failure(DeviceToolErrorCode.UNAVAILABLE, e.message ?: "无法请求定位")
            }
            return
        }
        handler.postDelayed({
            if (completed) return@postDelayed
            completed = true
            try {
                manager.removeUpdates(listener)
            } catch (_: Exception) {
            }
            if (best != null) {
                ctx.success(toResult(best, precise))
            } else {
                ctx.failure(DeviceToolErrorCode.TIMEOUT, "定位超时（7s）")
            }
        }, 7000)
    }

    private fun providerEnabled(manager: LocationManager, provider: String): Boolean =
        try {
            manager.isProviderEnabled(provider)
        } catch (_: Exception) {
            false
        }

    private fun lastKnown(manager: LocationManager, provider: String): Location? =
        try {
            manager.getLastKnownLocation(provider)
        } catch (_: SecurityException) {
            null
        } catch (_: Exception) {
            null
        }

    private fun fresh(location: Location, precise: Boolean, maxAgeSeconds: Int?): Boolean {
        val age = System.currentTimeMillis() - location.time
        val limit = maxAgeSeconds?.times(1000L) ?: if (precise) 120_000L else 600_000L
        return age in 0..limit
    }

    private fun toResult(location: Location, precise: Boolean): Map<String, Any?> {
        val accuracy = if (location.hasAccuracy()) location.accuracy.toDouble() else 0.0
        val (latitude, longitude, reportedAccuracy) = if (precise) {
            Triple(location.latitude, location.longitude, accuracy)
        } else {
            Triple(
                round(location.latitude, 3),
                round(location.longitude, 3),
                maxOf(accuracy, 1500.0),
            )
        }
        val sampledAt = if (location.time > 0) location.time else System.currentTimeMillis()
        return linkedMapOf(
            "latitude" to latitude,
            "longitude" to longitude,
            "precision" to if (precise) "precise" else "coarse",
            "horizontalAccuracyMeters" to reportedAccuracy,
            "sampledAt" to DeviceToolTime.formatIsoDate(sampledAt, "UTC"),
        )
    }

    private fun round(value: Double, digits: Int): Double {
        val factor = Math.pow(10.0, digits.toDouble())
        return Math.round(value * factor) / factor
    }
}

/** maps.*（Geocoder + geo: intent）。 */
internal object DeviceMapsTools {

    fun search(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val query = args.requireString("query", 200)
            val limit = (args.int("limit") ?: 20).coerceIn(1, 20)
            val radius = (args.int("radiusMeters") ?: 5000).coerceIn(100, 100000)
            val latitude = args.double("latitude")
            val longitude = args.double("longitude")
            if ((latitude == null) != (longitude == null)) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "latitude/longitude 必须同时提供")
            }
            val geocoder = geocoder(activity)

            val results = if (latitude != null && longitude != null) {
                val nearby = geocoder.getFromLocation(latitude, longitude, minOf(limit * 3, 50)).orEmpty()
                val filtered = nearby.filter { address ->
                    distanceMeters(latitude, longitude, address) <= radius && matches(address, query)
                }
                if (filtered.isEmpty()) {
                    geocoder.getFromLocationName(query, limit).orEmpty()
                } else {
                    filtered.take(limit)
                }
            } else {
                geocoder.getFromLocationName(query, limit).orEmpty()
            }

            ctx.success(
                linkedMapOf(
                    "items" to results.take(limit).map(::toItem),
                    "truncated" to (results.size >= limit),
                    "source" to "android-geocoder",
                ),
            )
        }
    }

    fun geocode(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val query = args.requireString("address", 200)
            val limit = (args.int("limit") ?: 5).coerceIn(1, 5)
            val results = geocoder(activity).getFromLocationName(query, limit).orEmpty()
            ctx.success(
                linkedMapOf(
                    "items" to results.take(limit).map(::toItem),
                    "truncated" to (results.size >= limit),
                    "source" to "android-geocoder",
                ),
            )
        }
    }

    fun reverseGeocode(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val (latitude, longitude) = args.requireCoordinatePair()
            val results = geocoder(activity).getFromLocation(latitude, longitude, 5).orEmpty()
            ctx.success(
                linkedMapOf(
                    "items" to results.take(5).map(::toItem),
                    "truncated" to (results.size >= 5),
                    "source" to "android-geocoder",
                ),
            )
        }
    }

    fun directions(activity: Activity, ctx: ToolInvocation) {
        // 桥的校验要求 source=apple-maps；Android 没有可离线调用的等价路径规划。
        ctx.failure(
            DeviceToolErrorCode.UNSUPPORTED,
            "Android 端不提供点到点路径规划（桥要求 source=apple-maps）",
        )
    }

    fun open(activity: Activity, ctx: ToolInvocation) {
        val args = ctx.args
        val (latitude, longitude) = args.requireCoordinatePair()
        val name = (args.optionalString("name") ?: "地图位置").take(200)
        val mode = args.optionalString("mode") ?: "show"
        if (mode !in setOf("show", "directions")) {
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "mode 只支持 show/directions")
        }
        val transport = args.optionalString("transport")
        if (mode == "directions" && transport !in setOf("driving", "walking", "transit")) {
            throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "directions 需要 transport")
        }

        val label = name.replace(Regex("[(),]"), " ").trim().ifEmpty { "地图位置" }
        val geoUri = Uri.parse("geo:$latitude,$longitude").buildUpon()
            .appendQueryParameter("q", "$latitude,$longitude($label)")
            .build()
        val opened = if (mode == "directions") {
            startFirst(
                activity,
                listOf(
                    Intent(Intent.ACTION_VIEW, Uri.parse("google.navigation:q=$latitude,$longitude")),
                    Intent(Intent.ACTION_VIEW, geoUri),
                ),
            )
        } else {
            startFirst(activity, listOf(Intent(Intent.ACTION_VIEW, geoUri)))
        }
        if (!opened) {
            throw failure(DeviceToolErrorCode.UNSUPPORTED, "设备上没有可处理地图链接的应用")
        }

        val result = linkedMapOf<String, Any?>(
            "status" to "ready",
            "latitude" to latitude,
            "longitude" to longitude,
            "name" to name,
            "mode" to mode,
        )
        if (mode == "directions") result["transport"] = transport
        ctx.success(result)
    }

    private fun geocoder(activity: Activity): Geocoder {
        if (!Geocoder.isPresent()) {
            throw failure(DeviceToolErrorCode.UNSUPPORTED, "设备没有可用的 Geocoder 服务")
        }
        return Geocoder(activity, Locale.getDefault())
    }

    private fun startFirst(activity: Activity, intents: List<Intent>): Boolean {
        for (intent in intents) {
            try {
                activity.startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
                // 试下一个
            } catch (_: SecurityException) {
                // 试下一个
            }
        }
        return false
    }

    private fun matches(address: Address, query: String): Boolean {
        val needle = query.trim()
        if (needle.isEmpty()) return true
        val haystacks = buildList {
            add(address.featureName)
            add(address.thoroughfare)
            add(address.locality)
            add(address.subAdminArea)
            add(address.adminArea)
            for (i in 0..address.maxAddressLineIndex) add(address.getAddressLine(i))
        }
        return haystacks.any { it != null && it.contains(needle, ignoreCase = true) }
    }

    private fun distanceMeters(lat: Double, lon: Double, address: Address): Float {
        val out = FloatArray(1)
        Location.distanceBetween(lat, lon, address.latitude, address.longitude, out)
        return out[0]
    }

    private fun toItem(address: Address): Map<String, Any?> {
        val name = listOfNotNull(
            address.featureName,
            address.thoroughfare,
            address.locality,
            address.subAdminArea,
            address.adminArea,
        ).firstOrNull { it.isNotBlank() } ?: "未知地点"
        val full = (0..address.maxAddressLineIndex)
            .mapNotNull { address.getAddressLine(it) }
            .joinToString(", ")
            .ifBlank { name }
        return linkedMapOf(
            "name" to DeviceToolTime.truncate(name, 200),
            "latitude" to address.latitude,
            "longitude" to address.longitude,
            "address" to DeviceToolTime.truncate(full, 400),
        )
    }
}
