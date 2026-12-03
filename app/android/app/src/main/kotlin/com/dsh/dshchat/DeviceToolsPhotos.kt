package com.dsh.dshchat

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Base64
import java.io.ByteArrayOutputStream
import kotlin.math.max
import kotlin.math.sqrt

/**
 * photos.select：系统照片选择器选一张，压到 768px 内、JPEG ≤64KB 后回传。
 *
 * FlutterActivity 继承 android.app.Activity，不能 registerForActivityResult；
 * 这里用等价的 startActivityForResult：API 33+ 用系统 Photo Picker
 * （MediaStore.ACTION_PICK_IMAGES，无需存储权限），低版本用
 * ACTION_OPEN_DOCUMENT（SAF，同样无需权限）。
 */
internal class DevicePhotoPicker(private val activity: Activity) {

    private var pending: ToolInvocation? = null

    fun request(ctx: ToolInvocation) {
        if (pending != null) {
            ctx.failure(DeviceToolErrorCode.CONFLICT, "已有一次选图正在进行")
            return
        }
        pending = ctx
        val intent = pickerIntent()
        try {
            activity.startActivityForResult(intent, REQUEST_CODE)
        } catch (_: ActivityNotFoundException) {
            pending = null
            ctx.failure(DeviceToolErrorCode.UNSUPPORTED, "设备上没有可用的照片选择器")
        }
    }

    /** 返回 true 表示这个 resultCode 属于本 picker。 */
    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val ctx = pending ?: return true
        pending = null
        val uri = data?.data ?: data?.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
        if (resultCode != Activity.RESULT_OK || uri == null) {
            ctx.failure(DeviceToolErrorCode.CANCELLED, "用户取消选图")
            return true
        }
        ctx.io {
            ctx.success(buildResult(uri))
        }
        return true
    }

    fun dispose() {
        pending?.failure(DeviceToolErrorCode.CANCELLED, "选图页面已关闭")
        pending = null
    }

    private fun pickerIntent(): Intent {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val picker = Intent(MediaStore.ACTION_PICK_IMAGES).apply { type = "image/*" }
            if (picker.resolveActivity(activity.packageManager) != null) return picker
        }
        val open = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
        }
        if (open.resolveActivity(activity.packageManager) != null) return open
        return Intent(Intent.ACTION_GET_CONTENT).apply { type = "image/*" }
    }

    private fun buildResult(uri: Uri): Map<String, Any?> {
        val resolver = activity.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw failure(DeviceToolErrorCode.UNSUPPORTED, "无法读取所选图片")
        }

        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= MAX_SIDE) {
            sample *= 2
        }
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        val decoded = resolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, options)
        } ?: throw failure(DeviceToolErrorCode.UNSUPPORTED, "无法解码所选图片")

        var bitmap = scaleToFit(decoded)
        if (bitmap !== decoded) decoded.recycle()
        try {
            var bytes = compress(bitmap)
            while (bytes.size > MAX_BYTES && bitmap.width > 32 && bitmap.height > 32) {
                val factor = sqrt(MAX_BYTES.toDouble() / bytes.size).coerceIn(0.5, 0.9)
                val next = Bitmap.createScaledBitmap(
                    bitmap,
                    max(1, (bitmap.width * factor).toInt()),
                    max(1, (bitmap.height * factor).toInt()),
                    true,
                )
                if (next !== bitmap) bitmap.recycle()
                bitmap = next
                bytes = compress(bitmap)
            }
            if (bytes.size > MAX_BYTES) {
                throw failure(DeviceToolErrorCode.UNSUPPORTED, "图片压缩后仍超过 64KB")
            }
            return linkedMapOf(
                "images" to listOf(
                    linkedMapOf<String, Any?>(
                        "mediaType" to "image/jpeg",
                        "width" to bitmap.width,
                        "height" to bitmap.height,
                        "data" to Base64.encodeToString(bytes, Base64.NO_WRAP),
                    ),
                ),
            )
        } finally {
            bitmap.recycle()
        }
    }

    private fun scaleToFit(source: Bitmap): Bitmap {
        val longest = max(source.width, source.height)
        if (longest <= MAX_SIDE) return source
        val ratio = MAX_SIDE.toFloat() / longest
        return Bitmap.createScaledBitmap(
            source,
            max(1, (source.width * ratio).toInt()),
            max(1, (source.height * ratio).toInt()),
            true,
        )
    }

    private fun compress(bitmap: Bitmap): ByteArray = ByteArrayOutputStream().use { out ->
        if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)) {
            throw failure(DeviceToolErrorCode.UNSUPPORTED, "JPEG 压缩失败")
        }
        out.toByteArray()
    }

    companion object {
        const val REQUEST_CODE = 4310
        private const val MAX_SIDE = 768
        private const val MAX_BYTES = 65536
    }
}
