package com.oiboard.app.ui.settings

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.oiboard.app.data.local.AppCacheManager
import com.oiboard.app.data.local.CacheTarget
import com.oiboard.app.data.local.UserPreferencesRepository
import com.oiboard.app.data.model.AccountItemDto
import com.oiboard.app.data.model.AddAccountRequest
import com.oiboard.app.data.model.ApiResult
import com.oiboard.app.data.model.ChangePasswordRequest
import com.oiboard.app.data.model.UpdateAccountRequest
import com.oiboard.app.data.model.VerifyAccountRequest
import com.oiboard.app.data.model.VerifyAccountResponse
import com.oiboard.app.data.repository.SettingsRepository
import com.oiboard.app.notification.NotificationConfig
import com.oiboard.app.notification.NotificationPrefsStore
import com.oiboard.app.notification.NotificationSyncCoordinator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

data class SettingsUiState(
    val isLoading: Boolean = false,
    val accounts: List<AccountItemDto> = emptyList(),
    val httpProxy: String = "",
    val isAnimationEnabled: Boolean = true,
    val notificationConfig: NotificationConfig = NotificationConfig(),
    val isTestingNotification: Boolean = false,
    // 弹窗状态
    val pendingDeleteAccount: AccountItemDto? = null,
    val pendingSetPrimary: AccountItemDto? = null,
    val showChangePasswordDialog: Boolean = false,
    val showAccountFormDialog: Boolean = false,
    val editingAccount: AccountItemDto? = null,
    val verifyResult: VerifyAccountResponse? = null,
    val isVerifying: Boolean = false,
    val actionMessage: String? = null
)

class SettingsViewModel(
    private val repository: SettingsRepository,
    private val prefs: UserPreferencesRepository,
    appContext: Context
) : ViewModel() {

    private val appContext: Context = appContext.applicationContext
    private val _uiState = MutableStateFlow(SettingsUiState())
    val uiState: StateFlow<SettingsUiState> = _uiState.asStateFlow()
    private val notificationOpMutex = Mutex()

    @Volatile
    private var hasLocalNotificationEdit = false

    companion object {
        fun provideFactory(
            repository: SettingsRepository,
            prefs: UserPreferencesRepository,
            appContext: Context
        ): ViewModelProvider.Factory =
            object : ViewModelProvider.Factory {
                @Suppress("UNCHECKED_CAST")
                override fun <T : ViewModel> create(modelClass: Class<T>): T {
                    return SettingsViewModel(repository, prefs, appContext.applicationContext) as T
                }
            }
    }

    init {
        loadData()
        observeAnimationPreference()
        loadNotificationConfig()
    }

    private fun loadNotificationConfig() {
        viewModelScope.launch {
            val loaded = withContext(Dispatchers.IO) {
                notificationOpMutex.withLock {
                    NotificationPrefsStore(appContext).loadConfig()
                }
            }
            _uiState.update { state ->
                if (hasLocalNotificationEdit) state else state.copy(notificationConfig = loaded)
            }
        }
    }

    fun updateNotificationConfig(transform: (NotificationConfig) -> NotificationConfig) {
        hasLocalNotificationEdit = true
        _uiState.update { state ->
            state.copy(notificationConfig = transform(state.notificationConfig))
        }

        viewModelScope.launch {
            withContext(Dispatchers.IO) {
                notificationOpMutex.withLock {
                    val latestConfig = _uiState.value.notificationConfig
                    val store = NotificationPrefsStore(appContext)
                    if (latestConfig.masterEnabled && store.getNotifyToken().isNullOrBlank()) {
                        store.saveConfig(latestConfig)
                        if (ensureNotifyTokenIfLoggedIn()) {
                            return@withLock
                        }
                    }
                    NotificationSyncCoordinator.onConfigUpdated(appContext, latestConfig)
                }
            }
        }
    }

    fun refreshNotificationSchedules() {
        viewModelScope.launch {
            withContext(Dispatchers.IO) {
                notificationOpMutex.withLock {
                    val store = NotificationPrefsStore(appContext)
                    if (store.getNotifyToken().isNullOrBlank()) {
                        if (ensureNotifyTokenIfLoggedIn()) {
                            return@withLock
                        }
                    }
                    NotificationSyncCoordinator.restoreSchedulesFromCache(appContext)
                }
            }
        }
    }

    fun testContestNotification() {
        runNotificationTest {
            NotificationSyncCoordinator.triggerTestContestNotification(appContext)
        }
    }

    fun testMistakeNotification() {
        runNotificationTest {
            NotificationSyncCoordinator.triggerTestMistakeNotification(appContext)
        }
    }

    private fun runNotificationTest(block: suspend () -> String) {
        if (_uiState.value.isTestingNotification) return
        _uiState.update { it.copy(isTestingNotification = true) }

        viewModelScope.launch {
            val message = try {
                withContext(Dispatchers.IO) {
                    notificationOpMutex.withLock {
                        val store = NotificationPrefsStore(appContext)
                        if (store.getNotifyToken().isNullOrBlank()) {
                            ensureNotifyTokenIfLoggedIn()
                        }
                        block()
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                "测试通知发送失败：${e.message ?: "未知错误"}"
            }
            _uiState.update {
                it.copy(
                    isTestingNotification = false,
                    actionMessage = message
                )
            }
        }
    }

    private suspend fun ensureNotifyTokenIfLoggedIn(): Boolean {
        val sessionToken = prefs.currentToken ?: prefs.getOrRestoreToken()
        val serverUrl = prefs.serverUrlFlow.first()
        if (sessionToken.isNullOrBlank() || serverUrl.isBlank()) {
            return false
        }
        NotificationSyncCoordinator.onLoggedInOrAppOpened(
            context = appContext,
            serverUrl = serverUrl,
            sessionToken = sessionToken
        )
        return true
    }

    fun showActionMessage(message: String) {
        _uiState.update { it.copy(actionMessage = message) }
    }

    private fun observeAnimationPreference() {
        viewModelScope.launch {
            prefs.animationEnabledFlow.collect { enabled ->
                _uiState.update { it.copy(isAnimationEnabled = enabled) }
            }
        }
    }

    fun toggleAnimation(enabled: Boolean) {
        viewModelScope.launch {
            prefs.saveAnimationEnabled(enabled)
        }
    }

    fun loadData() {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true) }

            // 1. 获取账号列表
            val accRes = repository.getAccounts()
            val accounts = if (accRes is ApiResult.Success) accRes.data.accounts else emptyList()

            // 2. 获取配置（仅读取出站代理供账号连通性测试使用）
            val setRes = repository.getSettings()
            var proxy = ""
            if (setRes is ApiResult.Success) {
                proxy = setRes.data.configs["http_proxy"] ?: ""
            }

            _uiState.update {
                it.copy(
                    isLoading = false,
                    accounts = accounts,
                    httpProxy = proxy
                )
            }
        }
    }

    // 账号增改弹窗控制
    fun openAccountForm(account: AccountItemDto? = null) {
        _uiState.update {
            it.copy(
                showAccountFormDialog = true,
                editingAccount = account,
                verifyResult = null
            )
        }
    }

    fun dismissAccountForm() {
        _uiState.update {
            it.copy(
                showAccountFormDialog = false,
                editingAccount = null,
                verifyResult = null
            )
        }
    }

    // 保存账号（添加或修改）
    fun saveAccount(platform: String, handle: String, cookie: String, alias: String, isPrimary: Boolean) {
        val editing = _uiState.value.editingAccount
        dismissAccountForm()

        viewModelScope.launch {
            if (editing != null) {
                val req = UpdateAccountRequest(
                    handle = handle.trim(),
                    cookie = cookie.trim(),
                    alias = alias.trim(),
                    is_primary = isPrimary
                )
                when (val res = repository.updateAccount(editing.id, req)) {
                    is ApiResult.Success -> {
                        _uiState.update { it.copy(actionMessage = "账号已更新") }
                        loadData()
                        AppCacheManager.invalidate(CacheTarget.OVERVIEW, CacheTarget.SUBMISSIONS, CacheTarget.CONTESTS)
                    }
                    is ApiResult.Error -> {
                        _uiState.update { it.copy(actionMessage = res.message) }
                    }
                    is ApiResult.NetworkError -> {
                        _uiState.update { it.copy(actionMessage = "更新失败: 网络错误") }
                    }
                }
            } else {
                val req = AddAccountRequest(
                    platform = platform.trim(),
                    handle = handle.trim(),
                    cookie = cookie.trim(),
                    alias = alias.trim(),
                    is_primary = isPrimary
                )
                when (val res = repository.addAccount(req)) {
                    is ApiResult.Success -> {
                        _uiState.update { it.copy(actionMessage = "账号已绑定") }
                        loadData()
                        AppCacheManager.invalidate(CacheTarget.OVERVIEW, CacheTarget.SUBMISSIONS, CacheTarget.CONTESTS)
                    }
                    is ApiResult.Error -> {
                        _uiState.update { it.copy(actionMessage = res.message) }
                    }
                    is ApiResult.NetworkError -> {
                        _uiState.update { it.copy(actionMessage = "绑定失败: 网络错误") }
                    }
                }
            }
        }
    }

    // 测试连通性
    fun verifyAccount(platform: String, handle: String, cookie: String, proxy: String) {
        _uiState.update { it.copy(isVerifying = true, verifyResult = null) }
        viewModelScope.launch {
            val req = VerifyAccountRequest(
                platform = platform.trim(),
                handle = handle.trim(),
                cookie = cookie.trim(),
                http_proxy = proxy.trim()
            )
            when (val res = repository.verifyAccount(req)) {
                is ApiResult.Success -> {
                    _uiState.update { it.copy(isVerifying = false, verifyResult = res.data) }
                }
                is ApiResult.Error -> {
                    _uiState.update {
                        it.copy(
                            isVerifying = false,
                            verifyResult = VerifyAccountResponse(valid = false, message = res.message)
                        )
                    }
                }
                is ApiResult.NetworkError -> {
                    _uiState.update {
                        it.copy(
                            isVerifying = false,
                            verifyResult = VerifyAccountResponse(valid = false, message = "验证失败: 网络错误")
                        )
                    }
                }
            }
        }
    }

    // 设为主账号（二次确认）
    fun requestSetPrimary(account: AccountItemDto) {
        _uiState.update { it.copy(pendingSetPrimary = account) }
    }

    fun dismissSetPrimary() {
        _uiState.update { it.copy(pendingSetPrimary = null) }
    }

    fun confirmSetPrimary() {
        val account = _uiState.value.pendingSetPrimary ?: return
        _uiState.update { it.copy(pendingSetPrimary = null) }

        viewModelScope.launch {
            when (val res = repository.setPrimaryAccount(account.id)) {
                is ApiResult.Success -> {
                    _uiState.update { it.copy(actionMessage = "已设为主账号") }
                    loadData()
                    AppCacheManager.invalidate(CacheTarget.OVERVIEW, CacheTarget.SUBMISSIONS, CacheTarget.CONTESTS)
                }
                is ApiResult.Error -> {
                    _uiState.update { it.copy(actionMessage = res.message) }
                }
                is ApiResult.NetworkError -> {
                    _uiState.update { it.copy(actionMessage = "设置失败: 网络错误") }
                }
            }
        }
    }



    // 删除账号（二次确认）
    fun requestDeleteAccount(account: AccountItemDto) {
        _uiState.update { it.copy(pendingDeleteAccount = account) }
    }

    fun dismissDeleteAccount() {
        _uiState.update { it.copy(pendingDeleteAccount = null) }
    }

    fun confirmDeleteAccount() {
        val account = _uiState.value.pendingDeleteAccount ?: return
        _uiState.update { it.copy(pendingDeleteAccount = null) }

        viewModelScope.launch {
            when (val res = repository.deleteAccount(account.id)) {
                is ApiResult.Success -> {
                    _uiState.update { it.copy(actionMessage = "已移除平台账号") }
                    loadData()
                    AppCacheManager.invalidate(CacheTarget.OVERVIEW, CacheTarget.SUBMISSIONS, CacheTarget.CONTESTS)
                }
                is ApiResult.Error -> {
                    _uiState.update { it.copy(actionMessage = res.message) }
                }
                is ApiResult.NetworkError -> {
                    _uiState.update { it.copy(actionMessage = "移除失败: 网络错误") }
                }
            }
        }
    }

    // 修改密码（二次确认）
    fun showChangePasswordDialog(show: Boolean) {
        _uiState.update { it.copy(showChangePasswordDialog = show) }
    }

    fun submitChangePassword(oldPass: String, newPass: String) {
        _uiState.update { it.copy(showChangePasswordDialog = false) }
        viewModelScope.launch {
            val req = ChangePasswordRequest(old_password = oldPass, new_password = newPass)
            when (val res = repository.changePassword(req)) {
                is ApiResult.Success -> {
                    // 修改密码成功后，同步更新或清除已保存的密码
                    val (user, pass, rem) = prefs.getSavedCredentials()
                    if (rem && pass != null) {
                        prefs.saveCredentials(user, newPass, true)
                    } else {
                        prefs.clearSavedPassword()
                    }
                    _uiState.update { it.copy(actionMessage = "密码修改成功") }
                }
                is ApiResult.Error -> {
                    _uiState.update { it.copy(actionMessage = res.message) }
                }
                is ApiResult.NetworkError -> {
                    _uiState.update { it.copy(actionMessage = "修改失败: 网络错误") }
                }
            }
        }
    }

    fun clearSavedPassword() {
        viewModelScope.launch {
            prefs.clearSavedPassword()
            _uiState.update { it.copy(actionMessage = "已清除本地记住的密码") }
        }
    }

    fun clearActionMessage() {
        _uiState.update { it.copy(actionMessage = null) }
    }
}
