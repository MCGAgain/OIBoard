package com.oiboard.app.ui.settings

import android.Manifest
import android.app.Activity
import android.app.TimePickerDialog
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForwardIos
import androidx.compose.material.icons.outlined.AssignmentLate
import androidx.compose.material.icons.outlined.BatteryChargingFull
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.EmojiEvents
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.oiboard.app.notification.NotificationConfig
import com.oiboard.app.notification.NotificationHelper
import com.oiboard.app.notification.NotificationScheduler
import com.oiboard.app.ui.components.TactileGlassCard
import com.oiboard.app.ui.components.TactileIconBadge
import com.oiboard.app.ui.components.TactileRecessedWell
import com.oiboard.app.ui.theme.LocalIsDarkTheme
import java.util.Locale

private data class ContestPlatformOption(
    val id: String,
    val label: String
)

private val CONTEST_PLATFORM_OPTIONS = listOf(
    ContestPlatformOption("codeforces", "Codeforces"),
    ContestPlatformOption("atcoder", "AtCoder"),
    ContestPlatformOption("luogu", "洛谷")
)

private data class MistakeSlotSpec(
    val label: String,
    val enabled: Boolean,
    val hour: Int,
    val minute: Int,
    val onToggle: (Boolean) -> Unit,
    val onTimePicked: (Int, Int) -> Unit
)

private enum class NotificationTestTarget {
    CONTEST,
    MISTAKE
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun NotificationSettingsCard(
    config: NotificationConfig,
    isTestingNotification: Boolean,
    onUpdateConfig: ((NotificationConfig) -> NotificationConfig) -> Unit,
    onRefreshSchedules: () -> Unit,
    onTestContestNotification: () -> Unit,
    onTestMistakeNotification: () -> Unit,
    onShowMessage: (String) -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val isDark = LocalIsDarkTheme.current

    val latestConfig by rememberUpdatedState(config)
    val latestOnUpdateConfig by rememberUpdatedState(onUpdateConfig)
    val latestOnRefreshSchedules by rememberUpdatedState(onRefreshSchedules)
    val latestOnShowMessage by rememberUpdatedState(onShowMessage)

    var hasNotificationPerm by remember {
        mutableStateOf(NotificationHelper.hasNotificationPermission(context))
    }
    var canExactAlarm by remember {
        mutableStateOf(NotificationScheduler.canScheduleExactAlarms(context))
    }
    var isBatteryUnrestricted by remember {
        mutableStateOf(isIgnoringBatteryOptimizations(context))
    }

    var pendingEnableMasterFromPrompt by remember { mutableStateOf(false) }
    var pendingEnableMasterOnResume by remember { mutableStateOf(false) }
    var permissionRequestStartedAt by remember { mutableLongStateOf(0L) }
    var activeTimePicker by remember { mutableStateOf<TimePickerDialog?>(null) }
    var activeTestTarget by remember { mutableStateOf<NotificationTestTarget?>(null) }

    LaunchedEffect(isTestingNotification) {
        if (!isTestingNotification) {
            activeTestTarget = null
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            activeTimePicker?.dismiss()
            activeTimePicker = null
        }
    }

    LifecycleResumeEffect(Unit) {
        val latestNotify = NotificationHelper.hasNotificationPermission(context)
        val latestExact = NotificationScheduler.canScheduleExactAlarms(context)
        val latestBattery = isIgnoringBatteryOptimizations(context)

        val notifyChanged = hasNotificationPerm != latestNotify
        val exactJustGranted = !canExactAlarm && latestExact

        hasNotificationPerm = latestNotify
        canExactAlarm = latestExact
        isBatteryUnrestricted = latestBattery

        val shouldEnableMaster = pendingEnableMasterOnResume
        pendingEnableMasterOnResume = false

        if (latestNotify && shouldEnableMaster && !latestConfig.masterEnabled) {
            latestOnUpdateConfig { it.copy(masterEnabled = true) }
        } else if (notifyChanged || exactJustGranted) {
            latestOnRefreshSchedules()
        }

        onPauseOrDispose { }
    }

    val notificationPermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        val latestNotify = NotificationHelper.hasNotificationPermission(context)
        hasNotificationPerm = latestNotify
        canExactAlarm = NotificationScheduler.canScheduleExactAlarms(context)
        isBatteryUnrestricted = isIgnoringBatteryOptimizations(context)

        val shouldActivate = pendingEnableMasterFromPrompt
        pendingEnableMasterFromPrompt = false

        when {
            latestNotify -> {
                if (shouldActivate && !latestConfig.masterEnabled) {
                    latestOnUpdateConfig { it.copy(masterEnabled = true) }
                } else if (shouldActivate) {
                    latestOnRefreshSchedules()
                }
            }
            granted -> {
                pendingEnableMasterOnResume = shouldActivate
                latestOnShowMessage("请在系统通知页中允许应用通知")
                openAppNotificationSettings(context, latestOnShowMessage)
            }
            else -> {
                val elapsed = SystemClock.elapsedRealtime() - permissionRequestStartedAt
                val showRationale = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    context.findActivity()?.let { activity ->
                        ActivityCompat.shouldShowRequestPermissionRationale(
                            activity,
                            Manifest.permission.POST_NOTIFICATIONS
                        )
                    } ?: false
                } else {
                    false
                }

                if (!showRationale && elapsed < 250L) {
                    pendingEnableMasterOnResume = shouldActivate
                    latestOnShowMessage("系统已禁止弹窗申请，请在系统设置中开启通知权限")
                    openAppNotificationSettings(context, latestOnShowMessage)
                } else {
                    latestOnShowMessage("未授予系统通知权限，无法开启消息通知")
                }
            }
        }
    }

    fun handleMasterSwitchChange(checked: Boolean) {
        if (!checked) {
            pendingEnableMasterFromPrompt = false
            pendingEnableMasterOnResume = false
            onUpdateConfig { it.copy(masterEnabled = false) }
            return
        }

        val currentPerm = NotificationHelper.hasNotificationPermission(context)
        hasNotificationPerm = currentPerm
        if (currentPerm) {
            if (!config.masterEnabled) {
                onUpdateConfig { it.copy(masterEnabled = true) }
            } else {
                onRefreshSchedules()
            }
            return
        }

        val needsRuntimePostNotifications = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED

        if (needsRuntimePostNotifications) {
            pendingEnableMasterFromPrompt = true
            permissionRequestStartedAt = SystemClock.elapsedRealtime()
            try {
                notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
            } catch (_: Throwable) {
                pendingEnableMasterFromPrompt = false
                pendingEnableMasterOnResume = true
                openAppNotificationSettings(context, onShowMessage)
            }
        } else {
            pendingEnableMasterOnResume = true
            onShowMessage("请在系统设置中允许 OIBoard 发送通知")
            openAppNotificationSettings(context, onShowMessage)
        }
    }

    fun openTimePicker(
        initialHour: Int,
        initialMinute: Int,
        onTimeSelected: (Int, Int) -> Unit
    ) {
        activeTimePicker?.dismiss()
        val hostContext = context.findActivity() ?: context
        val themeRes = if (isDark) {
            android.R.style.Theme_Material_Dialog_Alert
        } else {
            android.R.style.Theme_Material_Light_Dialog_Alert
        }
        try {
            val dialog = TimePickerDialog(
                hostContext,
                themeRes,
                { _, pickedHour, pickedMinute ->
                    onTimeSelected(pickedHour, pickedMinute)
                },
                initialHour.coerceIn(0, 23),
                initialMinute.coerceIn(0, 59),
                true
            )
            dialog.setOnDismissListener {
                if (activeTimePicker === dialog) {
                    activeTimePicker = null
                }
            }
            activeTimePicker = dialog
            dialog.show()
        } catch (_: Throwable) {
            onShowMessage("无法打开时间选择器")
        }
    }

    val isMasterChecked = config.masterEnabled && hasNotificationPerm
    val isContestControlsEnabled = isMasterChecked && config.contestEnabled
    val anyMistakeContentEnabled = config.mistakeDueTodayEnabled || config.mistakeThreeDaysEnabled
    val accentAmber = if (isDark) Color(0xFFFBBF24) else Color(0xFFD97706)
    val greenColor = if (isDark) Color(0xFF39D353) else Color(0xFF15803D)
    val dividerColor = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.55f)

    val masterSubtitle = when {
        !hasNotificationPerm -> "需开启系统通知权限后方可接收提醒"
        !config.masterEnabled -> "已暂停所有比赛与错题定时通知"
        else -> "按日程轻量唤醒投递，零常驻后台"
    }

    val mistakeSlots = listOf(
        MistakeSlotSpec(
            label = "上午",
            enabled = config.morningEnabled,
            hour = config.morningHour,
            minute = config.morningMinute,
            onToggle = { checked -> onUpdateConfig { it.copy(morningEnabled = checked) } },
            onTimePicked = { h, m -> onUpdateConfig { it.copy(morningHour = h, morningMinute = m) } }
        ),
        MistakeSlotSpec(
            label = "下午",
            enabled = config.afternoonEnabled,
            hour = config.afternoonHour,
            minute = config.afternoonMinute,
            onToggle = { checked -> onUpdateConfig { it.copy(afternoonEnabled = checked) } },
            onTimePicked = { h, m -> onUpdateConfig { it.copy(afternoonHour = h, afternoonMinute = m) } }
        ),
        MistakeSlotSpec(
            label = "晚上",
            enabled = config.eveningEnabled,
            hour = config.eveningHour,
            minute = config.eveningMinute,
            onToggle = { checked -> onUpdateConfig { it.copy(eveningEnabled = checked) } },
            onTimePicked = { h, m -> onUpdateConfig { it.copy(eveningHour = h, eveningMinute = m) } }
        )
    )

    TactileGlassCard(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 20.dp
    ) {
        Column(
            modifier = Modifier.padding(18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // 标题栏 + 总开关
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.weight(1f)
                ) {
                    TactileIconBadge(
                        icon = Icons.Outlined.NotificationsActive,
                        tint = accentAmber,
                        size = 28.dp,
                        iconSize = 15.dp
                    )
                    Column {
                        Text(
                            text = "消息通知",
                            fontSize = 17.sp,
                            fontWeight = FontWeight.Bold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        Spacer(modifier = Modifier.height(1.dp))
                        Text(
                            text = masterSubtitle,
                            fontSize = 11.sp,
                            color = if (!hasNotificationPerm) {
                                MaterialTheme.colorScheme.error
                            } else {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            }
                        )
                    }
                }

                Spacer(modifier = Modifier.width(8.dp))

                Switch(
                    checked = isMasterChecked,
                    onCheckedChange = ::handleMasterSwitchChange
                )
            }

            // 1. 比赛开赛前 6 小时提醒
            TactileRecessedWell(
                modifier = Modifier
                    .fillMaxWidth()
                    .alpha(if (isMasterChecked) 1f else 0.62f),
                cornerRadius = 14.dp
            ) {
                Column(
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.EmojiEvents,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.size(18.dp)
                            )
                            Column {
                                Text(
                                    text = "比赛开赛前 6 小时提醒",
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.onSurface
                                )
                                Text(
                                    text = "提前 6 小时通知所选平台的近期比赛",
                                    fontSize = 11.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }

                        Spacer(modifier = Modifier.width(8.dp))

                        Switch(
                            checked = config.contestEnabled,
                            enabled = isMasterChecked,
                            onCheckedChange = { enabled ->
                                onUpdateConfig { it.copy(contestEnabled = enabled) }
                            }
                        )
                    }

                    FlowRow(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        CONTEST_PLATFORM_OPTIONS.forEach { option ->
                            val isSelected = option.id in config.contestPlatforms
                            FilterChip(
                                selected = isSelected,
                                enabled = isContestControlsEnabled,
                                onClick = {
                                    onUpdateConfig { current ->
                                        val nextPlatforms = if (option.id in current.contestPlatforms) {
                                            current.contestPlatforms - option.id
                                        } else {
                                            current.contestPlatforms + option.id
                                        }
                                        current.copy(contestPlatforms = nextPlatforms)
                                    }
                                },
                                label = {
                                    Text(
                                        text = option.label,
                                        fontSize = 12.sp,
                                        fontWeight = if (isSelected) FontWeight.Bold else FontWeight.Normal
                                    )
                                },
                                leadingIcon = if (isSelected) {
                                    {
                                        Icon(
                                            imageVector = Icons.Outlined.Check,
                                            contentDescription = null,
                                            modifier = Modifier.size(14.dp)
                                        )
                                    }
                                } else {
                                    null
                                },
                                shape = RoundedCornerShape(12.dp),
                                colors = FilterChipDefaults.filterChipColors(
                                    selectedContainerColor = MaterialTheme.colorScheme.primaryContainer,
                                    selectedLabelColor = MaterialTheme.colorScheme.onPrimaryContainer,
                                    selectedLeadingIconColor = MaterialTheme.colorScheme.onPrimaryContainer,
                                    containerColor = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f),
                                    labelColor = MaterialTheme.colorScheme.onSurfaceVariant
                                ),
                                border = null
                            )
                        }
                    }

                    if (isContestControlsEnabled && config.contestPlatforms.isEmpty()) {
                        Text(
                            text = "未选择任何平台，比赛提醒暂不触发",
                            fontSize = 11.sp,
                            color = MaterialTheme.colorScheme.error
                        )
                    }
                }
            }

            // 2. 每日错题提醒
            TactileRecessedWell(
                modifier = Modifier
                    .fillMaxWidth()
                    .alpha(if (isMasterChecked) 1f else 0.62f),
                cornerRadius = 14.dp
            ) {
                Column(
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.AssignmentLate,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.secondary,
                            modifier = Modifier.size(18.dp)
                        )
                        Text(
                            text = "每日错题提醒",
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                    }

                    NotificationToggleRow(
                        title = "今日到期错题",
                        subtitle = "提醒今日到期但尚未完成复习的错题数量",
                        checked = config.mistakeDueTodayEnabled,
                        enabled = isMasterChecked,
                        onCheckedChange = { checked ->
                            onUpdateConfig { it.copy(mistakeDueTodayEnabled = checked) }
                        }
                    )

                    NotificationToggleRow(
                        title = "未来 3 天错题安排",
                        subtitle = "提前预告未来 3 天内待复习错题负荷",
                        checked = config.mistakeThreeDaysEnabled,
                        enabled = isMasterChecked,
                        onCheckedChange = { checked ->
                            onUpdateConfig { it.copy(mistakeThreeDaysEnabled = checked) }
                        }
                    )

                    if (isMasterChecked && !anyMistakeContentEnabled) {
                        Text(
                            text = "请至少开启一项错题提醒内容，定时时段才会生效",
                            fontSize = 11.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }

                    HorizontalDivider(color = dividerColor)

                    Text(
                        text = "每日提醒时段（点击时间胶囊修改）",
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Medium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )

                    mistakeSlots.forEach { slot ->
                        MistakeTimeSlotRow(
                            label = slot.label,
                            enabled = slot.enabled,
                            switchInteractive = isMasterChecked && anyMistakeContentEnabled,
                            timeClickable = isMasterChecked,
                            hour = slot.hour,
                            minute = slot.minute,
                            onCheckedChange = slot.onToggle,
                            onPickTime = {
                                openTimePicker(slot.hour, slot.minute, slot.onTimePicked)
                            }
                        )
                    }
                }
            }

            // 3. 小米 HyperOS 权限自检区
            TactileRecessedWell(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 14.dp
            ) {
                Column(modifier = Modifier.padding(vertical = 6.dp)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.VerifiedUser,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.size(16.dp)
                        )
                        Text(
                            text = "系统权限自检（HyperOS 推荐配置）",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                    }

                    HorizontalDivider(
                        color = dividerColor,
                        modifier = Modifier.padding(horizontal = 14.dp)
                    )

                    PermissionCheckRow(
                        icon = Icons.Outlined.Notifications,
                        title = "通知权限",
                        subtitle = if (hasNotificationPerm) {
                            "已授权 · 建议在系统页内开启「悬浮通知」与「锁屏通知」"
                        } else {
                            "点击前往系统设置开启通知，并勾选「悬浮通知」与「锁屏通知」"
                        },
                        statusText = if (hasNotificationPerm) "已开启" else "未授权",
                        statusColor = if (hasNotificationPerm) greenColor else MaterialTheme.colorScheme.error,
                        statusContainerColor = if (hasNotificationPerm) {
                            greenColor.copy(alpha = 0.14f)
                        } else {
                            MaterialTheme.colorScheme.error.copy(alpha = 0.14f)
                        },
                        onClick = { openAppNotificationSettings(context, onShowMessage) }
                    )

                    HorizontalDivider(
                        color = dividerColor,
                        modifier = Modifier.padding(horizontal = 14.dp)
                    )

                    PermissionCheckRow(
                        icon = Icons.Outlined.Timer,
                        title = "精确触发权限",
                        subtitle = if (canExactAlarm) {
                            "已允许按设定时刻精准触发本地定时通知"
                        } else {
                            "未开启时系统可能延迟投递定时通知，点击前往授权精准触发"
                        },
                        statusText = if (canExactAlarm) "已授权" else "建议开启",
                        statusColor = if (canExactAlarm) greenColor else accentAmber,
                        statusContainerColor = if (canExactAlarm) {
                            greenColor.copy(alpha = 0.14f)
                        } else {
                            accentAmber.copy(alpha = 0.15f)
                        },
                        onClick = { openExactAlarmSettings(context, onShowMessage) }
                    )

                    HorizontalDivider(
                        color = dividerColor,
                        modifier = Modifier.padding(horizontal = 14.dp)
                    )

                    PermissionCheckRow(
                        icon = Icons.Outlined.BatteryChargingFull,
                        title = "电池策略无限制",
                        subtitle = if (isBatteryUnrestricted) {
                            "已忽略电池优化，息屏待机后仍可按时投递通知"
                        } else {
                            "建议在省电策略中设为「无限制」，避免 HyperOS 冻结后台唤醒"
                        },
                        statusText = if (isBatteryUnrestricted) "无限制" else "受省电限制",
                        statusColor = if (isBatteryUnrestricted) greenColor else accentAmber,
                        statusContainerColor = if (isBatteryUnrestricted) {
                            greenColor.copy(alpha = 0.14f)
                        } else {
                            accentAmber.copy(alpha = 0.15f)
                        },
                        onClick = { openBatteryOptimizationSettings(context, onShowMessage) }
                    )
                }
            }

            // 4. 一键实测按钮行
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = "实测真实通知链路（拉取真实摘要并立即发送本地通知）",
                    fontSize = 11.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    OutlinedButton(
                        onClick = {
                            activeTestTarget = NotificationTestTarget.CONTEST
                            onTestContestNotification()
                        },
                        enabled = !isTestingNotification,
                        shape = RoundedCornerShape(12.dp),
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 10.dp),
                        modifier = Modifier.weight(1f)
                    ) {
                        if (isTestingNotification && activeTestTarget == NotificationTestTarget.CONTEST) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(14.dp),
                                strokeWidth = 2.dp
                            )
                        } else {
                            Icon(
                                imageVector = Icons.Outlined.EmojiEvents,
                                contentDescription = null,
                                modifier = Modifier.size(15.dp)
                            )
                        }
                        Spacer(modifier = Modifier.width(6.dp))
                        Text(
                            text = "测试比赛提醒",
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            softWrap = false,
                            overflow = TextOverflow.Ellipsis
                        )
                    }

                    OutlinedButton(
                        onClick = {
                            activeTestTarget = NotificationTestTarget.MISTAKE
                            onTestMistakeNotification()
                        },
                        enabled = !isTestingNotification,
                        shape = RoundedCornerShape(12.dp),
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 10.dp),
                        modifier = Modifier.weight(1f)
                    ) {
                        if (isTestingNotification && activeTestTarget == NotificationTestTarget.MISTAKE) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(14.dp),
                                strokeWidth = 2.dp
                            )
                        } else {
                            Icon(
                                imageVector = Icons.Outlined.AssignmentLate,
                                contentDescription = null,
                                modifier = Modifier.size(15.dp)
                            )
                        }
                        Spacer(modifier = Modifier.width(6.dp))
                        Text(
                            text = "测试错题提醒",
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            softWrap = false,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun NotificationToggleRow(
    title: String,
    subtitle: String,
    checked: Boolean,
    enabled: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.onSurface
            )
            Text(
                text = subtitle,
                fontSize = 11.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Spacer(modifier = Modifier.width(8.dp))
        Switch(
            checked = checked,
            enabled = enabled,
            onCheckedChange = onCheckedChange
        )
    }
}

@Composable
private fun MistakeTimeSlotRow(
    label: String,
    enabled: Boolean,
    switchInteractive: Boolean,
    timeClickable: Boolean,
    hour: Int,
    minute: Int,
    onCheckedChange: (Boolean) -> Unit,
    onPickTime: () -> Unit
) {
    val activeVisual = enabled && switchInteractive
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Text(
                text = label,
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.onSurface
            )

            Surface(
                shape = RoundedCornerShape(8.dp),
                color = MaterialTheme.colorScheme.primaryContainer.copy(
                    alpha = if (activeVisual) 0.85f else 0.4f
                ),
                border = BorderStroke(
                    width = 0.5.dp,
                    color = MaterialTheme.colorScheme.primary.copy(
                        alpha = if (activeVisual) 0.35f else 0.14f
                    )
                ),
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(enabled = timeClickable, onClick = onPickTime)
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Schedule,
                        contentDescription = "修改提醒时间",
                        tint = MaterialTheme.colorScheme.onPrimaryContainer.copy(
                            alpha = if (activeVisual) 1f else 0.68f
                        ),
                        modifier = Modifier.size(13.dp)
                    )
                    Text(
                        text = formatTimeText(hour, minute),
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        fontFamily = FontFamily.Monospace,
                        color = MaterialTheme.colorScheme.onPrimaryContainer.copy(
                            alpha = if (activeVisual) 1f else 0.68f
                        )
                    )
                }
            }
        }

        Switch(
            checked = enabled,
            enabled = switchInteractive,
            onCheckedChange = onCheckedChange
        )
    }
}

@Composable
private fun PermissionCheckRow(
    icon: ImageVector,
    title: String,
    subtitle: String,
    statusText: String,
    statusColor: Color,
    statusContainerColor: Color,
    onClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(18.dp)
        )

        Column(modifier = Modifier.weight(1f)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text(
                    text = title,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurface
                )
                Surface(
                    shape = RoundedCornerShape(6.dp),
                    color = statusContainerColor
                ) {
                    Text(
                        text = statusText,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        color = statusColor,
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                        maxLines = 1,
                        softWrap = false
                    )
                }
            }
            Spacer(modifier = Modifier.height(2.dp))
            Text(
                text = subtitle,
                fontSize = 11.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }

        Icon(
            imageVector = Icons.AutoMirrored.Outlined.ArrowForwardIos,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(12.dp)
        )
    }
}

private fun formatTimeText(hour: Int, minute: Int): String {
    return String.format(Locale.CHINA, "%02d:%02d", hour.coerceIn(0, 23), minute.coerceIn(0, 59))
}

private fun isIgnoringBatteryOptimizations(context: Context): Boolean {
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
        val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        powerManager?.isIgnoringBatteryOptimizations(context.packageName) ?: false
    } else {
        true
    }
}

private fun openAppNotificationSettings(
    context: Context,
    onFailed: (String) -> Unit
) {
    val packageUri = Uri.parse("package:${context.packageName}")
    val primary = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        putExtra("app_package", context.packageName)
        putExtra("app_uid", context.applicationInfo.uid)
    }
    val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri)
    startSettingsWithFallbacks(context, listOf(primary, fallback), onFailed)
}

private fun openExactAlarmSettings(
    context: Context,
    onFailed: (String) -> Unit
) {
    val packageUri = Uri.parse("package:${context.packageName}")
    val candidates = buildList {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            add(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply { data = packageUri })
            add(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM))
        }
        add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri))
    }
    startSettingsWithFallbacks(context, candidates, onFailed)
}

private fun openBatteryOptimizationSettings(
    context: Context,
    onFailed: (String) -> Unit
) {
    val packageUri = Uri.parse("package:${context.packageName}")
    val candidates = buildList {
        add(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        add(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply { data = packageUri })
        add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri))
    }
    startSettingsWithFallbacks(context, candidates, onFailed)
}

private fun startSettingsWithFallbacks(
    context: Context,
    intents: List<Intent>,
    onFailed: (String) -> Unit
) {
    val activity = context.findActivity()
    for (intent in intents) {
        try {
            if (activity == null) {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            } else {
                activity.startActivity(intent)
            }
            return
        } catch (_: Throwable) {
        }
    }
    onFailed("无法打开系统设置页，请手动前往系统设置检查权限")
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
