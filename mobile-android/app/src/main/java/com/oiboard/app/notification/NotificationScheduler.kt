package com.oiboard.app.notification

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import com.oiboard.app.data.model.NotificationContestDto
import java.time.Instant
import java.time.ZoneId
import java.util.Locale

object NotificationScheduler {

    const val ACTION_MISTAKE_MORNING = "com.oiboard.app.notification.ACTION_MISTAKE_MORNING"
    const val ACTION_MISTAKE_AFTERNOON = "com.oiboard.app.notification.ACTION_MISTAKE_AFTERNOON"
    const val ACTION_MISTAKE_EVENING = "com.oiboard.app.notification.ACTION_MISTAKE_EVENING"
    const val ACTION_CONTEST_CHECK = "com.oiboard.app.notification.ACTION_CONTEST_CHECK"

    private const val REQ_MISTAKE_MORNING = 101
    private const val REQ_MISTAKE_AFTERNOON = 102
    private const val REQ_MISTAKE_EVENING = 103
    private const val REQ_CONTEST_NEXT = 201

    private const val RECEIVER_CLASS_NAME = "com.oiboard.app.notification.NotificationAlarmReceiver"

    private const val DAILY_MIN_LEAD_MILLIS = 15_000L
    private const val IMMEDIATE_CONTEST_CHECK_DELAY_MILLIS = 5_000L
    const val SIX_HOURS_MILLIS = 6L * 3600L * 1000L

    fun canScheduleExactAlarms(context: Context): Boolean {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            alarmManager.canScheduleExactAlarms()
        } else {
            true
        }
    }

    fun rescheduleAll(
        context: Context,
        config: NotificationConfig,
        cachedContests: List<NotificationContestDto>,
        notifiedIds: Set<String>,
        nowMillis: Long = System.currentTimeMillis()
    ) {
        rescheduleAllInternal(
            context = context,
            config = config,
            cachedContests = cachedContests,
            notifiedIds = notifiedIds,
            nowMillis = nowMillis,
            allowImmediateContestCheck = true
        )
    }

    internal fun rescheduleAllInternal(
        context: Context,
        config: NotificationConfig,
        cachedContests: List<NotificationContestDto>,
        notifiedIds: Set<String>,
        nowMillis: Long = System.currentTimeMillis(),
        allowImmediateContestCheck: Boolean = true
    ) {
        val appContext = context.applicationContext
        if (!config.masterEnabled || !NotificationHelper.hasNotificationPermission(appContext)) {
            cancelAll(appContext)
            return
        }

        val alarmManager = appContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val anyMistakeContentEnabled = config.mistakeDueTodayEnabled || config.mistakeThreeDaysEnabled
        val scheduledMistakeTriggers = mutableListOf<Long>()

        scheduleOrCancelDailySlot(
            context = appContext,
            alarmManager = alarmManager,
            enabled = anyMistakeContentEnabled && config.morningEnabled,
            hour = config.morningHour,
            minute = config.morningMinute,
            requestCode = REQ_MISTAKE_MORNING,
            action = ACTION_MISTAKE_MORNING,
            nowMillis = nowMillis,
            outTriggers = scheduledMistakeTriggers
        )

        scheduleOrCancelDailySlot(
            context = appContext,
            alarmManager = alarmManager,
            enabled = anyMistakeContentEnabled && config.afternoonEnabled,
            hour = config.afternoonHour,
            minute = config.afternoonMinute,
            requestCode = REQ_MISTAKE_AFTERNOON,
            action = ACTION_MISTAKE_AFTERNOON,
            nowMillis = nowMillis,
            outTriggers = scheduledMistakeTriggers
        )

        scheduleOrCancelDailySlot(
            context = appContext,
            alarmManager = alarmManager,
            enabled = anyMistakeContentEnabled && config.eveningEnabled,
            hour = config.eveningHour,
            minute = config.eveningMinute,
            requestCode = REQ_MISTAKE_EVENING,
            action = ACTION_MISTAKE_EVENING,
            nowMillis = nowMillis,
            outTriggers = scheduledMistakeTriggers
        )

        scheduleOrCancelContestCheck(
            context = appContext,
            alarmManager = alarmManager,
            config = config,
            cachedContests = cachedContests,
            notifiedIds = notifiedIds,
            scheduledMistakeTriggers = scheduledMistakeTriggers,
            nowMillis = nowMillis,
            allowImmediateContestCheck = allowImmediateContestCheck
        )
    }

    fun cancelAll(context: Context) {
        val appContext = context.applicationContext
        val alarmManager = appContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        cancelAlarm(appContext, alarmManager, REQ_MISTAKE_MORNING, ACTION_MISTAKE_MORNING)
        cancelAlarm(appContext, alarmManager, REQ_MISTAKE_AFTERNOON, ACTION_MISTAKE_AFTERNOON)
        cancelAlarm(appContext, alarmManager, REQ_MISTAKE_EVENING, ACTION_MISTAKE_EVENING)
        cancelAlarm(appContext, alarmManager, REQ_CONTEST_NEXT, ACTION_CONTEST_CHECK)
    }

    private fun scheduleOrCancelDailySlot(
        context: Context,
        alarmManager: AlarmManager,
        enabled: Boolean,
        hour: Int,
        minute: Int,
        requestCode: Int,
        action: String,
        nowMillis: Long,
        outTriggers: MutableList<Long>
    ) {
        if (!enabled) {
            cancelAlarm(context, alarmManager, requestCode, action)
            return
        }
        val triggerAtMillis = computeNextDailyTriggerMillis(
            hour = hour,
            minute = minute,
            nowMillis = nowMillis
        )
        val pendingIntent = buildAlarmPendingIntent(context, requestCode, action, create = true) ?: return
        scheduleExactIdle(alarmManager, triggerAtMillis, pendingIntent)
        outTriggers.add(triggerAtMillis)
    }

    private fun scheduleOrCancelContestCheck(
        context: Context,
        alarmManager: AlarmManager,
        config: NotificationConfig,
        cachedContests: List<NotificationContestDto>,
        notifiedIds: Set<String>,
        scheduledMistakeTriggers: List<Long>,
        nowMillis: Long,
        allowImmediateContestCheck: Boolean
    ) {
        val selectedPlatforms = config.contestPlatforms
            .map { it.trim().lowercase(Locale.ROOT) }
            .filter { it.isNotEmpty() }
            .toSet()

        if (!config.contestEnabled ||
            selectedPlatforms.isEmpty() ||
            !NotificationHelper.hasNotificationPermission(context)
        ) {
            cancelAlarm(context, alarmManager, REQ_CONTEST_NEXT, ACTION_CONTEST_CHECK)
            return
        }

        val nextContest = cachedContests
            .asSequence()
            .filter { contest ->
                val id = contest.id.trim()
                val platform = contest.platform.trim().lowercase(Locale.ROOT)
                val platformMatched = "all" in selectedPlatforms || platform in selectedPlatforms
                val startMs = contest.start_timestamp * 1000L
                val leadTrigger = startMs - SIX_HOURS_MILLIS
                id.isNotEmpty() &&
                    id !in notifiedIds &&
                    startMs > nowMillis &&
                    platformMatched &&
                    (allowImmediateContestCheck || leadTrigger > nowMillis)
            }
            .minByOrNull { it.start_timestamp }

        val hasDailyTriggerWithin6h = scheduledMistakeTriggers.any {
            it <= nowMillis + SIX_HOURS_MILLIS
        }

        val triggerAtMillis: Long? = if (nextContest != null) {
            val startMs = nextContest.start_timestamp * 1000L
            val leadTrigger = startMs - SIX_HOURS_MILLIS
            when {
                leadTrigger <= nowMillis -> {
                    // 已进入 6 小时提醒窗口但尚未通知，立即触发一次检查并弹出提醒
                    nowMillis + IMMEDIATE_CONTEST_CHECK_DELAY_MILLIS
                }
                leadTrigger - nowMillis > SIX_HOURS_MILLIS && !hasDailyTriggerWithin6h -> {
                    // 距下次开赛提醒超过 6 小时且期间无每日错题顺带刷新，先约 6 小时后静默拉取校准
                    minOf(leadTrigger, nowMillis + SIX_HOURS_MILLIS)
                }
                else -> leadTrigger
            }
        } else {
            if (!hasDailyTriggerWithin6h) {
                // 无本地未来比赛且接下来 6 小时内无每日错题排期：安排 6 小时后静默刷新，防止漏掉新发布比赛
                nowMillis + SIX_HOURS_MILLIS
            } else {
                // 6 小时内已有每日错题触发会顺带刷新比赛缓存，无需重复唤醒
                null
            }
        }

        if (triggerAtMillis == null) {
            cancelAlarm(context, alarmManager, REQ_CONTEST_NEXT, ACTION_CONTEST_CHECK)
            return
        }

        val pendingIntent = buildAlarmPendingIntent(
            context = context,
            requestCode = REQ_CONTEST_NEXT,
            action = ACTION_CONTEST_CHECK,
            create = true
        ) ?: return
        scheduleExactIdle(alarmManager, triggerAtMillis, pendingIntent)
    }

    internal fun computeNextDailyTriggerMillis(
        hour: Int,
        minute: Int,
        nowMillis: Long,
        zoneId: ZoneId = ZoneId.systemDefault()
    ): Long {
        val safeHour = hour.coerceIn(0, 23)
        val safeMinute = minute.coerceIn(0, 59)
        val nowZdt = Instant.ofEpochMilli(nowMillis).atZone(zoneId)
        var target = nowZdt
            .withHour(safeHour)
            .withMinute(safeMinute)
            .withSecond(0)
            .withNano(0)
        if (target.toInstant().toEpochMilli() <= nowMillis + DAILY_MIN_LEAD_MILLIS) {
            target = target.plusDays(1)
        }
        return target.toInstant().toEpochMilli()
    }

    private fun scheduleExactIdle(
        alarmManager: AlarmManager,
        triggerAtMillis: Long,
        pendingIntent: PendingIntent
    ) {
        // 严禁调用 setAlarmClock()，避免出现系统闹钟图标或干扰系统时钟
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !alarmManager.canScheduleExactAlarms()) {
                alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
            } else {
                alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
            }
        } catch (_: SecurityException) {
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
        }
    }

    private fun cancelAlarm(
        context: Context,
        alarmManager: AlarmManager,
        requestCode: Int,
        action: String
    ) {
        val pendingIntent = buildAlarmPendingIntent(context, requestCode, action, create = false)
        if (pendingIntent != null) {
            alarmManager.cancel(pendingIntent)
            pendingIntent.cancel()
        }
    }

    private fun buildAlarmPendingIntent(
        context: Context,
        requestCode: Int,
        action: String,
        create: Boolean
    ): PendingIntent? {
        val appContext = context.applicationContext
        val intent = Intent(action).setClassName(appContext, RECEIVER_CLASS_NAME)
        val flags = if (create) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        }
        return PendingIntent.getBroadcast(appContext, requestCode, intent, flags)
    }
}
