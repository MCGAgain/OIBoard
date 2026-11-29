package com.oiboard.app.notification

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.oiboard.app.MainActivity
import com.oiboard.app.R
import com.oiboard.app.data.model.NotificationContestDto
import com.oiboard.app.data.model.NotificationMistakesSummaryDto
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

object NotificationHelper {

    const val EXTRA_OPEN_TAB = "extra_open_tab"
    const val TAB_CONTESTS = "contests"
    const val TAB_MISTAKES = "mistakes"

    const val CHANNEL_CONTEST_6H = "oiboard_contest_6h"
    const val CHANNEL_MISTAKES_DAILY = "oiboard_mistakes_daily"

    const val GROUP_MISTAKES = "oiboard_mistakes_group"

    const val NOTIFY_ID_MISTAKES_TODAY = 2001
    const val NOTIFY_ID_MISTAKES_THREE_DAYS = 2002
    private const val CONTEST_NOTIFY_ID_MIN = 3000

    private const val REQ_OPEN_CONTESTS = 4001
    private const val REQ_OPEN_MISTAKES = 4002
    private const val ACTION_OPEN_CONTESTS = "com.oiboard.app.notification.OPEN_CONTESTS"
    private const val ACTION_OPEN_MISTAKES = "com.oiboard.app.notification.OPEN_MISTAKES"

    private val TIME_FORMATTER: DateTimeFormatter =
        DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA)
    private val DATE_TIME_FORMATTER: DateTimeFormatter =
        DateTimeFormatter.ofPattern("MM-dd HH:mm", Locale.CHINA)

    fun hasNotificationPermission(context: Context): Boolean {
        val runtimeGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        return runtimeGranted && NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val notificationManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val contestChannel = NotificationChannel(
            CHANNEL_CONTEST_6H,
            "比赛开赛提醒",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "在比赛开赛前 6 小时发送高优先级开赛提醒"
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            enableLights(true)
            enableVibration(true)
            setSound(soundUri, audioAttributes)
            setShowBadge(true)
        }

        val mistakesChannel = NotificationChannel(
            CHANNEL_MISTAKES_DAILY,
            "每日错题提醒",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "每日定时提醒今日到期与未来 3 天待复习错题"
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            enableLights(true)
            enableVibration(true)
            setSound(soundUri, audioAttributes)
            setShowBadge(true)
        }

        notificationManager.createNotificationChannels(listOf(contestChannel, mistakesChannel))
    }

    fun showContestNotification(
        context: Context,
        contest: NotificationContestDto,
        nowEpochSec: Long
    ) {
        ensureChannels(context)

        val remainingSec = (contest.start_timestamp - nowEpochSec).coerceAtLeast(0L)
        val title = "比赛提醒 · ${formatRemainingTitleSuffix(remainingSec)}"
        val platformLabel = formatPlatformName(contest.platform)
        val contestName = contest.name.trim().ifEmpty { "近期编程比赛" }
        val startFormatted = formatContestStartTime(contest, nowEpochSec)
        val body = "[$platformLabel] $contestName\n开赛时间：$startFormatted"

        val raw = contest.id.hashCode() and 0x7FFFFFFF
        val notificationId = if (raw < CONTEST_NOTIFY_ID_MIN) raw + CONTEST_NOTIFY_ID_MIN else raw
        val contentIntent = buildOpenTabPendingIntent(
            context = context,
            tab = TAB_CONTESTS,
            action = ACTION_OPEN_CONTESTS,
            requestCode = REQ_OPEN_CONTESTS
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_CONTEST_6H)
            .setSmallIcon(R.drawable.ic_stat_oiboard)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .setBigContentTitle(title)
                    .bigText(body)
            )
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_EVENT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            .setContentIntent(contentIntent)
            .build()

        postNotification(context, notificationId, notification)
    }

    fun showMistakeNotifications(
        context: Context,
        slotLabel: String,
        mistakes: NotificationMistakesSummaryDto,
        showDueToday: Boolean,
        showThreeDays: Boolean
    ) {
        if (!showDueToday && !showThreeDays) return
        ensureChannels(context)

        val contentIntent = buildOpenTabPendingIntent(
            context = context,
            tab = TAB_MISTAKES,
            action = ACTION_OPEN_MISTAKES,
            requestCode = REQ_OPEN_MISTAKES
        )
        val nowMs = System.currentTimeMillis()

        if (showDueToday) {
            val dueToday = mistakes.due_today.coerceAtLeast(0)
            val cleanSlot = slotLabel.trim()
            val title = if (cleanSlot.isEmpty()) {
                "今日到期错题提醒"
            } else {
                "今日到期错题提醒（$cleanSlot）"
            }
            val body = if (dueToday == 0) {
                "今日到期错题已全部清零"
            } else {
                "今日还有 $dueToday 道到期错题未完成复习"
            }

            val notification = NotificationCompat.Builder(context, CHANNEL_MISTAKES_DAILY)
                .setSmallIcon(R.drawable.ic_stat_oiboard)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(
                    NotificationCompat.BigTextStyle()
                        .setBigContentTitle(title)
                        .bigText(body)
                )
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setGroup(GROUP_MISTAKES)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_ALL)
                .setAutoCancel(true)
                .setWhen(nowMs)
                .setShowWhen(true)
                .setContentIntent(contentIntent)
                .build()

            postNotification(context, NOTIFY_ID_MISTAKES_TODAY, notification)
        }

        if (showThreeDays) {
            val nextThreeDays = mistakes.due_next_3_days.coerceAtLeast(0)
            val withinThreeDays = mistakes.due_within_3_days.coerceAtLeast(0)
            val title = "未来 3 天错题安排"
            val body = if (nextThreeDays == 0 && withinThreeDays == 0) {
                "未来 3 天内暂无待复习错题"
            } else {
                "未来 3 天内还将到期 $nextThreeDays 道错题（含今日共 $withinThreeDays 道）"
            }

            val notification = NotificationCompat.Builder(context, CHANNEL_MISTAKES_DAILY)
                .setSmallIcon(R.drawable.ic_stat_oiboard)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(
                    NotificationCompat.BigTextStyle()
                        .setBigContentTitle(title)
                        .bigText(body)
                )
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setGroup(GROUP_MISTAKES)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_ALL)
                .setAutoCancel(true)
                .setWhen(nowMs)
                .setShowWhen(true)
                .setContentIntent(contentIntent)
                .build()

            postNotification(context, NOTIFY_ID_MISTAKES_THREE_DAYS, notification)
        }
    }

    private fun postNotification(
        context: Context,
        notificationId: Int,
        notification: Notification
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) {
            return
        }
        manager.notify(notificationId, notification)
    }

    private fun buildOpenTabPendingIntent(
        context: Context,
        tab: String,
        action: String,
        requestCode: Int
    ): PendingIntent {
        val intent = Intent(context.applicationContext, MainActivity::class.java).apply {
            this.action = action
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_OPEN_TAB, tab)
        }
        return PendingIntent.getActivity(
            context.applicationContext,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun formatRemainingTitleSuffix(remainingSec: Long): String {
        if (remainingSec <= 0L) return "即将开赛"
        val totalMinutes = (remainingSec + 30L) / 60L
        if (totalMinutes <= 0L) return "还有不到 1 分钟开赛"

        val totalHours = totalMinutes / 60L
        val minutes = totalMinutes % 60L
        return when {
            totalHours >= 24L -> {
                val days = totalHours / 24L
                val remHours = totalHours % 24L
                if (remHours > 0L) {
                    "还有 $days 天 $remHours 小时开赛"
                } else {
                    "还有 $days 天开赛"
                }
            }
            totalHours > 0L && minutes > 0L -> "还有 $totalHours 小时 $minutes 分钟开赛"
            totalHours > 0L -> "还有 $totalHours 小时开赛"
            else -> "还有 $minutes 分钟开赛"
        }
    }

    private fun formatContestStartTime(
        contest: NotificationContestDto,
        nowEpochSec: Long
    ): String {
        if (contest.start_timestamp <= 0L) {
            return contest.start_time.trim().ifEmpty { "即将开始" }
        }
        val zoneId = ZoneId.systemDefault()
        val nowDate = Instant.ofEpochSecond(nowEpochSec).atZone(zoneId).toLocalDate()
        val startZdt = Instant.ofEpochSecond(contest.start_timestamp).atZone(zoneId)
        val startDate = startZdt.toLocalDate()
        val timePart = startZdt.format(TIME_FORMATTER)
        return when (startDate) {
            nowDate -> "今天 $timePart"
            nowDate.plusDays(1) -> "明天 $timePart"
            else -> startZdt.format(DATE_TIME_FORMATTER)
        }
    }

    private fun formatPlatformName(platform: String): String {
        return when (platform.trim().lowercase(Locale.ROOT)) {
            "codeforces", "cf" -> "Codeforces"
            "atcoder" -> "AtCoder"
            "luogu" -> "洛谷"
            "acwing" -> "AcWing"
            "leetcode" -> "LeetCode"
            else -> platform.trim().ifEmpty { "比赛" }
        }
    }
}
