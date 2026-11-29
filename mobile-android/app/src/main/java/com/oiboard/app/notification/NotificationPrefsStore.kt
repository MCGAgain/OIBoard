package com.oiboard.app.notification

import android.content.Context
import android.content.SharedPreferences
import com.oiboard.app.data.local.CryptoManager
import com.oiboard.app.data.model.NotificationContestDto
import com.oiboard.app.data.remote.appJson
import kotlinx.serialization.encodeToString

data class NotificationConfig(
    val masterEnabled: Boolean = true,
    val contestEnabled: Boolean = true,
    val contestPlatforms: Set<String> = DEFAULT_CONTEST_PLATFORMS,
    val mistakeDueTodayEnabled: Boolean = true,
    val mistakeThreeDaysEnabled: Boolean = true,
    val morningEnabled: Boolean = true,
    val morningHour: Int = 9,
    val morningMinute: Int = 0,
    val afternoonEnabled: Boolean = true,
    val afternoonHour: Int = 14,
    val afternoonMinute: Int = 30,
    val eveningEnabled: Boolean = true,
    val eveningHour: Int = 20,
    val eveningMinute: Int = 30
) {
    companion object {
        val DEFAULT_CONTEST_PLATFORMS: Set<String> = setOf("codeforces", "atcoder", "luogu")
    }
}

/**
 * 轻量通知独立加密存储。
 * 使用独立 SharedPreferences ("oiboard_notify_prefs") 与 CryptoManager，
 * 所有读写方法均执行同步磁盘或加解密 I/O，必须在 Dispatchers.IO 上调用以兼容 StrictMode。
 */
class NotificationPrefsStore(context: Context) {

    private val appContext = context.applicationContext
    private val prefs: SharedPreferences by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }
    private val writeLock = Any()

    companion object {
        const val PREFS_NAME = "oiboard_notify_prefs"
        const val DEFAULT_SERVER_URL = "http://10.0.2.2:8888"
        const val MAX_NOTIFIED_CONTEST_IDS = 50

        private const val KEY_SERVER_URL = "server_url"
        private const val KEY_ENC_NOTIFY_TOKEN = "enc_notify_token"
        private const val KEY_CACHED_CONTESTS = "cached_contests"
        private const val KEY_NOTIFIED_CONTEST_IDS = "notified_contest_ids"

        private const val KEY_MASTER_ENABLED = "master_enabled"
        private const val KEY_CONTEST_ENABLED = "contest_enabled"
        private const val KEY_CONTEST_PLATFORMS = "contest_platforms"
        private const val KEY_MISTAKE_DUE_TODAY_ENABLED = "mistake_due_today_enabled"
        private const val KEY_MISTAKE_THREE_DAYS_ENABLED = "mistake_three_days_enabled"
        private const val KEY_MORNING_ENABLED = "morning_enabled"
        private const val KEY_MORNING_HOUR = "morning_hour"
        private const val KEY_MORNING_MINUTE = "morning_minute"
        private const val KEY_AFTERNOON_ENABLED = "afternoon_enabled"
        private const val KEY_AFTERNOON_HOUR = "afternoon_hour"
        private const val KEY_AFTERNOON_MINUTE = "afternoon_minute"
        private const val KEY_EVENING_ENABLED = "evening_enabled"
        private const val KEY_EVENING_HOUR = "evening_hour"
        private const val KEY_EVENING_MINUTE = "evening_minute"
    }

    fun loadConfig(): NotificationConfig {
        val platforms = if (!prefs.contains(KEY_CONTEST_PLATFORMS)) {
            NotificationConfig.DEFAULT_CONTEST_PLATFORMS
        } else {
            (prefs.getStringSet(KEY_CONTEST_PLATFORMS, emptySet()) ?: emptySet())
                .map { it.trim().lowercase() }
                .filter { it.isNotEmpty() }
                .toSet()
        }

        return NotificationConfig(
            masterEnabled = prefs.getBoolean(KEY_MASTER_ENABLED, true),
            contestEnabled = prefs.getBoolean(KEY_CONTEST_ENABLED, true),
            contestPlatforms = platforms,
            mistakeDueTodayEnabled = prefs.getBoolean(KEY_MISTAKE_DUE_TODAY_ENABLED, true),
            mistakeThreeDaysEnabled = prefs.getBoolean(KEY_MISTAKE_THREE_DAYS_ENABLED, true),
            morningEnabled = prefs.getBoolean(KEY_MORNING_ENABLED, true),
            morningHour = prefs.getInt(KEY_MORNING_HOUR, 9).coerceIn(0, 23),
            morningMinute = prefs.getInt(KEY_MORNING_MINUTE, 0).coerceIn(0, 59),
            afternoonEnabled = prefs.getBoolean(KEY_AFTERNOON_ENABLED, true),
            afternoonHour = prefs.getInt(KEY_AFTERNOON_HOUR, 14).coerceIn(0, 23),
            afternoonMinute = prefs.getInt(KEY_AFTERNOON_MINUTE, 30).coerceIn(0, 59),
            eveningEnabled = prefs.getBoolean(KEY_EVENING_ENABLED, true),
            eveningHour = prefs.getInt(KEY_EVENING_HOUR, 20).coerceIn(0, 23),
            eveningMinute = prefs.getInt(KEY_EVENING_MINUTE, 30).coerceIn(0, 59)
        )
    }

    fun saveConfig(config: NotificationConfig) {
        val normalizedPlatforms = config.contestPlatforms
            .map { it.trim().lowercase() }
            .filter { it.isNotEmpty() }
            .toSet()

        synchronized(writeLock) {
            prefs.edit()
                .putBoolean(KEY_MASTER_ENABLED, config.masterEnabled)
                .putBoolean(KEY_CONTEST_ENABLED, config.contestEnabled)
                .putStringSet(KEY_CONTEST_PLATFORMS, HashSet(normalizedPlatforms))
                .putBoolean(KEY_MISTAKE_DUE_TODAY_ENABLED, config.mistakeDueTodayEnabled)
                .putBoolean(KEY_MISTAKE_THREE_DAYS_ENABLED, config.mistakeThreeDaysEnabled)
                .putBoolean(KEY_MORNING_ENABLED, config.morningEnabled)
                .putInt(KEY_MORNING_HOUR, config.morningHour.coerceIn(0, 23))
                .putInt(KEY_MORNING_MINUTE, config.morningMinute.coerceIn(0, 59))
                .putBoolean(KEY_AFTERNOON_ENABLED, config.afternoonEnabled)
                .putInt(KEY_AFTERNOON_HOUR, config.afternoonHour.coerceIn(0, 23))
                .putInt(KEY_AFTERNOON_MINUTE, config.afternoonMinute.coerceIn(0, 59))
                .putBoolean(KEY_EVENING_ENABLED, config.eveningEnabled)
                .putInt(KEY_EVENING_HOUR, config.eveningHour.coerceIn(0, 23))
                .putInt(KEY_EVENING_MINUTE, config.eveningMinute.coerceIn(0, 59))
                .commit()
        }
    }

    fun getServerUrl(): String {
        val stored = prefs.getString(KEY_SERVER_URL, null)?.trim()?.takeIf { it.isNotEmpty() }
        return (stored ?: DEFAULT_SERVER_URL).trimEnd('/')
    }

    fun saveServerUrl(url: String) {
        val normalized = url.trim().trimEnd('/')
        synchronized(writeLock) {
            prefs.edit().putString(KEY_SERVER_URL, normalized).commit()
        }
    }

    fun getNotifyToken(): String? {
        val encrypted = prefs.getString(KEY_ENC_NOTIFY_TOKEN, null)
        if (encrypted.isNullOrBlank()) return null
        return CryptoManager.decrypt(encrypted)?.takeIf { it.isNotBlank() }
    }

    fun saveNotifyToken(token: String) {
        val trimmed = token.trim()
        if (trimmed.isEmpty()) {
            clearNotifyToken()
            return
        }
        val encrypted = CryptoManager.encrypt(trimmed)
        if (encrypted.isNullOrBlank()) {
            clearNotifyToken()
            return
        }
        synchronized(writeLock) {
            prefs.edit().putString(KEY_ENC_NOTIFY_TOKEN, encrypted).commit()
        }
    }

    fun clearNotifyToken() {
        synchronized(writeLock) {
            prefs.edit().remove(KEY_ENC_NOTIFY_TOKEN).commit()
        }
    }

    fun getCachedContests(): List<NotificationContestDto> {
        val raw = prefs.getString(KEY_CACHED_CONTESTS, null)
        if (raw.isNullOrBlank()) return emptyList()
        return try {
            appJson.decodeFromString<List<NotificationContestDto>>(raw)
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun saveCachedContests(contests: List<NotificationContestDto>) {
        val encoded = try {
            appJson.encodeToString(contests)
        } catch (_: Exception) {
            return
        }
        synchronized(writeLock) {
            prefs.edit().putString(KEY_CACHED_CONTESTS, encoded).commit()
        }
    }

    fun getNotifiedContestIds(): Set<String> {
        return getNotifiedContestIdList().toSet()
    }

    fun markContestsNotified(ids: Collection<String>) {
        val cleaned = ids.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        if (cleaned.isEmpty()) return

        synchronized(writeLock) {
            val cleanedSet = cleaned.toSet()
            val existing = getNotifiedContestIdList()
            val updated = (existing.filterNot { it in cleanedSet } + cleaned)
                .takeLast(MAX_NOTIFIED_CONTEST_IDS)
            val encoded = try {
                appJson.encodeToString(updated)
            } catch (_: Exception) {
                return
            }
            prefs.edit().putString(KEY_NOTIFIED_CONTEST_IDS, encoded).commit()
        }
    }

    fun clearAuthAndCache() {
        synchronized(writeLock) {
            prefs.edit()
                .remove(KEY_ENC_NOTIFY_TOKEN)
                .remove(KEY_CACHED_CONTESTS)
                .remove(KEY_NOTIFIED_CONTEST_IDS)
                .commit()
        }
    }

    private fun getNotifiedContestIdList(): List<String> {
        val raw = prefs.getString(KEY_NOTIFIED_CONTEST_IDS, null)
        if (raw.isNullOrBlank()) return emptyList()
        return try {
            appJson.decodeFromString<List<String>>(raw)
                .map { it.trim() }
                .filter { it.isNotEmpty() }
        } catch (_: Exception) {
            emptyList()
        }
    }
}
