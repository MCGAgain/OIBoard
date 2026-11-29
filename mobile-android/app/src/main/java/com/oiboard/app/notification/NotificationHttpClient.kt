package com.oiboard.app.notification

import com.oiboard.app.data.model.NotificationSummaryResponse
import com.oiboard.app.data.model.NotificationTokenCreateRequest
import com.oiboard.app.data.model.NotificationTokenResponse
import com.oiboard.app.data.remote.appJson
import kotlinx.serialization.encodeToString
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.nio.charset.StandardCharsets

sealed interface FetchSummaryResult {
    data class Success(val data: NotificationSummaryResponse) : FetchSummaryResult
    data object Unauthorized : FetchSummaryResult
    data class NetworkError(val message: String) : FetchSummaryResult
}

/**
 * 超轻量通知 HTTP 客户端。
 * 纯使用 java.net.HttpURLConnection，避免在后台广播接收器中触发 OkHttp/Compose 初始化。
 * 所有网络调用必须在 Dispatchers.IO 上执行。
 */
object NotificationHttpClient {

    private const val TIMEOUT_MS = 5000
    private const val CONTENT_TYPE_JSON = "application/json; charset=utf-8"

    fun issueNotifyToken(
        serverUrl: String,
        sessionToken: String,
        deviceLabel: String
    ): Result<String> {
        val cleanSession = sessionToken.trim()
        if (cleanSession.isEmpty()) {
            return Result.failure(IllegalArgumentException("Session token is blank"))
        }

        val endpoint = buildEndpointUrl(serverUrl, "/api/notifications/token")
            ?: return Result.failure(IllegalArgumentException("Invalid server URL"))

        val payload = appJson.encodeToString(
            NotificationTokenCreateRequest(device_label = deviceLabel.trim())
        )

        return try {
            val response = executeRequest(
                urlString = endpoint,
                method = "POST",
                headers = mapOf(
                    "Authorization" to "Bearer $cleanSession",
                    "Content-Type" to CONTENT_TYPE_JSON
                ),
                body = payload
            )
            if (response.code in 200..299) {
                val parsed = appJson.decodeFromString<NotificationTokenResponse>(response.body)
                val token = parsed.notify_token.trim()
                if (parsed.success && token.isNotEmpty()) {
                    Result.success(token)
                } else {
                    Result.failure(IllegalStateException("Invalid notify token response"))
                }
            } else {
                val detail = response.body.takeIf { it.isNotBlank() }?.let { ": $it" }.orEmpty()
                Result.failure(IllegalStateException("HTTP ${response.code}$detail"))
            }
        } catch (e: Exception) {
            Result.failure(e)
        }
    }

    fun revokeNotifyToken(
        serverUrl: String,
        notifyToken: String?,
        sessionToken: String?
    ): Boolean {
        val cleanNotify = notifyToken?.trim()?.takeIf { it.isNotEmpty() }
        val cleanSession = sessionToken?.trim()?.takeIf { it.isNotEmpty() }
        if (cleanNotify == null && cleanSession == null) {
            return false
        }

        val endpoint = buildEndpointUrl(serverUrl, "/api/notifications/token") ?: return false
        val headers = buildMap {
            if (cleanNotify != null) put("X-Notify-Token", cleanNotify)
            if (cleanSession != null) put("Authorization", "Bearer $cleanSession")
        }

        return try {
            val response = executeRequest(
                urlString = endpoint,
                method = "DELETE",
                headers = headers
            )
            response.code in 200..299
        } catch (_: Exception) {
            false
        }
    }

    fun fetchSummary(
        serverUrl: String,
        notifyToken: String,
        platforms: Set<String>,
        contestLimit: Int = 10
    ): FetchSummaryResult {
        val cleanToken = notifyToken.trim()
        if (cleanToken.isEmpty()) {
            return FetchSummaryResult.Unauthorized
        }

        val baseEndpoint = buildEndpointUrl(serverUrl, "/api/notifications/summary")
            ?: return FetchSummaryResult.NetworkError("Invalid server URL")

        val safeLimit = contestLimit.coerceIn(1, 20)
        val cleanPlatforms = platforms
            .map { it.trim().lowercase() }
            .filter { it.isNotEmpty() && it != "all" }
            .distinct()

        val queryParams = buildList {
            if (cleanPlatforms.isNotEmpty()) {
                val encoded = URLEncoder.encode(
                    cleanPlatforms.joinToString(","),
                    StandardCharsets.UTF_8.name()
                )
                add("platforms=$encoded")
            }
            add("contest_limit=$safeLimit")
        }.joinToString("&")

        val fullUrl = "$baseEndpoint?$queryParams"

        return try {
            val response = executeRequest(
                urlString = fullUrl,
                method = "GET",
                headers = mapOf("X-Notify-Token" to cleanToken)
            )
            when {
                response.code == HttpURLConnection.HTTP_UNAUTHORIZED -> {
                    FetchSummaryResult.Unauthorized
                }
                response.code in 200..299 -> {
                    val parsed = appJson.decodeFromString<NotificationSummaryResponse>(response.body)
                    FetchSummaryResult.Success(parsed)
                }
                else -> {
                    val detail = response.body.trim().take(200).takeIf { it.isNotEmpty() }?.let { ": $it" }.orEmpty()
                    FetchSummaryResult.NetworkError("HTTP ${response.code}$detail")
                }
            }
        } catch (e: Exception) {
            FetchSummaryResult.NetworkError(e.message ?: e::class.java.simpleName)
        }
    }

    private data class HttpResponse(
        val code: Int,
        val body: String
    )

    private fun buildEndpointUrl(serverUrl: String, path: String): String? {
        val base = serverUrl.trim().trimEnd('/')
        if (base.isEmpty()) return null
        val full = "$base$path"
        return try {
            val parsed = URL(full)
            val protocol = parsed.protocol.lowercase()
            if (protocol != "http" && protocol != "https") return null
            if (parsed.host.isNullOrBlank()) return null
            full
        } catch (_: Exception) {
            null
        }
    }

    private fun executeRequest(
        urlString: String,
        method: String,
        headers: Map<String, String> = emptyMap(),
        body: String? = null
    ): HttpResponse {
        val connection = (URL(urlString).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = TIMEOUT_MS
            readTimeout = TIMEOUT_MS
            useCaches = false
            setRequestProperty("Cache-Control", "no-cache")
            setRequestProperty("Accept", "application/json")
            headers.forEach { (key, value) -> setRequestProperty(key, value) }
            if (body != null) {
                doOutput = true
            }
        }

        return try {
            if (body != null) {
                val bytes = body.toByteArray(StandardCharsets.UTF_8)
                connection.setFixedLengthStreamingMode(bytes.size)
                connection.outputStream.use { out ->
                    out.write(bytes)
                    out.flush()
                }
            }

            val code = connection.responseCode
            val stream: InputStream? = if (code in 200..299) {
                connection.inputStream
            } else {
                connection.errorStream
            }
            val responseBody = stream?.bufferedReader(StandardCharsets.UTF_8)?.use { it.readText() } ?: ""
            HttpResponse(code = code, body = responseBody)
        } finally {
            connection.disconnect()
        }
    }
}
