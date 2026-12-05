package com.dsh.dshchat

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentUris
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.view.KeyEvent

/**
 * music.*：MediaStore 曲库查询 + 系统播放器 handoff。
 *
 * Android 没有系统级「音乐资料库」抽象，也没有可供第三方读取的播放队列；
 * 因此：
 * - library/search 读 MediaStore（真实现，需音频读取权限）；
 * - play/play-library/pause 只能把请求交给系统播放器（handoff-requested，
 *   不保证真的开始播放）；
 * - seek 无跨播放器可移植接口 → unsupported；
 * - catalog-search（Apple Music 目录）→ unsupported。
 */
internal object DeviceMusicTools {
    private const val SOURCE_STORE = "android-media-store"
    private const val SOURCE_SESSION = "android-media-session"

    fun library(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val args = ctx.args
            val kind = args.optionalString("kind") ?: "songs"
            if (kind != "songs") {
                throw failure(DeviceToolErrorCode.UNSUPPORTED, "Android 仅支持 kind=songs")
            }
            val offset = (args.int("offset") ?: 0).coerceIn(0, 10000)
            val limit = (args.int("limit") ?: 20).coerceIn(1, 50)
            val query = args.optionalString("query")
            val page = queryTracks(activity, query, offset, limit, forLibrary = true)

            val hasMore = offset + page.items.size < page.total
            val pagingLimitReached = hasMore && offset + page.items.size > 10000
            val result = linkedMapOf<String, Any?>(
                "items" to page.items,
                "kind" to "songs",
                "offset" to offset,
                "limit" to limit,
                "hasMore" to hasMore,
                "nextOffset" to if (hasMore && !pagingLimitReached) offset + page.items.size else null,
                "pagingLimitReached" to pagingLimitReached,
                "source" to SOURCE_STORE,
                "scope" to "device-shared-audio",
                "downloadedOnly" to true,
                "status" to if (page.items.isEmpty()) "empty-in-requested-scope" else "ok",
            )
            ctx.success(result)
        }
    }

    fun search(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val query = ctx.args.requireString("query", 100)
            val page = queryTracks(activity, query, 0, 20, forLibrary = false)
            ctx.success(
                linkedMapOf(
                    "collectedAt" to DeviceToolTime.formatIsoDate(System.currentTimeMillis(), "UTC"),
                    "timeZone" to java.util.TimeZone.getDefault().id,
                    "truncated" to (page.total > page.items.size),
                    "source" to SOURCE_STORE,
                    "availability" to "available",
                    "items" to page.items,
                ),
            )
        }
    }

    fun state(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val manager = activity.getSystemService(AudioManager::class.java)
            val playing = manager?.isMusicActive == true
            ctx.success(
                linkedMapOf(
                    "playbackState" to if (playing) 3 else 1,
                    "source" to SOURCE_SESSION,
                ),
            )
        }
    }

    fun play(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val raw = ctx.args.optionalString("itemId")
            val mediaId = raw?.let {
                if (!Regex("^\\d{1,20}$").matches(it)) {
                    throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "itemId 必须是 MediaStore 数字 id")
                }
                it.toLongOrNull()
            }
            handoffPlay(activity, ctx, "music.play", mediaId)
        }
    }

    fun playLibrary(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val kind = ctx.args.optionalString("kind") ?: "songs"
            if (kind != "songs") {
                throw failure(DeviceToolErrorCode.UNSUPPORTED, "Android 仅支持 kind=songs")
            }
            val itemId = ctx.args.requireString("itemId", 208)
            val prefix = "library:android:songs:"
            if (!itemId.startsWith(prefix)) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "itemId 不是 Android 曲库 id")
            }
            val digits = itemId.removePrefix(prefix)
            if (!Regex("^[1-9][0-9]{0,18}$").matches(digits)) {
                throw failure(DeviceToolErrorCode.BAD_ARGUMENTS, "itemId 不是 Android 曲库 id")
            }
            handoffPlay(activity, ctx, "music.play-library", digits.toLongOrNull())
        }
    }

    fun pause(activity: Activity, ctx: ToolInvocation) {
        ctx.io {
            val manager = activity.getSystemService(AudioManager::class.java)
                ?: throw failure(DeviceToolErrorCode.UNSUPPORTED, "设备没有 AudioManager")
            try {
                manager.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PAUSE))
                manager.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PAUSE))
            } catch (e: Exception) {
                throw failure(DeviceToolErrorCode.UNAVAILABLE, e.message ?: "无法派发媒体键")
            }
            ctx.success(
                linkedMapOf(
                    "playbackState" to 1,
                    "requested" to "music.pause",
                    "source" to SOURCE_SESSION,
                    "status" to "handoff-requested",
                ),
            )
        }
    }

    fun seek(activity: Activity, ctx: ToolInvocation) {
        ctx.failure(
            DeviceToolErrorCode.UNSUPPORTED,
            "Android 没有跨播放器可移植的 seek 控制；只能通过系统播放器界面调整",
        )
    }

    fun catalogSearch(activity: Activity, ctx: ToolInvocation) {
        ctx.failure(
            DeviceToolErrorCode.UNSUPPORTED,
            "Android 端未接入 Apple Music 目录（music.catalog-search 要求 source=apple-music-catalog）",
        )
    }

    private fun handoffPlay(
        activity: Activity,
        ctx: ToolInvocation,
        tool: String,
        mediaId: Long?,
    ) {
        if (mediaId != null && !activity.hasPermission(audioPermission())) {
            throw failure(DeviceToolErrorCode.PERMISSION_DENIED, "读取本地音乐需要音频读取权限")
        }
        val opened = mediaId?.let { id ->
            val uri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
            startFirst(activity, listOf(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "audio/*")))
        } ?: false
        val launched = opened ||
            startFirst(activity, listOf(Intent(MediaStore.INTENT_ACTION_MUSIC_PLAYER))) ||
            startFirst(
                activity,
                listOf(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_MUSIC)),
            )
        if (!launched) {
            throw failure(DeviceToolErrorCode.UNSUPPORTED, "设备上没有可打开的音乐播放器")
        }
        ctx.success(
            linkedMapOf(
                "playbackState" to 1,
                "requested" to tool,
                "source" to SOURCE_SESSION,
                "status" to "handoff-requested",
            ),
        )
    }

    private fun startFirst(activity: Activity, intents: List<Intent>): Boolean {
        for (intent in intents) {
            try {
                activity.startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
            } catch (_: SecurityException) {
            }
        }
        return false
    }

    private data class TrackPage(val items: List<Map<String, Any?>>, val total: Int)

    private fun queryTracks(
        activity: Activity,
        query: String?,
        offset: Int,
        limit: Int,
        forLibrary: Boolean,
    ): TrackPage {
        if (!activity.hasPermission(audioPermission())) {
            throw failure(DeviceToolErrorCode.PERMISSION_DENIED, "读取本地音乐需要音频读取权限")
        }
        val projection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.ALBUM_ID,
        )
        val clauses = mutableListOf("${MediaStore.Audio.Media.IS_MUSIC} != 0")
        val selectionArgs = mutableListOf<String>()
        if (!query.isNullOrBlank()) {
            clauses.add(
                "(${MediaStore.Audio.Media.TITLE} LIKE ? OR " +
                    "${MediaStore.Audio.Media.ARTIST} LIKE ? OR " +
                    "${MediaStore.Audio.Media.ALBUM} LIKE ?)",
            )
            repeat(3) { selectionArgs.add("%$query%") }
        }
        val cursor = activity.contentResolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            projection,
            clauses.joinToString(" AND "),
            selectionArgs.toTypedArray(),
            "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC",
        ) ?: throw failure(DeviceToolErrorCode.UNAVAILABLE, "MediaStore 查询失败")

        cursor.use {
            val total = cursor.count
            val start = offset.coerceIn(0, total)
            val take = minOf(limit, total - start)
            val items = ArrayList<Map<String, Any?>>(take)
            if (take > 0 && cursor.moveToPosition(start)) {
                do {
                    val mediaId = cursor.getLong(0)
                    val title = clean(cursor.getString(1)) ?: "未知曲目"
                    val artist = clean(cursor.getString(2)) ?: "未知艺术家"
                    val album = clean(cursor.getString(3))
                    val durationMs = cursor.getLong(4)
                    val albumId = cursor.getLong(5)
                    val item = linkedMapOf<String, Any?>(
                        "id" to if (forLibrary) libraryItemId(mediaId) else mediaId.toString(),
                        "title" to DeviceToolTime.truncate(title, 500),
                        "artist" to DeviceToolTime.truncate(artist, 500),
                    )
                    if (album != null) item["album"] = DeviceToolTime.truncate(album, 500)
                    if (albumId > 0) {
                        item["artworkURL"] = "content://media/external/audio/albumart/$albumId"
                    }
                    if (durationMs > 0) {
                        item["durationSeconds"] = (durationMs / 1000.0).coerceIn(0.0, 86400.0)
                    }
                    items.add(item)
                } while (items.size < take && cursor.moveToNext())
            }
            return TrackPage(items, total)
        }
    }

    private fun libraryItemId(mediaId: Long): String = "library:android:songs:$mediaId"

    private fun clean(value: String?): String? {
        val trimmed = value?.trim() ?: return null
        if (trimmed.isEmpty() || trimmed == "<unknown>") return null
        return trimmed
    }

    private fun audioPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
}
