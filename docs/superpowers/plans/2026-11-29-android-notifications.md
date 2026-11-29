# OIBoard 移动端极致轻量消息通知 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为小米 14（HyperOS 3）上的 OIBoard Android 客户端和 `198.44.63.140:2053` 后端构建零后台常驻、卸载即清理、零新增第三方依赖的消息通知系统，支持赛前 6 小时比赛提醒与每日早/中/晚「今日到期 + 未来 3 天」双口径错题提醒。

**Architecture:** 后端复用现有 FastAPI + SQLite (`oiboard.service`)，新增隔离的只读 `notification_tokens` 表与 `GET /api/notifications/summary`（~500 字节），并在 `scheduler.py` 主循环补齐每 6 小时自动刷新比赛表。Android 端零新增 Gradle 依赖，使用 `AlarmManager.setExactAndAllowWhileIdle`（绝不用 `setAlarmClock`）驱动无 UI 的 `NotificationAlarmReceiver`（`goAsync` + `Dispatchers.IO` + 10s `PARTIAL_WAKE_LOCK` + 原生 `HttpURLConnection`），将配置与 KeyStore 加密 `notify_token` 存于独立 `SharedPreferences`，在设置页提供完整控制、HyperOS 权限引导与一键真机实测。

**Tech Stack:** Python 3 / FastAPI / SQLite / pytest；Android (Kotlin 2.0, Jetpack Compose, `AlarmManager`, `NotificationManagerCompat`, `HttpURLConnection`, `kotlinx.serialization`, Android KeyStore AES-256-GCM)；ADB (小米 14 `4a0ed0e2`)。

**Spec:** [docs/superpowers/specs/2026-11-29-android-notifications-design.md](file:///Users/jj_wong/Program/OIBoard/docs/superpowers/specs/2026-11-29-android-notifications-design.md)

## Global Constraints

- **无后台常驻进程**：禁止 `ForegroundService`、后台常驻 `Service`、WebSocket/SSE 长连接或第三方推送 SDK。
- **禁止系统闹钟**：禁止调用 `AlarmManager.setAlarmClock()`，不写入系统时钟/日历，状态栏不出现闹钟图标，仅发标准系统消息通知。
- **零新增 Android Gradle 依赖**：不改动 `mobile-android/gradle/libs.versions.toml` 和 `mobile-android/app/build.gradle.kts` 的依赖项。
- **StrictMode 兼容**：`OIBoardApp` Debug 模式开启主线程磁盘/网络检查；所有 `SharedPreferences` 读写和网络请求必须运行在 `Dispatchers.IO`。
- **ProGuard / R8 兼容**：Release 构建开启 `isMinifyEnabled = true`，所有 `@Serializable` DTO 必须置于 `com.oiboard.app.data.model` 包下（已在 `proguard-rules.pro` 保留）。
- **统计口径一致性**：错题到期日期严格按北京时间自然日 `get_beijing_now().strftime("%Y-%m-%d")` 计算，与 `db.get_user_mistakes()` 一致，绝不使用凌晨 4 点偏移。
- **会话与通知令牌隔离**：主登录 7 天被动过期（401 `handleUnauthorized()`）必须**保留** `notify_token` 与已排定的定时触发器；仅用户主动退出登录（`logout()`）、修改密码或切换服务器地址时吊销令牌并取消定时。
- **生产库保护**：本地测试必须使用临时 SQLite 数据库文件，禁止写入或污染仓库内 `data/oiboard.db`。

## Review Focus

- **被动 401 会话过期误清通知令牌**：当 7 天主 Token 过期触发 `AuthRepository.handleUnauthorized()` 时，必须保留 `oiboard_notify_prefs` 中的 `enc_notify_token` 与所有系统定时触发器；仅在主动 `logout()` / 改密 / 切服时清除。
- **关闭全部每日错题后新比赛孤立漏推**：当早/中/晚三个错题时段均关闭、且本地无近期比赛或下一场在 6 小时以后时，`REQ_CONTEST_NEXT` 必须回退安排 `now + 6h` 静默校准，且非 6 小时窗口内绝不误弹通知。
- **只读 `notify_token` 越权访问**：携带 `X-Notify-Token`（或将其塞进 `Authorization: Bearer`）访问 `/api/mistakes`、`/api/settings` 等业务接口必须返回 401，不能绕过主会话鉴权。
- **跨午夜/已过当日时间点排期**：若当前为 `15:00`，排定上午 `09:00` 与下午 `14:30` 时必须顺延至明日，晚上 `20:30` 排在今日；刚同步时发现距开赛不足 6 小时（如 5h 20m）的未提醒比赛须立刻提醒并记录去重 ID，绝不重复弹。
- **断网 / 401 容错与 WakeLock 释放**：后台触发遇断网时，比赛 6h 提醒回退使用 `cached_contests_json` 照常弹出；遇 401 或超时时静默退出且 `finally` 必然释放 `PARTIAL_WAKE_LOCK` 与 `pendingResult.finish()`，不崩溃、不泄漏电量。

---

### Task 1: Backend 通知令牌、摘要接口与比赛 6h 保鲜

**Files:**
- Modify: `db.py` (`init_db`, `change_user_password`, 新增通知令牌与摘要查询函数)
- Modify: `main.py` (新增 `/api/notifications/token`、`DELETE /api/notifications/token`、`GET /api/notifications/summary`)
- Modify: `scheduler.py` (`run_loop` 增加 6 小时独立比赛刷新)
- Create: `tests/test_notifications_api.py`

**Interfaces:**
- Consumes: `db.get_connection()`, `db.get_beijing_now()`, `auth.generate_session_token()`, `main.get_current_user`
- Produces:
  - `db.create_notification_token(user_id: int, device_label: str = "") -> str`
  - `db.get_user_by_notify_token(token: str) -> Optional[Dict[str, Any]]`
  - `db.revoke_notification_token(token: str) -> bool`
  - `db.revoke_user_notification_tokens(user_id: int) -> int`
  - `db.get_notification_summary(user_id: int, platforms: Optional[List[str]] = None, contest_limit: int = 10) -> Dict[str, Any]`
  - HTTP `POST /api/notifications/token` -> `{"success": true, "notify_token": str}`
  - HTTP `DELETE /api/notifications/token` -> `{"success": true, "revoked": int}`
  - HTTP `GET /api/notifications/summary?platforms=&contest_limit=10` -> `{"server_time": int, "today": "YYYY-MM-DD", "mistakes": {"due_today": int, "due_next_3_days": int, "due_within_3_days": int}, "upcoming_contests": [...]}`

- [ ] **Step 1: 编写后端单元测试 `tests/test_notifications_api.py`**

覆盖以下测试用例（全部使用 `monkeypatch.setattr(db, "DB_PATH", str(tmp_path / "test.db"))` 隔离生产库）：
1. `test_issue_and_fetch_summary_with_notify_token`：注册/创建用户、插入不同 `next_review_at` 的错题（逾期昨日、今日到期、+1天、+3天、+4天、已掌握）和比赛（已开赛 `CODING`、未来 CF、未来 AtCoder、未来洛谷），用 `POST /api/notifications/token` 拿令牌，再仅凭 `X-Notify-Token` 调 `GET /api/notifications/summary`：
   - 断言 `mistakes == {"due_today": 2, "due_next_3_days": 2, "due_within_3_days": 4}`
   - 断言 `upcoming_contests` 仅含 `start_timestamp > now` 且按 `start_timestamp` 升序
   - 断言传入 `?platforms=codeforces,atcoder` 时过滤掉洛谷
2. `test_notify_token_is_strictly_read_only_isolated`：用 `notify_token` 作为 `Authorization: Bearer <notify_token>` 访问 `GET /api/mistakes` 和 `GET /api/settings` 必须返回 HTTP 401。
3. `test_revoke_token_and_password_change_revokes_notify_tokens`：调 `DELETE /api/notifications/token` 后再用该令牌访问 `/api/notifications/summary` 返回 401；重新签发后调用 `db.change_user_password()`，旧 `notify_token` 自动失效返回 401。
4. `test_scheduler_refreshes_contests_independently_every_6h`：验证 `scheduler_instance.should_sync_contests(now_ts)` 在距 `_last_contest_sync >= 21600` 时返回 `True`，即使所有用户 `poll_interval_minutes = 1440`。

- [ ] **Step 2: 运行测试确认初始失败**

Run: `.venv/bin/pytest tests/test_notifications_api.py -v`
Expected: FAIL (`AttributeError` / `404 Not Found`)

- [ ] **Step 3: 实现 `db.py`、`main.py` 与 `scheduler.py`**

- 在 `db.py`:
  - `init_db()` 中创建 `notification_tokens` 表及 `idx_notify_tokens_user` 索引。
  - 实现 `create_notification_token`, `get_user_by_notify_token`（顺便更新 `last_used_at`）, `revoke_notification_token`, `revoke_user_notification_tokens`。
  - 在 `change_user_password()` 中同步执行 `UPDATE notification_tokens SET revoked = 1 WHERE user_id = ?`。
  - 实现 `get_notification_summary(user_id, platforms=None, contest_limit=10)`：按北京时间 `get_beijing_now().strftime("%Y-%m-%d")` 与 `+3 days` 统计 `due_today`、`due_next_3_days`、`due_within_3_days`；查询 `start_timestamp > now_ts` 的 `contests`（限制 `1..20`）。
- 在 `main.py`:
  - 添加 `NotifyTokenCreatePayload`、`NotifyTokenDeletePayload` 和 `get_notify_user` 依赖（优先校验 `X-Notify-Token`，其次回退校验 `Authorization: Bearer` 会话令牌）。
  - 注册 `POST /api/notifications/token`、`DELETE /api/notifications/token`、`GET /api/notifications/summary`。
- 在 `scheduler.py`:
  - 在 `TaskScheduler` 增加 `should_sync_contests(self, now_ts: int) -> bool`，并在 `run_loop()` 每轮开头检查：满足 6 小时间隔即调用 `await self.sync_contests()`。

- [ ] **Step 4: 运行后端测试验证全绿**

Run: `.venv/bin/pytest tests/test_notifications_api.py -v`
Expected: 4 passed

- [ ] **Step 5: 提交后端改动**

```bash
git add db.py main.py scheduler.py tests/test_notifications_api.py
git commit -m "feat(backend): add lightweight read-only notification summary API and 6h contest refresh"
```

---

### Task 2: Android 通知数据模型、独立加密存储与轻量 HTTP 客户端

**Files:**
- Create: `mobile-android/app/src/main/java/com/oiboard/app/data/model/NotificationModels.kt`
- Create: `mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationPrefsStore.kt`
- Create: `mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationHttpClient.kt`

**Interfaces:**
- Consumes: `com.oiboard.app.data.local.CryptoManager`, `com.oiboard.app.data.remote.appJson`
- Produces:
  - `NotificationTokenResponse`, `NotificationSummaryResponse`, `NotificationMistakesSummaryDto`, `NotificationContestDto` (in `com.oiboard.app.data.model`)
  - `NotificationConfig` data class (`masterEnabled`, `contestEnabled`, `contestPlatforms`, `mistakeDueTodayEnabled`, `mistakeThreeDaysEnabled`, `morningEnabled`, `morningHour`, `morningMinute`, `afternoonEnabled`, `afternoonHour`, `afternoonMinute`, `eveningEnabled`, `eveningHour`, `eveningMinute`)
  - `NotificationPrefsStore(context: Context)`:
    - `loadConfig(): NotificationConfig` / `saveConfig(config: NotificationConfig)`
    - `getServerUrl(): String` / `saveServerUrl(url: String)`
    - `getNotifyToken(): String?` / `saveNotifyToken(token: String)` / `clearNotifyToken()`
    - `getCachedContests(): List<NotificationContestDto>` / `saveCachedContests(contests: List<NotificationContestDto>)`
    - `getNotifiedContestIds(): Set<String>` / `markContestsNotified(ids: Collection<String>)` (保留最新 50 条)
    - `clearAuthAndCache()` (主动退出/切服时调用，清空 token、缓存和去重记录，保留用户偏好设置)
  - `NotificationHttpClient`:
    - `issueNotifyToken(serverUrl: String, sessionToken: String, deviceLabel: String): Result<String>`
    - `revokeNotifyToken(serverUrl: String, notifyToken: String?, sessionToken: String?): Boolean`
    - `fetchSummary(serverUrl: String, notifyToken: String, platforms: Set<String>, contestLimit: Int = 10): FetchSummaryResult` (`Success(data)`, `Unauthorized`, `NetworkError(msg)`)

- [ ] **Step 1: 创建 `NotificationModels.kt`**

在 `com.oiboard.app.data.model` 包下定义与 Task 1 JSON 字段严格匹配的 `@Serializable` DTO（含默认值防缺字段崩溃）。

- [ ] **Step 2: 创建 `NotificationPrefsStore.kt`**

使用独立 `SharedPreferences("oiboard_notify_prefs", MODE_PRIVATE)`，通过 `CryptoManager.encrypt` / `CryptoManager.decrypt` 加解密 `enc_notify_token`；默认早/中/晚时间 `09:00` / `14:30` / `20:30`，默认全开并覆盖 `codeforces`, `atcoder`, `luogu`；`markContestsNotified` 用有序列表 JSON 或逗号串保留最近 50 条 ID。所有调用约定在 `Dispatchers.IO` 执行。

- [ ] **Step 3: 创建 `NotificationHttpClient.kt`**

纯 `java.net.HttpURLConnection` 实现（`connectTimeout = 5000`, `readTimeout = 5000`, `Cache-Control: no-cache`），支持 `POST /api/notifications/token`、`DELETE /api/notifications/token`、`GET /api/notifications/summary`；返回码 `401` 精确映射为 `FetchSummaryResult.Unauthorized`，其他异常返回 `FetchSummaryResult.NetworkError` 且绝不抛出未捕获异常。

- [ ] **Step 4: 编译验证 Android 工程**

Run: `cd mobile-android && ./gradlew compileDebugKotlin`
Expected: `BUILD SUCCESSFUL`

- [ ] **Step 5: 提交 Task 2**

```bash
git add mobile-android/app/src/main/java/com/oiboard/app/data/model/NotificationModels.kt \
        mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationPrefsStore.kt \
        mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationHttpClient.kt
git commit -m "feat(android): add lightweight notification DTOs, encrypted prefs store, and HttpURLConnection client"
```

---

### Task 3: 通知渠道、展示文案、隐形定时调度与协调器

**Files:**
- Create: `mobile-android/app/src/main/res/drawable/ic_stat_oiboard.xml`
- Create: `mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationHelper.kt`
- Create: `mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationScheduler.kt`
- Create: `mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationSyncCoordinator.kt`

**Interfaces:**
- Consumes: Task 2 的 `NotificationPrefsStore`, `NotificationHttpClient`, `NotificationModels`
- Produces:
  - `NotificationHelper.EXTRA_OPEN_TAB` (`"extra_open_tab"`), `TAB_CONTESTS = "contests"`, `TAB_MISTAKES = "mistakes"`
  - `NotificationHelper.ensureChannels(context: Context)`
  - `NotificationHelper.showContestNotification(context: Context, contest: NotificationContestDto, nowEpochSec: Long)`
  - `NotificationHelper.showMistakeNotifications(context: Context, slotLabel: String, mistakes: NotificationMistakesSummaryDto, showDueToday: Boolean, showThreeDays: Boolean)`
  - `NotificationScheduler.ACTION_MISTAKE_MORNING`, `ACTION_MISTAKE_AFTERNOON`, `ACTION_MISTAKE_EVENING`, `ACTION_CONTEST_CHECK`
  - `NotificationScheduler.rescheduleAll(context: Context, config: NotificationConfig, cachedContests: List<NotificationContestDto>, notifiedIds: Set<String>, nowMillis: Long = System.currentTimeMillis())`
  - `NotificationScheduler.cancelAll(context: Context)`
  - `NotificationScheduler.canScheduleExactAlarms(context: Context): Boolean`
  - `NotificationSyncCoordinator.onLoggedInOrAppOpened(context: Context, serverUrl: String, sessionToken: String)`
  - `NotificationSyncCoordinator.onExplicitLogoutOrServerChanged(context: Context, oldServerUrl: String, sessionToken: String?)`
  - `NotificationSyncCoordinator.onConfigUpdated(context: Context, newConfig: NotificationConfig)`
  - `NotificationSyncCoordinator.handleAlarmAction(context: Context, action: String)`
  - `NotificationSyncCoordinator.triggerTestContestNotification(context: Context): String`
  - `NotificationSyncCoordinator.triggerTestMistakeNotification(context: Context): String`

- [ ] **Step 1: 创建单色矢量状态栏图标 `ic_stat_oiboard.xml`**

24dp 纯白矢量图标（简洁铃铛/代码菱形），确保在 HyperOS 3 状态栏与锁屏清晰显示，不出现白块。

- [ ] **Step 2: 实现 `NotificationHelper.kt`**

- 渠道 `oiboard_contest_6h`（「比赛开赛提醒」）与 `oiboard_mistakes_daily`（「每日错题提醒」），均为 `IMPORTANCE_HIGH`、`VISIBILITY_PUBLIC`、开启默认通知音与震动。
- `showContestNotification`：计算精确剩余时长（如 `6 小时` / `5 小时 20 分钟`），格式化开赛时间为「今天 HH:mm」/「明天 HH:mm」/「MM-dd HH:mm」，`BigTextStyle`，通知 ID 用 `(contest.id.hashCode() and 0x7FFFFFFF).coerceAtLeast(3000)`，点击打开 `MainActivity` 带 `EXTRA_OPEN_TAB = "contests"`。
- `showMistakeNotifications`：
  - 若 `showDueToday`：发送 ID `2001`（`今日到期错题提醒（$slotLabel）` / `今日还有 X 道到期错题未完成复习` 或 `今日到期错题已全部清零`）
  - 若 `showThreeDays`：发送 ID `2002`（`未来 3 天错题安排` / `未来 3 天内还将到期 Y 道错题（含今日共 Z 道）` 或 `未来 3 天内暂无待复习错题`）
  - 两者设置 `setGroup("oiboard_mistakes_group")` 且点击打开 `MainActivity` 带 `EXTRA_OPEN_TAB = "mistakes"`。

- [ ] **Step 3: 实现 `NotificationScheduler.kt`**

- 使用 `AlarmManager.setExactAndAllowWhileIdle(RTC_WAKEUP, triggerAtMillis, pi)`，无精确权限时捕获 `SecurityException` 回退 `setAndAllowWhileIdle`；**绝不调用 `setAlarmClock()`**。
- 每日早/中/晚排期：计算当日 `hour:minute`，若 `<= nowMillis + 15_000L` 则顺延至次日同一时刻。
- 比赛排期（`REQ_CONTEST_NEXT = 201`）：
  - 筛选 `contestPlatforms` 中未在 `notifiedIds` 且 `start_timestamp * 1000 > nowMillis` 的最近一场比赛。
  - 若存在且 `leadTrigger = startMs - 6h > nowMillis`：检查距离 `leadTrigger` 是否超过 6 小时且期间没有任何开启的每日错题排期；若是，则取 `min(leadTrigger, nowMillis + 6h)` 静默刷新，否则直接定在 `leadTrigger`。
  - 若本地无符合条件比赛，且早/中/晚错题开关全关，则定在 `nowMillis + 6h` 做静默刷新；若有每日错题开启则由每日错题顺手刷新。

- [ ] **Step 4: 实现 `NotificationSyncCoordinator.kt`**

- `handleAlarmAction(context, action)`：
  - 全部在 `Dispatchers.IO` 执行，检查 `config.masterEnabled` 与 `notify_token`。
  - 每日错题动作：拉取摘要 -> 发送对应时段错题通知 -> 缓存比赛列表 -> 顺带检查是否有 6h 窗内未通知比赛（避免刚同步漏推）-> 重排所有定时器。
  - 比赛检查动作：尝试拉取摘要（断网则回退 `cachedContests`）-> 找出所有满足 `0 < remaining <= 6h + 5m` 且未通知的已选平台比赛 -> 逐场弹通知并 `markContestsNotified` -> 重排 `REQ_CONTEST_NEXT`。
- `onLoggedInOrAppOpened`：同步 `serverUrl`，无 `notify_token` 时签发并加密保存，拉一次摘要缓存并重排定时器。
- `onExplicitLogoutOrServerChanged`：吊销服务端 `notify_token`（best-effort），`clearAuthAndCache()`，`cancelAll()`。
- `triggerTestContestNotification` / `triggerTestMistakeNotification`：实时拉取最新摘要并立即发送真实通知，返回简洁中文结果文案供 Snackbar 显示。

- [ ] **Step 5: 编译验证**

Run: `cd mobile-android && ./gradlew compileDebugKotlin`
Expected: `BUILD SUCCESSFUL`

- [ ] **Step 6: 提交 Task 3**

```bash
git add mobile-android/app/src/main/res/drawable/ic_stat_oiboard.xml \
        mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationHelper.kt \
        mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationScheduler.kt \
        mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationSyncCoordinator.kt
git commit -m "feat(android): implement notification channels, exact-idle scheduler, and sync coordinator"
```

---

### Task 4: Manifest 广播接收器、会话生命周期联动与点击深链跳转

**Files:**
- Create: `mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationAlarmReceiver.kt`
- Create: `mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationBootReceiver.kt`
- Modify: `mobile-android/app/src/main/AndroidManifest.xml`
- Modify: `mobile-android/app/src/main/java/com/oiboard/app/AppContainer.kt`
- Modify: `mobile-android/app/src/main/java/com/oiboard/app/data/repository/AuthRepository.kt`
- Modify: `mobile-android/app/src/main/java/com/oiboard/app/MainActivity.kt`
- Modify: `mobile-android/app/src/main/java/com/oiboard/app/ui/navigation/MainScreen.kt`

**Interfaces:**
- Consumes: Task 3 的 `NotificationHelper`, `NotificationScheduler`, `NotificationSyncCoordinator`
- Produces:
  - `MainActivity` 支持 `EXTRA_OPEN_TAB` 冷启动（`onCreate`）与热唤醒（`onNewIntent`）直达 `"contests"` / `"mistakes"`
  - `MainScreen` 新增参数 `pendingTab: String? = null`, `onConsumePendingTab: () -> Unit = {}`
  - `AuthRepository` 区分主动 `logout()`（吊销通知令牌并取消定时）与被动 `handleUnauthorized()`（保留通知令牌与定时）

- [ ] **Step 1: 创建 `NotificationAlarmReceiver.kt` 与 `NotificationBootReceiver.kt`**

- `NotificationAlarmReceiver`：调用 `goAsync()`，启动独立 `CoroutineScope(SupervisorJob() + Dispatchers.IO)`，获取最长 10 秒 `PowerManager.PARTIAL_WAKE_LOCK`，在 `withTimeoutOrNull(9000L)` 内执行 `NotificationSyncCoordinator.handleAlarmAction(appContext, action)`，`finally` 必然释放 WakeLock 并调用 `pendingResult.finish()`。
- `NotificationBootReceiver`：同样用 `goAsync()` + `Dispatchers.IO`（不触碰主线程磁盘），响应 `BOOT_COMPLETED`、`MY_PACKAGE_REPLACED`、`TIME_SET`、`TIMEZONE_CHANGED`，按本地缓存恢复全部定时触发器。

- [ ] **Step 2: 更新 `AndroidManifest.xml`**

- 声明权限：`POST_NOTIFICATIONS`、`RECEIVE_BOOT_COMPLETED`、`SCHEDULE_EXACT_ALARM`、`WAKE_LOCK`。
- 注册 `NotificationAlarmReceiver`（`android:exported="false"`）与 `NotificationBootReceiver`（`android:exported="true"`，含上述 4 个系统 action intent-filter）。

- [ ] **Step 3: 联动 `AppContainer.kt`、`AuthRepository.kt`、`MainActivity.kt`、`MainScreen.kt`**

- `AuthRepository` 接收 `appContext: Context`（由 `AppContainer` 注入）：
  - `checkSession()` 成功 / `login()` 成功 / `register()` 成功 -> 异步调用 `NotificationSyncCoordinator.onLoggedInOrAppOpened(appContext, serverUrl, token)`。
  - `logout()` -> 先于 `clearSession()` 异步调用 `NotificationSyncCoordinator.onExplicitLogoutOrServerChanged(appContext, serverUrl, sessionToken)`。
  - `updateServerUrl()`（并让 `MainActivity.kt` 的 `onSaveServerUrl` 统一调用 `authRepository.updateServerUrl(newUrl)`）-> 若地址变化，调用 `NotificationSyncCoordinator.onExplicitLogoutOrServerChanged(...)`。
  - `handleUnauthorized()` -> **不触碰** `NotificationSyncCoordinator`，保持通知长效运行！
- `MainActivity`：
  - 持有 `MutableStateFlow<String?>(null)` 记录 `pendingTab`，在 `onCreate` 和 `onNewIntent` 解析 `intent.getStringExtra(NotificationHelper.EXTRA_OPEN_TAB)`。
  - 已登录进入 `MainScreen` 时，若 Android 13+ 且尚未请求过 `POST_NOTIFICATIONS`（本地标记一次，不烦人），自动弹窗请求一次通知权限。
- `MainScreen`：收到 `pendingTab` 时用 `LaunchedEffect(pendingTab)` 切换 `selectedTab` 为对应 `Screen.Contests.route` 或 `Screen.Mistakes.route` 并调用 `onConsumePendingTab()`。

- [ ] **Step 4: 编译验证**

Run: `cd mobile-android && ./gradlew compileDebugKotlin`
Expected: `BUILD SUCCESSFUL`

- [ ] **Step 5: 提交 Task 4**

```bash
git add mobile-android/app/src/main/AndroidManifest.xml \
        mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationAlarmReceiver.kt \
        mobile-android/app/src/main/java/com/oiboard/app/notification/NotificationBootReceiver.kt \
        mobile-android/app/src/main/java/com/oiboard/app/AppContainer.kt \
        mobile-android/app/src/main/java/com/oiboard/app/data/repository/AuthRepository.kt \
        mobile-android/app/src/main/java/com/oiboard/app/MainActivity.kt \
        mobile-android/app/src/main/java/com/oiboard/app/ui/navigation/MainScreen.kt
git commit -m "feat(android): wire alarm/boot receivers, session isolation, and notification tab deep-links"
```

---

### Task 5: 设置页「消息通知」管理卡片（含 HyperOS 权限引导与一键测试）

**Files:**
- Create: `mobile-android/app/src/main/java/com/oiboard/app/ui/settings/NotificationSettingsCard.kt`
- Modify: `mobile-android/app/src/main/java/com/oiboard/app/ui/settings/SettingsViewModel.kt`
- Modify: `mobile-android/app/src/main/java/com/oiboard/app/ui/settings/SettingsScreen.kt`
- Modify: `mobile-android/app/src/main/java/com/oiboard/app/ui/navigation/MainScreen.kt` (向 `SettingsViewModel.provideFactory` 传入 `context`)

**Interfaces:**
- Consumes: Task 2 的 `NotificationConfig`, `NotificationPrefsStore`；Task 3 的 `NotificationScheduler`, `NotificationSyncCoordinator`
- Produces:
  - `SettingsUiState` 新增 `notificationConfig: NotificationConfig`、`isTestingNotification: Boolean`
  - `SettingsViewModel` 新增 `updateNotificationConfig((NotificationConfig) -> NotificationConfig)`、`testContestNotification()`、`testMistakeNotification()`
  - `NotificationSettingsCard` Composable 渲染在 `SettingsScreen` 中

- [ ] **Step 1: 扩展 `SettingsViewModel.kt`**

在 `SettingsViewModel` 中注入 `appContext: Context`，初始化时在 `Dispatchers.IO` 加载 `NotificationPrefsStore.loadConfig()`；实现配置更新（落盘 + 调用 `NotificationSyncCoordinator.onConfigUpdated`）及两个实时测试方法（发真实通知并将反馈写入 `actionMessage` Snackbar）。

- [ ] **Step 2: 创建 `NotificationSettingsCard.kt`**

沿用项目现有 `TactileGlassCard` / `TactileRecessedWell` / `FilterChip` / `Switch` 视觉风格：
- 标题栏「消息通知」+ 总开关（打开时若缺 `POST_NOTIFICATIONS` 通过 `ActivityResultContracts.RequestPermission()` 申请）
- **比赛开赛前 6 小时提醒**：独立开关 + 平台筛选 `FilterChip`（Codeforces / AtCoder / 洛谷）
- **每日错题提醒**：
  - 「今日到期错题」独立开关
  - 「未来 3 天错题安排」独立开关
  - 上午 / 下午 / 晚上三行独立开关 + 点击时间胶囊弹原生 `android.app.TimePickerDialog` 修改时间（默认 `09:00` / `14:30` / `20:30`）
- **小米 HyperOS 权限自检区**（`LifecycleResumeEffect` 返回前台时自动刷新状态）：
  - 通知权限状态 + 点击直达 `Settings.ACTION_APP_NOTIFICATION_SETTINGS`（提示开启悬浮通知与锁屏通知）
  - 精确触发权限状态 + 点击直达 `Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM`
  - 电池策略无限制状态（`PowerManager.isIgnoringBatteryOptimizations`）+ 点击直达 `Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS`
- **一键实测按钮行**：「测试比赛提醒」与「测试错题提醒」。

- [ ] **Step 3: 接入 `SettingsScreen.kt` 与 `MainScreen.kt`**

将 `NotificationSettingsCard` 放在 `SettingsScreen` 中「平台账号」与「安全设置」之间，并在 `MainScreen.kt` 传入 `context`。

- [ ] **Step 4: 构建 Release APK 并检查零警告编译**

Run: `cd mobile-android && ./gradlew assembleRelease`
Expected: `BUILD SUCCESSFUL`，生成 `app/build/outputs/apk/release/app-release.apk`。

- [ ] **Step 5: 提交 Task 5**

```bash
git add mobile-android/app/src/main/java/com/oiboard/app/ui/settings/NotificationSettingsCard.kt \
        mobile-android/app/src/main/java/com/oiboard/app/ui/settings/SettingsViewModel.kt \
        mobile-android/app/src/main/java/com/oiboard/app/ui/settings/SettingsScreen.kt \
        mobile-android/app/src/main/java/com/oiboard/app/ui/navigation/MainScreen.kt
git commit -m "feat(android): add notification settings card with HyperOS permission guide and live test buttons"
```

---

### Task 6: 后端部署至 `198.44.63.140` 与小米 14 真机实测验收

**Files:**
- Modify: `deploy_remote.py` (确认打包清单包含 `event_bus.py`，防止覆盖远端时遗漏模块)
- Copy APK: `mobile-android/app/build/outputs/apk/release/app-release.apk` -> `mobile-android/dist/OIBoard-release.apk`

- [ ] **Step 1: 核对 `deploy_remote.py` 并部署后端至 `198.44.63.140:2053`**

检查 `files_to_pack` 补上 `event_bus.py`，运行 `.venv/bin/python deploy_remote.py`，验证远端 `oiboard.service` 处于 `active (running)` 且 `curl http://198.44.63.140:2053/api/notifications/summary` 返回 `401`（路由已生效且鉴权生效）。

- [ ] **Step 2: 安装 Release APK 到已连接的小米 14 并配置 HyperOS 权限**

通过 `adb -s 4a0ed0e2` 执行：
1. `adb install -r mobile-android/app/build/outputs/apk/release/app-release.apk`
2. 授予 `POST_NOTIFICATIONS`、`appops set com.oiboard.app.debug SCHEDULE_EXACT_ALARM allow`、`dumpsys deviceidle whitelist +com.oiboard.app.debug`

- [ ] **Step 3: 真机端到端实测与资源验收**

1. 在小米 14 上打开 OIBoard 确认登录状态与通知设置页正常加载；通过 ADB 或设置页实测按钮触发**比赛提醒**与**错题提醒（今日到期 + 未来 3 天）**。
2. 运行 `adb shell dumpsys notification --noredact | grep -A 5 com.oiboard` 验证通知渠道 `IMPORTANCE_HIGH`、`VISIBILITY_PUBLIC` 及真实通知内容已投递。
3. 运行 `adb shell dumpsys alarm | grep com.oiboard` 验证定时触发器已精确注册且类型为非 `ALARM_CLOCK`（无状态栏闹钟图标）。
4. 强划关闭 App 后运行 `adb shell dumpsys activity services com.oiboard.app.debug` 验证**零常驻后台服务**。
5. 通过 `adb shell am broadcast` 模拟触发一次定时广播，验证在 App 完全退出的情况下仍能拉起 <1 秒发出真实弹窗/锁屏通知并自动结束。

- [ ] **Step 4: 更新发布产物并提交**

```bash
cp mobile-android/app/build/outputs/apk/release/app-release.apk mobile-android/dist/OIBoard-release.apk
git add deploy_remote.py mobile-android/dist/OIBoard-release.apk
git commit -m "chore: deploy notification backend and update release APK"
```
