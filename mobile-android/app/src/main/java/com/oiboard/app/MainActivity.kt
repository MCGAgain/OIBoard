package com.oiboard.app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.oiboard.app.data.local.AppThemeMode
import com.oiboard.app.data.repository.AuthState
import com.oiboard.app.notification.NotificationHelper
import com.oiboard.app.notification.NotificationPrefsStore
import com.oiboard.app.notification.NotificationSyncCoordinator
import com.oiboard.app.ui.auth.AuthViewModel
import com.oiboard.app.ui.auth.LoginScreen
import com.oiboard.app.ui.components.OIBoardAmbientBackdrop
import com.oiboard.app.ui.navigation.MainScreen
import com.oiboard.app.ui.theme.LocalAnimationsEnabled
import com.oiboard.app.ui.theme.OIBoardTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {

    private val pendingTabFlow = MutableStateFlow<String?>(null)

    private val notificationPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        if (granted) {
            val container = (application as OIBoardApp).container
            lifecycleScope.launch(Dispatchers.IO) {
                try {
                    val appContext = applicationContext
                    val prefs = container.userPreferencesRepository
                    val sessionToken = prefs.currentToken ?: prefs.getOrRestoreToken()
                    val serverUrl = prefs.serverUrlFlow.first()
                    if (!sessionToken.isNullOrBlank()) {
                        NotificationSyncCoordinator.onLoggedInOrAppOpened(
                            context = appContext,
                            serverUrl = serverUrl,
                            sessionToken = sessionToken
                        )
                    } else {
                        NotificationSyncCoordinator.restoreSchedulesFromCache(appContext)
                    }
                } catch (_: Exception) {
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState == null) {
            handleDeepLinkIntent(intent)
        }

        // 刷新率优化：请求同物理分辨率下最高刷新率显示模式（如 120Hz）
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
            try {
                val currentDisplay = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
                    display
                } else {
                    @Suppress("DEPRECATION")
                    windowManager.defaultDisplay
                }
                val modes = currentDisplay?.supportedModes
                val activeMode = currentDisplay?.mode
                if (modes != null && activeMode != null) {
                    val maxRefreshMode = modes
                        .filter { it.physicalWidth == activeMode.physicalWidth && it.physicalHeight == activeMode.physicalHeight }
                        .maxByOrNull { it.refreshRate }
                    if (maxRefreshMode != null && maxRefreshMode.refreshRate > activeMode.refreshRate) {
                        val lp = window.attributes
                        lp.preferredDisplayModeId = maxRefreshMode.modeId
                        window.attributes = lp
                    }
                }
            } catch (_: Exception) {}
        }

        val container = (application as OIBoardApp).container

        setContent {
            val themeMode by container.userPreferencesRepository.themeModeFlow
                .collectAsStateWithLifecycle(initialValue = AppThemeMode.SYSTEM)
            val animPref by container.userPreferencesRepository.animationEnabledFlow
                .collectAsStateWithLifecycle(initialValue = true)
            val animationsEnabled = animPref && !container.userPreferencesRepository.isSystemAnimationDisabled()

            OIBoardTheme(themeMode = themeMode, animationsEnabled = animationsEnabled) {
                val coroutineScope = rememberCoroutineScope()
                val authState by container.authRepository.authState.collectAsStateWithLifecycle()
                val pendingTab by pendingTabFlow.collectAsStateWithLifecycle()
                val animDuration = if (LocalAnimationsEnabled.current) 220 else 0

                val isLoggedIn = authState is AuthState.LoggedIn
                LaunchedEffect(isLoggedIn) {
                    if (isLoggedIn && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        val shouldRequest = withContext(Dispatchers.IO) {
                            val appContext = applicationContext
                            val granted = ContextCompat.checkSelfPermission(
                                appContext,
                                Manifest.permission.POST_NOTIFICATIONS
                            ) == PackageManager.PERMISSION_GRANTED
                            if (granted) return@withContext false

                            val notifyPrefs = appContext.getSharedPreferences(
                                NotificationPrefsStore.PREFS_NAME,
                                Context.MODE_PRIVATE
                            )
                            val alreadyPrompted = notifyPrefs.getBoolean(
                                KEY_POST_NOTIFICATIONS_PROMPTED,
                                false
                            )
                            if (alreadyPrompted) return@withContext false

                            notifyPrefs.edit()
                                .putBoolean(KEY_POST_NOTIFICATIONS_PROMPTED, true)
                                .commit()
                            true
                        }
                        if (shouldRequest) {
                            try {
                                notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                            } catch (_: Exception) {
                            }
                        }
                    }
                }

                AnimatedContent(
                    targetState = authState,
                    contentKey = { it::class },
                    transitionSpec = {
                        (fadeIn(tween(animDuration)) + scaleIn(
                            initialScale = if (animDuration > 0) 0.985f else 1f,
                            animationSpec = tween(animDuration)
                        )) togetherWith fadeOut(tween(animDuration))
                    },
                    label = "AuthStateTransition"
                ) { state ->
                    when (state) {
                        is AuthState.Loading -> {
                            OIBoardAmbientBackdrop {
                                CircularProgressIndicator(
                                    modifier = Modifier
                                        .size(32.dp)
                                        .align(Alignment.Center),
                                    strokeWidth = 3.dp,
                                    color = MaterialTheme.colorScheme.primary
                                )
                            }
                        }
                        is AuthState.LoggedOut -> {
                            val authViewModel: AuthViewModel = viewModel(
                                factory = AuthViewModel.provideFactory(
                                    container.authRepository,
                                    container.userPreferencesRepository
                                )
                            )
                            LoginScreen(
                                viewModel = authViewModel,
                                currentThemeMode = themeMode,
                                onThemeToggle = {
                                    val nextMode = if (themeMode == AppThemeMode.DARK) AppThemeMode.LIGHT else AppThemeMode.DARK
                                    coroutineScope.launch {
                                        container.userPreferencesRepository.saveThemeMode(nextMode)
                                    }
                                }
                            )
                        }
                        is AuthState.LoggedIn -> {
                            MainScreen(
                                statsRepository = container.statsRepository,
                                contestsRepository = container.contestsRepository,
                                submissionsRepository = container.submissionsRepository,
                                mistakesRepository = container.mistakesRepository,
                                settingsRepository = container.settingsRepository,
                                userPreferencesRepository = container.userPreferencesRepository,
                                currentUser = state.user,
                                currentServerUrl = state.serverUrl,
                                currentThemeMode = themeMode,
                                onThemeChange = { newMode ->
                                    coroutineScope.launch {
                                        container.userPreferencesRepository.saveThemeMode(newMode)
                                    }
                                },
                                onSaveServerUrl = { newUrl ->
                                    coroutineScope.launch {
                                        container.authRepository.updateServerUrl(newUrl)
                                    }
                                },
                                onLogout = { clearPassword ->
                                    container.authRepository.logout(clearPassword)
                                },
                                pendingTab = pendingTab,
                                onConsumePendingTab = {
                                    pendingTabFlow.value = null
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleDeepLinkIntent(intent)
    }

    private fun handleDeepLinkIntent(intent: Intent?) {
        val rawTab = intent?.getStringExtra(NotificationHelper.EXTRA_OPEN_TAB)?.trim()
        if (rawTab == NotificationHelper.TAB_CONTESTS || rawTab == NotificationHelper.TAB_MISTAKES) {
            pendingTabFlow.value = rawTab
            intent.removeExtra(NotificationHelper.EXTRA_OPEN_TAB)
        }
    }

    companion object {
        private const val KEY_POST_NOTIFICATIONS_PROMPTED = "post_notifications_prompted"
    }
}
