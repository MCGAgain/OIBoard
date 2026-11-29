package com.oiboard.app.notification

import android.content.Context
import android.os.Build
import com.oiboard.app.data.model.NotificationContestDto
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong

object NotificationSyncCoordinator {

    private const val CONTEST_LEAD_WINDOW_SEC = 6L * 3600L
    private const val CONTEST_NOTIFY_GRACE_SEC = 5L * 60L
    private const val CONTEST_MAX_REMAINING_SEC = CONTEST_LEAD_WINDOW_SEC + CONTEST_NOTIFY_GRACE_SEC

    private val syncMutex = Mutex()
    private val authEpoch = AtomicLong(0L)

    suspend fun onLoggedInOrAppOpened(
        context: Context,
        serverUrl: String,
        sessionToken: String
    ) = withContext(Dispatchers.IO) {
        val cleanUrl = serverUrl.trim().trimEnd('/')
        val cleanSession = sessionToken.trim()
        if (cleanUrl.isEmpty() || cleanSession.isEmpty()) return@withContext

        val appContext = context.applicationContext
        syncMutex.withLock {
            val startEpoch = authEpoch.get()
            val store = NotificationPrefsStore(appContext)
            NotificationHelper.ensureChannels(appContext)

            val previousUrl = store.getServerUrl()
            if (previousUrl != cleanUrl) {
                store.clearAuthAndCache()
            }
            store.saveServerUrl(cleanUrl)

            // 即使主开关暂为关闭，也先确保签发 notify_token，避免用户在设置页重新打开通知时无会话令牌可用
            var notifyToken = store.getNotifyToken()
            if (notifyToken.isNullOrBlank()) {
                val issued = NotificationHttpClient.issueNotifyToken(
                    serverUrl = cleanUrl,
                    sessionToken = cleanSession,
                    deviceLabel = buildDeviceLabel()
                )
                if (authEpoch.get() != startEpoch) return@withLock
                notifyToken = issued.getOrNull()?.takeIf { it.isNotBlank() }
                if (notifyToken != null) {
                    store.saveNotifyToken(notifyToken)
                }
            }

            val config = store.loadConfig()
            if (!config.masterEnabled) {
                NotificationScheduler.cancelAll(appContext)
                return@withLock
            }

            if (notifyToken.isNullOrBlank()) {
                return@withLock
            }

            var summaryResult = NotificationHttpClient.fetchSummary(
                serverUrl = cleanUrl,
                notifyToken = notifyToken,
                platforms = config.contestPlatforms
            )

            // 若旧 notify_token 因改密或服务端清理而返回 401，用当前有效 sessionToken 重新签发一次
            if (summaryResult is FetchSummaryResult.Unauthorized && authEpoch.get() == startEpoch) {
                store.clearNotifyToken()
                val reissued = NotificationHttpClient.issueNotifyToken(
                    serverUrl = cleanUrl,
                    sessionToken = cleanSession,
                    deviceLabel = buildDeviceLabel()
                ).getOrNull()?.takeIf { it.isNotBlank() }

                if (reissued != null && authEpoch.get() == startEpoch) {
                    store.saveNotifyToken(reissued)
                    summaryResult = NotificationHttpClient.fetchSummary(
                        serverUrl = cleanUrl,
                        notifyToken = reissued,
                        platforms = config.contestPlatforms
                    )
                }
            }

            if (authEpoch.get() != startEpoch) return@withLock

            val nowMillis = System.currentTimeMillis()
            val contestsForSchedule = when (summaryResult) {
                is FetchSummaryResult.Success -> {
                    store.saveCachedContests(summaryResult.data.upcoming_contests)
                    if (config.contestEnabled) {
                        notifyEligibleContestsInWindow(
                            context = appContext,
                            store = store,
                            config = config,
                            contests = summaryResult.data.upcoming_contests,
                            nowMillis = nowMillis
                        )
                    }
                    summaryResult.data.upcoming_contests
                }
                is FetchSummaryResult.Unauthorized -> {
                    store.clearNotifyToken()
                    NotificationScheduler.cancelAll(appContext)
                    return@withLock
                }
                is FetchSummaryResult.NetworkError -> {
                    val cached = store.getCachedContests()
                    if (config.contestEnabled) {
                        notifyEligibleContestsInWindow(
                            context = appContext,
                            store = store,
                            config = config,
                            contests = cached,
                            nowMillis = nowMillis
                        )
                    }
                    cached
                }
            }

            if (authEpoch.get() != startEpoch) return@withLock

            NotificationScheduler.rescheduleAllInternal(
                context = appContext,
                config = config,
                cachedContests = contestsForSchedule,
                notifiedIds = store.getNotifiedContestIds(),
                nowMillis = nowMillis,
                allowImmediateContestCheck = false
            )
        }
    }

    /**
     * 快速本地清理：原子递增 authEpoch、读取旧 notify_token、清除本地鉴权与缓存并取消全部闹钟。
     * 不执行任何网络请求，确保主动登出即时完成。
     */
    suspend fun clearLocalAuthAndAlarms(context: Context): String? = withContext(Dispatchers.IO) {
        authEpoch.incrementAndGet()
        val appContext = context.applicationContext
        val store = NotificationPrefsStore(appContext)
        val oldNotifyToken = store.getNotifyToken()
        store.clearAuthAndCache()
        NotificationScheduler.cancelAll(appContext)
        oldNotifyToken
    }

    suspend fun onExplicitLogoutOrServerChanged(
        context: Context,
        oldServerUrl: String,
        sessionToken: String?
    ) = withContext(Dispatchers.IO) {
        val appContext = context.applicationContext
        val store = NotificationPrefsStore(appContext)
        val targetServerUrl = oldServerUrl.trim().trimEnd('/').ifEmpty { store.getServerUrl() }
        val oldNotifyToken = clearLocalAuthAndAlarms(appContext)

        if (!oldNotifyToken.isNullOrBlank() || !sessionToken.isNullOrBlank()) {
            NotificationHttpClient.revokeNotifyToken(
                serverUrl = targetServerUrl,
                notifyToken = oldNotifyToken,
                sessionToken = sessionToken
            )
        }
    }

    suspend fun onConfigUpdated(
        context: Context,
        newConfig: NotificationConfig
    ) = withContext(Dispatchers.IO) {
        val appContext = context.applicationContext
        syncMutex.withLock {
            val startEpoch = authEpoch.get()
            val store = NotificationPrefsStore(appContext)
            val prevConfig = store.loadConfig()
            store.saveConfig(newConfig)
            NotificationHelper.ensureChannels(appContext)

            if (!newConfig.masterEnabled) {
                NotificationScheduler.cancelAll(appContext)
                return@withLock
            }

            val notifyToken = store.getNotifyToken()
            if (notifyToken.isNullOrBlank()) {
                NotificationScheduler.cancelAll(appContext)
                return@withLock
            }

            val nowMillis = System.currentTimeMillis()
            val cached = store.getCachedContests()
            if (newConfig.contestEnabled) {
                notifyEligibleContestsInWindow(
                    context = appContext,
                    store = store,
                    config = newConfig,
                    contests = cached,
                    nowMillis = nowMillis
                )
            }
            NotificationScheduler.rescheduleAllInternal(
                context = appContext,
                config = newConfig,
                cachedContests = cached,
                notifiedIds = store.getNotifiedContestIds(),
                nowMillis = nowMillis,
                allowImmediateContestCheck = false
            )

            val shouldRefreshRemote =
                newConfig.contestPlatforms != prevConfig.contestPlatforms ||
                    (!prevConfig.masterEnabled && newConfig.masterEnabled) ||
                    (!prevConfig.contestEnabled && newConfig.contestEnabled)

            if (shouldRefreshRemote) {
                when (
                    val result = NotificationHttpClient.fetchSummary(
                        serverUrl = store.getServerUrl(),
                        notifyToken = notifyToken,
                        platforms = newConfig.contestPlatforms
                    )
                ) {
                    is FetchSummaryResult.Success -> {
                        if (authEpoch.get() != startEpoch) return@withLock
                        val latestConfig = store.loadConfig()
                        store.saveCachedContests(result.data.upcoming_contests)
                        if (!latestConfig.masterEnabled) {
                            NotificationScheduler.cancelAll(appContext)
                            return@withLock
                        }
                        val refreshedNow = System.currentTimeMillis()
                        if (latestConfig.contestEnabled) {
                            notifyEligibleContestsInWindow(
                                context = appContext,
                                store = store,
                                config = latestConfig,
                                contests = result.data.upcoming_contests,
                                nowMillis = refreshedNow
                            )
                        }
                        NotificationScheduler.rescheduleAllInternal(
                            context = appContext,
                            config = latestConfig,
                            cachedContests = result.data.upcoming_contests,
                            notifiedIds = store.getNotifiedContestIds(),
                            nowMillis = refreshedNow,
                            allowImmediateContestCheck = false
                        )
                    }
                    is FetchSummaryResult.Unauthorized -> {
                        if (authEpoch.get() != startEpoch) return@withLock
                        store.clearNotifyToken()
                        NotificationScheduler.cancelAll(appContext)
                    }
                    is FetchSummaryResult.NetworkError -> Unit
                }
            }
        }
    }

    suspend fun handleAlarmAction(
        context: Context,
        action: String
    ) = withContext(Dispatchers.IO) {
        val appContext = context.applicationContext
        syncMutex.withLock {
            val startEpoch = authEpoch.get()
            val store = NotificationPrefsStore(appContext)
            val config = store.loadConfig()
            if (!config.masterEnabled) {
                NotificationScheduler.cancelAll(appContext)
                return@withLock
            }

            val notifyToken = store.getNotifyToken()
            if (notifyToken.isNullOrBlank()) {
                NotificationScheduler.cancelAll(appContext)
                return@withLock
            }

            NotificationHelper.ensureChannels(appContext)
            val serverUrl = store.getServerUrl()
            val nowMillis = System.currentTimeMillis()

            when (action) {
                NotificationScheduler.ACTION_MISTAKE_MORNING,
                NotificationScheduler.ACTION_MISTAKE_AFTERNOON,
                NotificationScheduler.ACTION_MISTAKE_EVENING -> {
                    val slotLabel = when (action) {
                        NotificationScheduler.ACTION_MISTAKE_MORNING -> "上午"
                        NotificationScheduler.ACTION_MISTAKE_AFTERNOON -> "下午"
                        else -> "晚上"
                    }
                    val slotEnabled = when (action) {
                        NotificationScheduler.ACTION_MISTAKE_MORNING -> config.morningEnabled
                        NotificationScheduler.ACTION_MISTAKE_AFTERNOON -> config.afternoonEnabled
                        else -> config.eveningEnabled
                    }
                    val shouldShowMistakes = slotEnabled &&
                        (config.mistakeDueTodayEnabled || config.mistakeThreeDaysEnabled)

                    val summaryResult = NotificationHttpClient.fetchSummary(
                        serverUrl = serverUrl,
                        notifyToken = notifyToken,
                        platforms = config.contestPlatforms
                    )
                    if (authEpoch.get() != startEpoch) return@withLock

                    val contestsForSchedule = when (summaryResult) {
                        is FetchSummaryResult.Success -> {
                            store.saveCachedContests(summaryResult.data.upcoming_contests)
                            if (shouldShowMistakes) {
                                NotificationHelper.showMistakeNotifications(
                                    context = appContext,
                                    slotLabel = slotLabel,
                                    mistakes = summaryResult.data.mistakes,
                                    showDueToday = config.mistakeDueTodayEnabled,
                                    showThreeDays = config.mistakeThreeDaysEnabled
                                )
                            }
                            if (config.contestEnabled) {
                                notifyEligibleContestsInWindow(
                                    context = appContext,
                                    store = store,
                                    config = config,
                                    contests = summaryResult.data.upcoming_contests,
                                    nowMillis = nowMillis
                                )
                            }
                            summaryResult.data.upcoming_contests
                        }
                        is FetchSummaryResult.Unauthorized -> {
                            store.clearNotifyToken()
                            NotificationScheduler.cancelAll(appContext)
                            return@withLock
                        }
                        is FetchSummaryResult.NetworkError -> {
                            val cached = store.getCachedContests()
                            if (config.contestEnabled) {
                                notifyEligibleContestsInWindow(
                                    context = appContext,
                                    store = store,
                                    config = config,
                                    contests = cached,
                                    nowMillis = nowMillis
                                )
                            }
                            cached
                        }
                    }

                    if (authEpoch.get() != startEpoch) return@withLock
                    NotificationScheduler.rescheduleAllInternal(
                        context = appContext,
                        config = config,
                        cachedContests = contestsForSchedule,
                        notifiedIds = store.getNotifiedContestIds(),
                        nowMillis = System.currentTimeMillis(),
                        allowImmediateContestCheck = false
                    )
                }

                NotificationScheduler.ACTION_CONTEST_CHECK -> {
                    if (!config.contestEnabled) {
                        NotificationScheduler.rescheduleAllInternal(
                            context = appContext,
                            config = config,
                            cachedContests = store.getCachedContests(),
                            notifiedIds = store.getNotifiedContestIds(),
                            nowMillis = nowMillis,
                            allowImmediateContestCheck = false
                        )
                        return@withLock
                    }

                    val summaryResult = NotificationHttpClient.fetchSummary(
                        serverUrl = serverUrl,
                        notifyToken = notifyToken,
                        platforms = config.contestPlatforms
                    )
                    if (authEpoch.get() != startEpoch) return@withLock

                    val contestsForSchedule = when (summaryResult) {
                        is FetchSummaryResult.Success -> {
                            store.saveCachedContests(summaryResult.data.upcoming_contests)
                            notifyEligibleContestsInWindow(
                                context = appContext,
                                store = store,
                                config = config,
                                contests = summaryResult.data.upcoming_contests,
                                nowMillis = nowMillis
                            )
                            summaryResult.data.upcoming_contests
                        }
                        is FetchSummaryResult.Unauthorized -> {
                            store.clearNotifyToken()
                            NotificationScheduler.cancelAll(appContext)
                            return@withLock
                        }
                        is FetchSummaryResult.NetworkError -> {
                            // 断网时回退本地缓存比赛列表，确保 6 小时开赛提醒照常弹出
                            val cached = store.getCachedContests()
                            notifyEligibleContestsInWindow(
                                context = appContext,
                                store = store,
                                config = config,
                                contests = cached,
                                nowMillis = nowMillis
                            )
                            cached
                        }
                    }

                    if (authEpoch.get() != startEpoch) return@withLock
                    NotificationScheduler.rescheduleAllInternal(
                        context = appContext,
                        config = config,
                        cachedContests = contestsForSchedule,
                        notifiedIds = store.getNotifiedContestIds(),
                        nowMillis = System.currentTimeMillis(),
                        allowImmediateContestCheck = false
                    )
                }
            }
        }
    }

    suspend fun restoreSchedulesFromCache(context: Context) = withContext(Dispatchers.IO) {
        val appContext = context.applicationContext
        syncMutex.withLock {
            val startEpoch = authEpoch.get()
            val store = NotificationPrefsStore(appContext)
            val notifyToken = store.getNotifyToken()
            if (notifyToken.isNullOrBlank()) {
                NotificationScheduler.cancelAll(appContext)
                return@withLock
            }
            val config = store.loadConfig()
            if (!config.masterEnabled) {
                NotificationScheduler.cancelAll(appContext)
                return@withLock
            }
            NotificationHelper.ensureChannels(appContext)
            val cached = store.getCachedContests()
            val nowMillis = System.currentTimeMillis()
            if (authEpoch.get() != startEpoch) return@withLock
            if (config.contestEnabled) {
                notifyEligibleContestsInWindow(
                    context = appContext,
                    store = store,
                    config = config,
                    contests = cached,
                    nowMillis = nowMillis
                )
            }
            if (authEpoch.get() != startEpoch) return@withLock
            NotificationScheduler.rescheduleAllInternal(
                context = appContext,
                config = config,
                cachedContests = cached,
                notifiedIds = store.getNotifiedContestIds(),
                nowMillis = nowMillis,
                allowImmediateContestCheck = false
            )
        }
    }

    suspend fun triggerTestContestNotification(context: Context): String = withContext(Dispatchers.IO) {
        val appContext = context.applicationContext
        if (!NotificationHelper.hasNotificationPermission(appContext)) {
            return@withContext "请先授予系统通知权限后再测试"
        }
        NotificationHelper.ensureChannels(appContext)

        val store = NotificationPrefsStore(appContext)
        val config = store.loadConfig()
        val notifyToken = store.getNotifyToken()
        if (notifyToken.isNullOrBlank()) {
            return@withContext "通知令牌未就绪，请重新打开应用或重新登录后再试"
        }

        val nowSec = System.currentTimeMillis() / 1000L
        val selectedPlatforms = normalizePlatforms(config.contestPlatforms)
        val result = NotificationHttpClient.fetchSummary(
            serverUrl = store.getServerUrl(),
            notifyToken = notifyToken,
            platforms = config.contestPlatforms
        )

        return@withContext when (result) {
            is FetchSummaryResult.Success -> {
                store.saveCachedContests(result.data.upcoming_contests)
                val targetContest = pickFirstUpcomingContest(
                    contests = result.data.upcoming_contests,
                    selectedPlatforms = selectedPlatforms,
                    nowEpochSec = nowSec
                )
                if (targetContest != null) {
                    NotificationHelper.showContestNotification(appContext, targetContest, nowSec)
                    "已发送测试比赛提醒：${targetContest.name}"
                } else {
                    val sampleContest = NotificationContestDto(
                        id = "oiboard_test_contest",
                        platform = selectedPlatforms.firstOrNull { it != "all" } ?: "codeforces",
                        name = "测试比赛 · OIBoard 开赛提醒",
                        start_timestamp = nowSec + CONTEST_LEAD_WINDOW_SEC
                    )
                    NotificationHelper.showContestNotification(appContext, sampleContest, nowSec)
                    "当前暂无未开赛比赛，已发送模拟比赛提醒用于验证"
                }
            }
            is FetchSummaryResult.Unauthorized -> {
                store.clearNotifyToken()
                NotificationScheduler.cancelAll(appContext)
                "通知令牌已失效，请重新登录后再试"
            }
            is FetchSummaryResult.NetworkError -> {
                val cachedContest = pickFirstUpcomingContest(
                    contests = store.getCachedContests(),
                    selectedPlatforms = selectedPlatforms,
                    nowEpochSec = nowSec
                )
                if (cachedContest != null) {
                    NotificationHelper.showContestNotification(appContext, cachedContest, nowSec)
                    "网络异常，已使用本地缓存发送测试比赛提醒：${cachedContest.name}"
                } else {
                    "拉取比赛摘要失败：${result.message}"
                }
            }
        }
    }

    suspend fun triggerTestMistakeNotification(context: Context): String = withContext(Dispatchers.IO) {
        val appContext = context.applicationContext
        if (!NotificationHelper.hasNotificationPermission(appContext)) {
            return@withContext "请先授予系统通知权限后再测试"
        }
        NotificationHelper.ensureChannels(appContext)

        val store = NotificationPrefsStore(appContext)
        val config = store.loadConfig()
        val notifyToken = store.getNotifyToken()
        if (notifyToken.isNullOrBlank()) {
            return@withContext "通知令牌未就绪，请重新打开应用或重新登录后再试"
        }

        return@withContext when (
            val result = NotificationHttpClient.fetchSummary(
                serverUrl = store.getServerUrl(),
                notifyToken = notifyToken,
                platforms = config.contestPlatforms
            )
        ) {
            is FetchSummaryResult.Success -> {
                store.saveCachedContests(result.data.upcoming_contests)
                val anyMistakeSwitchOn = config.mistakeDueTodayEnabled || config.mistakeThreeDaysEnabled
                val showDueToday = if (anyMistakeSwitchOn) config.mistakeDueTodayEnabled else true
                val showThreeDays = if (anyMistakeSwitchOn) config.mistakeThreeDaysEnabled else true

                NotificationHelper.showMistakeNotifications(
                    context = appContext,
                    slotLabel = "测试",
                    mistakes = result.data.mistakes,
                    showDueToday = showDueToday,
                    showThreeDays = showThreeDays
                )
                val dueToday = result.data.mistakes.due_today.coerceAtLeast(0)
                val within3Days = result.data.mistakes.due_within_3_days.coerceAtLeast(0)
                "已发送测试错题提醒（今日 $dueToday 道，3 天内共 $within3Days 道）"
            }
            is FetchSummaryResult.Unauthorized -> {
                store.clearNotifyToken()
                NotificationScheduler.cancelAll(appContext)
                "通知令牌已失效，请重新登录后再试"
            }
            is FetchSummaryResult.NetworkError -> {
                "拉取错题摘要失败：${result.message}"
            }
        }
    }

    private fun notifyEligibleContestsInWindow(
        context: Context,
        store: NotificationPrefsStore,
        config: NotificationConfig,
        contests: List<NotificationContestDto>,
        nowMillis: Long
    ) {
        if (!NotificationHelper.hasNotificationPermission(context)) return

        val selectedPlatforms = normalizePlatforms(config.contestPlatforms)
        if (selectedPlatforms.isEmpty()) return

        val notifiedIds = store.getNotifiedContestIds()
        val nowEpochSec = nowMillis / 1000L

        val eligible = contests
            .asSequence()
            .filter { contest ->
                val id = contest.id.trim()
                val platform = contest.platform.trim().lowercase(Locale.ROOT)
                val platformMatched = "all" in selectedPlatforms || platform in selectedPlatforms
                val remainingSec = contest.start_timestamp - nowEpochSec
                id.isNotEmpty() &&
                    id !in notifiedIds &&
                    platformMatched &&
                    remainingSec in 1L..CONTEST_MAX_REMAINING_SEC
            }
            .sortedBy { it.start_timestamp }
            .toList()

        if (eligible.isEmpty()) return

        val newlyNotified = ArrayList<String>(eligible.size)
        for (contest in eligible) {
            NotificationHelper.showContestNotification(context, contest, nowEpochSec)
            newlyNotified.add(contest.id.trim())
        }
        store.markContestsNotified(newlyNotified)
    }

    private fun pickFirstUpcomingContest(
        contests: List<NotificationContestDto>,
        selectedPlatforms: Set<String>,
        nowEpochSec: Long
    ): NotificationContestDto? {
        return contests
            .asSequence()
            .filter { contest ->
                val platform = contest.platform.trim().lowercase(Locale.ROOT)
                val platformMatched = selectedPlatforms.isEmpty() ||
                    "all" in selectedPlatforms ||
                    platform in selectedPlatforms
                contest.start_timestamp > nowEpochSec && platformMatched
            }
            .minByOrNull { it.start_timestamp }
    }

    private fun normalizePlatforms(platforms: Set<String>): Set<String> {
        return platforms
            .map { it.trim().lowercase(Locale.ROOT) }
            .filter { it.isNotEmpty() }
            .toSet()
    }

    private fun buildDeviceLabel(): String {
        val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
        val model = Build.MODEL?.trim().orEmpty()
        val combined = when {
            manufacturer.isEmpty() -> model
            model.startsWith(manufacturer, ignoreCase = true) -> model
            else -> "$manufacturer $model"
        }
        return combined.trim().take(64).ifEmpty { "Android" }
    }
}
