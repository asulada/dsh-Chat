package com.dsh.dshchat

import android.app.Activity
import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import java.io.File

/**
 * 文件打开 / 分享：字节写进应用缓存，再用 FileProvider 授权给系统查看器
 * 或分享面板。全程不需要存储权限，也不把文件暴露到公共目录。
 *
 * 从 MainActivity 拆出来（宪法 §7 单文件 ≤ 500 行），行为与原 openFile
 * 分支一致：文件名只保留最后一段并做字符白名单，避免路径穿越。
 */
object PlatformFile {
    private fun cached(
        context: Context,
        dirName: String,
        name: String,
        bytes: ByteArray,
    ): File {
        val dir = File(context.cacheDir, dirName)
        dir.mkdirs()
        val safe = name.substringAfterLast('/')
            .replace(Regex("[^A-Za-z0-9._\\-\\u4e00-\\u9fa5]"), "_")
        val file = File(dir, safe)
        file.writeBytes(bytes)
        return file
    }

    private fun uriFor(context: Context, file: File) =
        FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)

    /**
     * 失败原因写进 App 自己的 dsh.log（2026-12-04）。
     *
     * 原生异常原先被 `catch → false` 吞掉：设置页只能显示「分享没打开」，
     * 真机上又没有 logcat（vivo/ColorOS 都会滤），等于什么都查不到。
     * 实测踩过：`share/` 没登记进 file_paths.xml，`getUriForFile` 抛
     * 「Failed to find configured root」，分享永远回 false 而无人知道为什么。
     */
    private fun noteFailure(context: Context, what: String, e: Exception) {
        try {
            val stamp = java.text.SimpleDateFormat("HH:mm:ss.SSS", java.util.Locale.US)
                .format(java.util.Date())
            File(context.filesDir, "dsh.log").appendText(
                "$stamp native $what failed: ${e.javaClass.simpleName} ${e.message}\n",
            )
        } catch (_: Exception) {
            // 日志绝不影响业务。
        }
    }

    /** 系统「打开方式」。没有可处理的应用返回 false。 */
    fun open(
        activity: Activity,
        name: String,
        mime: String?,
        bytes: ByteArray,
    ): Boolean {
        return try {
            val uri = uriFor(activity, cached(activity, "open", name, bytes))
            val view = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(
                    uri,
                    mime?.takeIf { it.isNotBlank() } ?: "application/octet-stream",
                )
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            }
            val hasTarget = view.resolveActivity(activity.packageManager) != null
            if (hasTarget) activity.startActivity(view)
            hasTarget
        } catch (e: Exception) {
            noteFailure(activity, "open", e)
            false
        }
    }

    /**
     * 拉起系统安装器装一个已下载到本机的 APK（2026-12-02）。
     *
     * 下载已由 Dart 侧带代理完成（bridge/apk_download.dart 落在应用
     * cacheDir/update/），这里只把文件拷进 cacheDir/install/ 再经
     * FileProvider 交给安装器：
     * - 不写公共目录，所以不需要任何存储权限；
     * - 「安装未知应用」授权由系统安装器向用户索取，App 不代劳；
     * - 拷一份而不是直接共享原文件，是为了让 FileProvider 只暴露
     *   install/ 这一个子目录（见 res/xml/file_paths.xml）。
     */
    fun installApk(activity: Activity, path: String): Boolean {
        return try {
            val source = File(path)
            if (!source.isFile || source.length() <= 0L) return false
            val target = cached(activity, "install", "update.apk", source.readBytes())
            val uri = uriFor(activity, target)
            val install = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            }
            activity.startActivity(install)
            true
        } catch (e: Exception) {
            noteFailure(activity, "install", e)
            false
        }
    }

    /**
     * 大文件下载通道（2026-12-31）：文件已由 Dart 侧分块落在
     * `cacheDir/downloads/`（见 bridge/large_file_download.dart），这里只校验
     * 路径仍在那个目录里，再经 FileProvider 交给系统查看器 / 分享面板 ——
     * 几百 MB 的字节不再搬过平台通道（会被读进内存）。
     */
    private fun deliveredInDownloads(activity: Activity, path: String): File? {
        return try {
            val root = File(activity.cacheDir, "downloads").canonicalFile
            val file = File(path).canonicalFile
            val inside = file.path.startsWith(root.path + File.separator)
            if (!inside || !file.isFile || file.length() <= 0L) null else file
        } catch (_: Exception) {
            null
        }
    }

    /** 打开 `cacheDir/downloads/` 里已落盘的文件；目录外 / 空文件返回 false。 */
    fun openPath(activity: Activity, path: String, mime: String?): Boolean {
        return try {
            val file = deliveredInDownloads(activity, path) ?: return false
            val uri = uriFor(activity, file)
            val view = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(
                    uri,
                    mime?.takeIf { it.isNotBlank() } ?: "application/octet-stream",
                )
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            }
            val hasTarget = view.resolveActivity(activity.packageManager) != null
            if (hasTarget) activity.startActivity(view)
            hasTarget
        } catch (e: Exception) {
            noteFailure(activity, "openPath", e)
            false
        }
    }

    /** 分享 `cacheDir/downloads/` 里已落盘的文件；目录外 / 空文件返回 false。 */
    fun sharePath(activity: Activity, path: String, mime: String?): Boolean {
        return try {
            val file = deliveredInDownloads(activity, path) ?: return false
            val uri = uriFor(activity, file)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = mime?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(send, "分享文件")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(chooser)
            true
        } catch (e: Exception) {
            noteFailure(activity, "sharePath", e)
            false
        }
    }

    /** 系统分享面板，接收方拿到文件本体。 */
    fun share(
        activity: Activity,
        name: String,
        mime: String?,
        bytes: ByteArray,
    ): Boolean {
        return try {
            val uri = uriFor(activity, cached(activity, "share", name, bytes))
            val send = Intent(Intent.ACTION_SEND).apply {
                type = mime?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(send, "分享文件")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(chooser)
            true
        } catch (e: Exception) {
            noteFailure(activity, "share", e)
            false
        }
    }
}
