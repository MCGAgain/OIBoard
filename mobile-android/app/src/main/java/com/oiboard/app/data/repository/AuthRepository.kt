package com.oiboard.app.data.repository

import android.content.Context
import com.oiboard.app.data.local.UserPreferencesRepository
import com.oiboard.app.data.model.ApiResult
import com.oiboard.app.data.model.AuthResponse
import com.oiboard.app.data.model.CaptchaResponse
import com.oiboard.app.data.model.LoginRequest
import com.oiboard.app.data.model.RegisterRequest
import com.oiboard.app.data.model.UserDto
import com.oiboard.app.data.remote.AuthApi
import com.oiboard.app.notification.NotificationHttpClient
import com.oiboard.app.notification.NotificationSyncCoordinator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

sealed interface AuthState {
    object Loading : AuthState
    object LoggedOut : AuthState
    data class LoggedIn(val user: UserDto, val serverUrl: String) : AuthState
}

class AuthRepository(
    private val authApi: AuthApi,
    private val prefs: UserPreferencesRepository,
    private val externalScope: CoroutineScope,
    appContext: Context
) {
    private val appContext = appContext.applicationContext
    private val _authState = MutableStateFlow<AuthState>(AuthState.Loading)
    val authState: StateFlow<AuthState> = _authState.asStateFlow()

    init {
        checkSession()
    }

    fun checkSession() {
        externalScope.launch(Dispatchers.IO) {
            // 通过挂起函数直接等待 DataStore 解密读取完成，避免冷启动时序导致的误判登出
            val token = prefs.getOrRestoreToken()
            val serverUrl = prefs.serverUrlFlow.first()

            if (token.isNullOrBlank()) {
                _authState.value = AuthState.LoggedOut
                return@launch
            }

            when (val result = authApi.getMe()) {
                is ApiResult.Success -> {
                    _authState.value = AuthState.LoggedIn(result.data, serverUrl)
                    externalScope.launch(Dispatchers.IO) {
                        try {
                            NotificationSyncCoordinator.onLoggedInOrAppOpened(
                                context = appContext,
                                serverUrl = serverUrl,
                                sessionToken = token
                            )
                        } catch (_: Exception) {
                        }
                    }
                }
                is ApiResult.Error -> {
                    if (result.code == 401) {
                        // 主会话 7 天被动 401 过期仅清理主登录态，严格保留 notify_token 与定时通知
                        prefs.clearSession()
                        _authState.value = AuthState.LoggedOut
                    } else {
                        // 遇到非 401 的网络或服务端异常，保留本地会话，避免误退出
                        val cachedUsername = prefs.usernameFlow.first() ?: "在线用户"
                        _authState.value = AuthState.LoggedIn(
                            UserDto(id = 0, username = cachedUsername),
                            serverUrl
                        )
                    }
                }
                is ApiResult.NetworkError -> {
                    val cachedUsername = prefs.usernameFlow.first() ?: "离线用户"
                    _authState.value = AuthState.LoggedIn(
                        UserDto(id = 0, username = cachedUsername),
                        serverUrl
                    )
                    externalScope.launch(Dispatchers.IO) {
                        try {
                            NotificationSyncCoordinator.restoreSchedulesFromCache(appContext)
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                        }
                    }
                }
            }
        }
    }

    suspend fun getCaptcha(): ApiResult<CaptchaResponse> {
        return authApi.getCaptcha()
    }

    suspend fun login(
        req: LoginRequest
    ): ApiResult<AuthResponse> {
        val result = authApi.login(req)
        if (result is ApiResult.Success) {
            val data = result.data
            val token = data.token
            val user = data.user
            if (!token.isNullOrBlank() && user != null) {
                val serverUrl = prefs.serverUrlFlow.first()
                prefs.saveSession(token, user.id, user.username)
                _authState.value = AuthState.LoggedIn(user, serverUrl)
                externalScope.launch(Dispatchers.IO) {
                    try {
                        NotificationSyncCoordinator.onLoggedInOrAppOpened(
                            context = appContext,
                            serverUrl = serverUrl,
                            sessionToken = token
                        )
                    } catch (_: Exception) {
                    }
                }
            }
        }
        return result
    }

    suspend fun register(
        req: RegisterRequest
    ): ApiResult<AuthResponse> {
        val result = authApi.register(req)
        if (result is ApiResult.Success) {
            val data = result.data
            val token = data.token
            val user = data.user
            if (!token.isNullOrBlank() && user != null) {
                val serverUrl = prefs.serverUrlFlow.first()
                prefs.saveSession(token, user.id, user.username)
                _authState.value = AuthState.LoggedIn(user, serverUrl)
                externalScope.launch(Dispatchers.IO) {
                    try {
                        NotificationSyncCoordinator.onLoggedInOrAppOpened(
                            context = appContext,
                            serverUrl = serverUrl,
                            sessionToken = token
                        )
                    } catch (_: Exception) {
                    }
                }
            }
        }
        return result
    }

    fun logout(clearSavedPassword: Boolean = false) {
        externalScope.launch(Dispatchers.IO) {
            val serverUrl = try {
                prefs.serverUrlFlow.first().trim().trimEnd('/')
            } catch (_: Exception) {
                prefs.currentServerUrl.trim().trimEnd('/')
            }
            val sessionToken = try {
                prefs.getOrRestoreToken()?.trim()?.takeIf { it.isNotEmpty() }
            } catch (_: Exception) {
                prefs.currentToken?.trim()?.takeIf { it.isNotEmpty() }
            }

            // 1. 立即执行本地通知清理与会话退出，不等待网络往返
            val oldNotifyToken = try {
                NotificationSyncCoordinator.clearLocalAuthAndAlarms(appContext)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }

            try {
                if (clearSavedPassword) {
                    prefs.clearSavedPassword()
                }
                prefs.clearSession()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
            }

            _authState.value = AuthState.LoggedOut

            // 2. 后台按顺序吊销 notify_token（此时服务端 session 仍有效）再注销主会话
            externalScope.launch(Dispatchers.IO) {
                try {
                    if (!oldNotifyToken.isNullOrBlank() || !sessionToken.isNullOrBlank()) {
                        NotificationHttpClient.revokeNotifyToken(
                            serverUrl = serverUrl,
                            notifyToken = oldNotifyToken,
                            sessionToken = sessionToken
                        )
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                }

                try {
                    if (!sessionToken.isNullOrBlank()) {
                        authApi.logout(sessionToken = sessionToken, serverUrl = serverUrl)
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                }
            }
        }
    }

    fun handleUnauthorized() {
        externalScope.launch(Dispatchers.IO) {
            // 被动 401 会话过期不触碰 NotificationSyncCoordinator，保持长效通知持续运行
            prefs.clearSession()
            _authState.value = AuthState.LoggedOut
        }
    }

    suspend fun updateServerUrl(newUrl: String) {
        val cleanNewUrl = newUrl.trim().trimEnd('/')
        if (cleanNewUrl.isEmpty()) return

        val oldUrl = try {
            prefs.serverUrlFlow.first().trim().trimEnd('/')
        } catch (_: Exception) {
            prefs.currentServerUrl.trim().trimEnd('/')
        }
        val sessionToken = try {
            prefs.getOrRestoreToken()
        } catch (_: Exception) {
            prefs.currentToken
        }

        prefs.saveServerUrl(cleanNewUrl)
        val currentState = _authState.value
        if (currentState is AuthState.LoggedIn) {
            _authState.value = currentState.copy(serverUrl = cleanNewUrl)
        }

        if (cleanNewUrl != oldUrl) {
            externalScope.launch(Dispatchers.IO) {
                try {
                    NotificationSyncCoordinator.onExplicitLogoutOrServerChanged(
                        context = appContext,
                        oldServerUrl = oldUrl,
                        sessionToken = sessionToken
                    )
                } catch (_: Exception) {
                }
            }
        }
    }
}
