package com.oiboard.app.notification

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * 系统重启、应用覆盖安装、系统时间/时区变更后的轻量定时器恢复接收器。
 * 严格使用 goAsync() + Dispatchers.IO 读写本地缓存并重排 AlarmManager，不触碰主线程磁盘。
 */
class NotificationBootReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action !in SUPPORTED_ACTIONS) return

        val pendingResult = goAsync() ?: return
        val appContext = context.applicationContext

        try {
            CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
                try {
                    withTimeoutOrNull(RESTORE_TIMEOUT_MS) {
                        NotificationSyncCoordinator.restoreSchedulesFromCache(appContext)
                    }
                } catch (_: Throwable) {
                    // 静默兜底，防止系统广播期间发生未捕获异常
                } finally {
                    finishPendingResultSafely(pendingResult)
                }
            }
        } catch (_: Throwable) {
            finishPendingResultSafely(pendingResult)
        }
    }

    private fun finishPendingResultSafely(pendingResult: PendingResult) {
        try {
            pendingResult.finish()
        } catch (_: Throwable) {
        }
    }

    companion object {
        private const val RESTORE_TIMEOUT_MS = 8_000L

        private val SUPPORTED_ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED
        )
    }
}
