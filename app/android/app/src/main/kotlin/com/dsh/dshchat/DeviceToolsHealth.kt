package com.dsh.dshchat

import android.app.Activity

/**
 * health.daily-summary：Android 没有统一健康库。
 *
 * 系统没有 HealthKit 的等价物；可选路径是 Health Connect（`androidx.health.connect`），
 * 但需要额外依赖、用户逐项授权与 Play 服务，本仓按「能不加依赖就不加」暂不接入。
 * 因此明确返回 unsupported，而不是伪造 0 值。
 */
internal object DeviceHealthTools {
    fun summary(activity: Activity, ctx: ToolInvocation) {
        ctx.failure(
            DeviceToolErrorCode.UNSUPPORTED,
            "Android 无统一健康库，本机未接入 Health Connect（需额外 SDK 与用户授权）",
        )
    }
}
