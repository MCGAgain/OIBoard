package com.oiboard.app.notification

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.PowerManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * 极致轻量的定时广播接收器：
 * - 无后台常驻 Service，仅在 AlarmManager 唤醒瞬间通过 goAsync() + Dispatchers.IO 执行摘要拉取与通知投递
 * - 持有最长 10 秒 PARTIAL_WAKE_LOCK（协程超时 9 秒），finally 必然释放 WakeLock 并结束 PendingResult
 * - 不在主线程读取 SharedPreferences 或访问网络，完全兼容 StrictMode
 */
class NotificationAlarmReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action !in SUPPORTED_ACTIONS) return

        val pendingResult = goAsync() ?: return
        val appContext = context.applicationContext
        val powerManager = appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val wakeLock = try {
            powerManager?.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                WAKE_LOCK_TAG
            )?.apply {
                setReferenceCounted(false)
                acquire(WAKELOCK_TIMEOUT_MS)
            }
        } catch (_: Throwable) {
            null
        }

        try {
            CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
                try {
                    withTimeoutOrNull(EXECUTION_TIMEOUT_MS) {
                        NotificationSyncCoordinator.handleAlarmAction(appContext, action)
                    }
                } catch (_: Throwable) {
                    // 静默兜底，防止异常导致广播进程崩溃
                } finally {
                    releaseWakeLockSafely(wakeLock)
                    finishPendingResultSafely(pendingResult)
                }
            }
        } catch (_: Throwable) {
            releaseWakeLockSafely(wakeLock)
            finishPendingResultSafely(pendingResult)
        }
    }

    private fun releaseWakeLockSafely(wakeLock: PowerManager.WakeLock?) {
        if (wakeLock == null) return
        try {
            if (wakeLock.isHeld) {
                wakeLock.release()
            }
        } catch (_: Throwable) {
        }
    }

    private fun finishPendingResultSafely(pendingResult: PendingResult) {
        try {
            pendingResult.finish()
        } catch (_: Throwable) {
        }
    }

    companion object {
        private const val WAKE_LOCK_TAG = "OIBoard:NotificationAlarmWakeLock"
        private const val WAKELOCK_TIMEOUT_MS = 10_000L
        private const val EXECUTION_TIMEOUT_MS = 9_000L

        private val SUPPORTED_ACTIONS = setOf(
            NotificationScheduler.ACTION_MISTAKE_MORNING,
            NotificationScheduler.ACTION_MISTAKE_AFTERNOON,
            NotificationScheduler.ACTION_MISTAKE_EVENING,
            NotificationScheduler.ACTION_CONTEST_CHECK
        )
    }
}
