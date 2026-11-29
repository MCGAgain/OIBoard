package com.oiboard.app.data.model

import kotlinx.serialization.Serializable

@Serializable
data class NotificationTokenCreateRequest(
    val device_label: String = ""
)

@Serializable
data class NotificationTokenResponse(
    val success: Boolean = false,
    val notify_token: String = ""
)

@Serializable
data class NotificationMistakesSummaryDto(
    val due_today: Int = 0,
    val due_next_3_days: Int = 0,
    val due_within_3_days: Int = 0
)

@Serializable
data class NotificationContestDto(
    val id: String = "",
    val platform: String = "",
    val name: String = "",
    val start_time: String = "",
    val start_timestamp: Long = 0L,
    val duration_seconds: Long = 0L,
    val url: String = ""
)

@Serializable
data class NotificationSummaryResponse(
    val server_time: Long = 0L,
    val today: String = "",
    val mistakes: NotificationMistakesSummaryDto = NotificationMistakesSummaryDto(),
    val upcoming_contests: List<NotificationContestDto> = emptyList()
)
