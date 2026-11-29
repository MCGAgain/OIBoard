# OIBoard 移动端极致轻量消息通知设计文档

## 1. 背景与目标

为小米 14（HyperOS 3 / Android 16）上的 OIBoard 原生 Android 客户端（`mobile-android/`）新增消息通知能力，帮助用户在无需常驻后台的前提下及时获知近期比赛与错题复习安排。

### 核心目标
1. **比赛开赛前 6 小时通知**：实时追踪最近一场未开始的跨平台比赛（Codeforces / AtCoder / 洛谷），在距离开赛还有 6 小时时发送高优先级系统消息通知（包含悬浮弹窗横幅与锁屏显示），明确提示距离开赛时间与比赛信息。
2. **每日早 / 中 / 晚两次口径的错题通知**：每天上午、下午、晚上（默认 `09:00` / `14:30` / `20:30`，可在设置页修改）推送两种错题统计通知：
   - **今日到期未完成错题数**：按艾宾浩斯计划今天已到期（含逾期）且未掌握的错题数量。
   - **未来 3 天内错题数**：未来 3 天内即将到期的错题数量（同时展示含今日在内的 3 天内总计，方便提前规划）。
3. **非目标与反目标（约束红线）**：
   - **无后台进程常驻**：禁止使用前台常驻服务（`ForegroundService`）、长连接保活（WebSocket/SSE）或第三方推送 SDK。
   - **不创建系统闹钟**：禁止写入系统时钟 App，禁止使用 `setAlarmClock()`，状态栏不出现闹钟图标，不产生闹钟响铃，仅发送普通系统消息通知。
   - **卸载即彻底清理**：不依赖任何外部常驻 App（如 Bark/ntfy），不污染系统日历；卸载 OIBoard 后所有定时触发器、通知渠道和本地凭据均由 Android 系统自动彻底销毁。
   - **极致轻量**：Android 端零新增 Gradle 第三方依赖，服务端不新增独立守护进程，单次通知数据拉取 < 1 KB，唤醒耗时 < 1 秒。

---

## 2. 备选方案与取舍（Approaches）

| 方案 | 核心机制 | 优点 | 缺点 / 取舍原因 |
| :--- | :--- | :--- | :--- |
| **方案 1（已选定）**：Android 原生隐形定时器（`AlarmManager.setExactAndAllowWhileIdle`）+ 无 UI 轻量广播子组件 + 后端极简只读摘要接口 | 平时 0 进程常驻；到点由操作系统静默唤醒无 UI 的 `BroadcastReceiver`，通过原生 `HttpURLConnection` 拉取 <1KB 只读摘要 JSON（独立长效只读 `notify_token`），发标准系统通知后立刻退出 | 零新增依赖、零后台存活、时间精确到分钟、卸载彻底清空、不受主登录 Token 7 天验证码过期影响、无闹钟图标 | 首次使用需在小米 HyperOS 3 上授权悬浮通知、锁屏通知、精确触发与电池策略无限制（本项目可通过 ADB 直接配置并验证） |
| **方案 2**：Jetpack `WorkManager` 周期轮询 + 后端摘要接口 | 引入 WorkManager 库每 1~2 小时唤醒轮询 | 无需精确触发权限 | 引入整套调度框架与本地 SQLite 队列，不够轻量；HyperOS 省电下会合并延迟 1~3 小时，赛前 6 小时与早中晚严重不准点 |
| **方案 3**：系统日历写入（比赛）+ 定时通知（错题） | 比赛写入小米日历提前 6 小时提醒 | 比赛绝对不被杀 | 需敏感日历读写权限、污染个人日历，且**卸载 App 后日历日程残留不删除**，违反约束 |
| **排除方案**：小米 MiPush / Google FCM / 常驻子服务 | 厂商长连接或自建常驻 Service | 服务端可主动推 | MiPush 需开放平台开发者审核上架，自用包不可行；FCM 国内断联；自建后台 Service 在 HyperOS 3 上会被杀或被迫挂常驻通知栏 |

---

## 3. 整体架构设计

### 3.1 后端改动（`198.44.63.140:2053`，复用现有 `oiboard.service`）

不新增独立服务进程，直接在现有 FastAPI + SQLite 架构中扩展 1 张小表、3 个轻量接口和 1 处比赛同步周期保障：

1. **数据表 `notification_tokens`（[db.py](file:///Users/jj_wong/Program/OIBoard/db.py)）**：
   ```sql
   CREATE TABLE IF NOT EXISTS notification_tokens (
       token TEXT PRIMARY KEY,
       user_id INTEGER NOT NULL,
       device_label TEXT DEFAULT '',
       created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
       last_used_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
       revoked INTEGER DEFAULT 0
   );
   ```
   - 权限严格隔离：`notify_token` **仅可用于 `GET /api/notifications/summary` 只读查询**，不可访问或修改任何账号、错题、配置数据。
   - 不受主登录会话 7 天过期限制；仅在用户主动退出登录（调用吊销接口）或修改密码时吊销。

2. **接口清单（[main.py](file:///Users/jj_wong/Program/OIBoard/main.py)）**：
   - `POST /api/notifications/token`（鉴权：现有 `Authorization: Bearer <session_token>`）
     - 请求体（可选）：`{"device_label": "Xiaomi 14"}`
     - 生成 32 字节 URL-safe 随机令牌并写入 `notification_tokens`，返回 `{"success": true, "notify_token": "..."}`。
   - `DELETE /api/notifications/token`（鉴权：`X-Notify-Token` 或 `Authorization: Bearer`）
     - 将传入的 `notify_token`（或当前用户全部活跃令牌，当未指定具体 token 时）标记为 `revoked = 1`，用于退出登录时清理。
   - `GET /api/notifications/summary`（鉴权：优先 `X-Notify-Token: <notify_token>`，兼容 `Authorization: Bearer <session_token>`）
     - Query 参数：
       - `platforms`: 逗号分隔字符串（可选，如 `codeforces,atcoder,luogu`，默认全部）
       - `contest_limit`: 整数（默认 10，最大 20）
     - 统计口径（严格基于北京时间自然日 `get_beijing_now().strftime("%Y-%m-%d")`，与错题集页面 `db.get_user_mistakes()` 100% 一致，不使用凌晨 4 点打卡归属偏移）：
       - `today = beijing_now.strftime("%Y-%m-%d")`
       - `three_days_later = (beijing_now + timedelta(days=3)).strftime("%Y-%m-%d")`
       - `due_today`：`status != 'mastered' AND next_review_at != '' AND next_review_at <= today`
       - `due_next_3_days`：`status != 'mastered' AND next_review_at != '' AND next_review_at > today AND next_review_at <= three_days_later`
       - `due_within_3_days`：`due_today + due_next_3_days`
       - `upcoming_contests`：只返回 `start_timestamp > now_ts`（即 `BEFORE` 尚未开赛）的比赛，按 `start_timestamp ASC` 排序，精简字段：`id, platform, name, start_time, start_timestamp, duration_seconds, url`。
     - 响应示例（~500 字节，绝不触发外部 OJ 爬虫）：
       ```json
       {
         "server_time": 1795934400,
         "today": "2026-11-29",
         "mistakes": {
           "due_today": 3,
           "due_next_3_days": 5,
           "due_within_3_days": 8
         },
         "upcoming_contests": [
           {
             "id": "cf_1920",
             "platform": "codeforces",
             "name": "Codeforces Round 980 (Div. 2)",
             "start_time": "2026-11-30 22:35:00",
             "start_timestamp": 1796049300,
             "duration_seconds": 7200,
             "url": "https://codeforces.com/contest/1920"
           }
         ]
       }
       ```
   - 密码修改联动：在 `POST /api/auth/password` 修改密码成功后，同步吊销该用户的旧 `notification_tokens`。

3. **比赛列表保鲜修复（[scheduler.py](file:///Users/jj_wong/Program/OIBoard/scheduler.py)）**：
   - 现有 `run_loop()` 中 `sync_contests()` 仅在某用户触发 `sync_all()` 时执行；当用户默认 `poll_interval_minutes = 1440`（24 小时）时，比赛可能一整天才刷新一次。
   - 在 `run_loop()` 顶层增加独立判断：距上次 `sync_contests()` 满 6 小时（`21600s`）即自动刷新一次跨平台比赛表，确保临时公布的比赛能被及时纳入 6 小时提醒。

---

### 3.2 Android 客户端设计（`mobile-android/`）

#### 1. 极致轻量唤醒架构（零常驻进程、不加载 UI）
- **无新增依赖**：不引入 WorkManager、Room 或任何推送 SDK，仅用 Android 系统 API + 现有 `kotlinx.serialization` + `CryptoManager`。
- **独立轻量本地存储**（`NotificationPrefsStore`）：使用专用 `SharedPreferences`（`oiboard_notify_prefs`），与 Jetpack DataStore 解耦，避免后台唤醒时初始化 Flow/Compose/OkHttp 池：
  - `server_url`（同步自 `UserPreferencesRepository`）
  - `enc_notify_token`（通过现有硬件 KeyStore `CryptoManager` AES-256-GCM 加密保存）
  - 配置项：总开关、比赛 6h 开关、比赛平台筛选（`codeforces,atcoder,luogu`）、今日到期错题开关、3 天内错题开关、上午/下午/晚上各自开关与时间（默认 `09:00` / `14:30` / `20:30`）
  - 本地缓存：`cached_contests_json`（离线容错用）与 `notified_contest_ids`（近期已提醒比赛 ID 集合，上限保留 50 条防膨胀）
- **独立轻量网络客户端**（`NotificationHttpClient`）：直接使用 `java.net.HttpURLConnection`（`connectTimeout = 5000ms`, `readTimeout = 5000ms`）请求 `GET /api/notifications/summary`，带 `X-Notify-Token` 头，单次请求内存开销极低。
- **隐形系统定时调度**（`NotificationScheduler`）：
  - 使用 `AlarmManager.setExactAndAllowWhileIdle(RTC_WAKEUP, triggerMs, pendingIntent)`（无精确权限时优雅回退 `setAndAllowWhileIdle`）。**绝不调用 `setAlarmClock()`**，避免出现闹钟图标或干扰系统时钟。
  - 注册 4 个独立 `PendingIntent`（固定 `requestCode` 覆盖更新，绝不堆积）：
    - `REQ_MISTAKE_MORNING (101)`、`REQ_MISTAKE_AFTERNOON (102)`、`REQ_MISTAKE_EVENING (103)`
    - `REQ_CONTEST_NEXT (201)`：指向**最近一场尚未通知的比赛**的 `start_timestamp - 6 * 3600`（毫秒）。若所有每日错题时段均关闭，或距下一场已知比赛超过 6 小时且期间无每日错题校准点，则将 `REQ_CONTEST_NEXT` 设为 `min(nextContestStart - 6h, now + 6h)` 做一次静默拉取校准（不到 6 小时窗内绝不弹通知），避免临时公布的新比赛被漏掉。
- **无 UI 瞬时触发接收器**（`NotificationAlarmReceiver`）：
  - 收到系统定时广播后调用 `goAsync()`，将所有 `SharedPreferences` 读写、网络请求与重排调度严格放在 `Dispatchers.IO` 协程内（兼容 `OIBoardApp` Debug 模式的 `StrictMode` 磁盘检测），并持有最长 10 秒的 `PARTIAL_WAKE_LOCK`（`finally` 必然释放），防止深度息屏（Doze）中断网络请求：
    - **每日早/中/晚触发**：拉取 `/api/notifications/summary` -> 按用户开关发送「今日到期错题」和/或「3 天内错题规划」通知 -> 更新本地比赛缓存并顺手校准 `REQ_CONTEST_NEXT` -> 排定次日同一时段触发 -> 立即结束。
    - **比赛 6 小时触发**：尝试拉取 `/api/notifications/summary` 核对比赛是否改期/取消（断网则自动回退使用 `cached_contests_json`）-> 找出所有尚未提醒且 `0 < (start_timestamp - now) <= 6h + 5m` 的已选平台比赛 -> 逐场弹出比赛提醒并记录 `notified_contest_ids` -> 自动把 `REQ_CONTEST_NEXT` 排定到下一校准点/下一场比赛前 6 小时 -> 立即结束。
- **生命周期、Token 隔离与重启恢复**（`NotificationBootReceiver`）：
  - 监听 `BOOT_COMPLETED`、`MY_PACKAGE_REPLACED`、`TIME_SET`、`TIMEZONE_CHANGED`，手机重启或改系统时间后在 `Dispatchers.IO` 按本地缓存恢复全部定时触发器。
  - **首次登录 / 打开 App 时**：通知总开关默认开启；已获 `POST_NOTIFICATIONS` 权限（未获则在登录后引导申请一次）时静默确保已有 `notify_token`（若无则调用 `POST /api/notifications/token` 获取并加密存盘），同步一次摘要并校准所有定时触发器。
  - **主会话 7 天被动过期（401 `handleUnauthorized`）时**：**严格保留** `notify_token`、本地通知配置与所有定时触发器，确保未打开 App 期间通知持续有效。
  - **用户主动退出登录（`logout`）或切换服务器地址时**：吊销服务端旧 `notify_token`、清空本地加密令牌与缓存、取消所有 `AlarmManager` 定时触发器。
  - **卸载应用时**：Android 系统自动清空本应用的全部 `AlarmManager` 任务、通知渠道、偏好文件与 KeyStore 密钥，零残留。

#### 2. 通知渠道与展示规范（弹窗横幅 + 锁屏通知）
创建两个独立的高优先级 `NotificationChannel`（均配置 `IMPORTANCE_HIGH`、`lockscreenVisibility = VISIBILITY_PUBLIC`、开启声音与震动）：

1. **`oiboard_contest_6h`（比赛开赛提醒）**
   - **标题**：`比赛提醒 · 还有 6 小时开赛`（若因刚同步时已不足 6 小时，动态显示实际剩余时长如 `还有 5 小时 20 分钟开赛`）
   - **正文**：`[Codeforces] Codeforces Round 980 (Div. 2)\n开赛时间：今天 22:35`
   - **样式**：`BigTextStyle`，支持锁屏完整展示与顶部悬浮横幅弹出。
   - **通知 ID**：由 `contest.id.hashCode()` 映射正整数，多场比赛不互相覆盖。
   - **点击跳转**：拉起 `MainActivity` 并直达「比赛」Tab。

2. **`oiboard_mistakes_daily`（每日错题提醒）**
   - 两条清晰区分的独立通知（各自独立开关，使用分组 `oiboard_mistakes_group` 保持状态栏整洁）：
     - **通知 A（ID `2001`，今日到期）**：
       - 标题：`今日到期错题提醒（上午/下午/晚上）`
       - 正文：`今日还有 X 道到期错题未完成复习`（`X == 0` 时显示 `今日到期错题已全部清零`）
     - **通知 B（ID `2002`，未来 3 天规划）**：
       - 标题：`未来 3 天错题安排`
       - 正文：`未来 3 天内还将到期 Y 道错题（含今日共 Z 道）`（`Y == 0` 且 `Z == 0` 时显示 `未来 3 天内暂无待复习错题`）
   - **点击跳转**：拉起 `MainActivity` 并直达「错题集」Tab。

#### 3. 设置页管理界面（`SettingsScreen.kt` 新增「消息通知」卡片）
- 总开关（开启时若未获 `POST_NOTIFICATIONS` 权限则主动弹窗申请）
- 比赛 6 小时提醒开关 + 平台筛选（Codeforces / AtCoder / 洛谷）
- 错题提醒配置：
  - 「今日到期错题通知」独立开关
  - 「3 天内错题规划通知」独立开关
  - 上午 / 下午 / 晚上三组独立开关与时间选择（点击弹出系统 `TimePickerDialog`，默认 `09:00` / `14:30` / `20:30`）
- 小米 HyperOS 权限健康检查与一键直达：
  - 实时显示「通知权限」「精确触发权限」「电池无限制」状态
  - 提供一键跳转：系统通知设置（开启悬浮弹窗 & 锁屏通知）、精确触发设置、电池策略设置
- 一键实测按钮：**「立即测试比赛提醒」** 与 **「立即测试错题提醒」**（真实请求后端摘要并立刻弹出系统通知，方便验证弹窗和锁屏效果）。

#### 4. 点击通知深链跳转（`MainActivity.kt` & `MainScreen.kt`）
- `MainActivity` 已配置 `launchMode="singleTask"`，在 `onCreate` 与 `onNewIntent` 中读取 `EXTRA_OPEN_TAB`（`"contests"` / `"mistakes"`），通过状态流通知 `MainScreen` 自动切换到对应底部 Tab。

---

## 4. 留给实施者的实现细节
- 具体 Kotlin 文件拆分路径（建议集中在 `com.oiboard.app.notification.*` 包下）与 ViewModel 状态绑定细节。
- `deploy_remote.py` 部署到 `198.44.63.140` 后的后端冒烟测试与 ADB 在小米 14 上授权（`POST_NOTIFICATIONS`、`SCHEDULE_EXACT_ALARM`、电池白名单）及真机锁屏/弹窗实测步骤。
- 若网络连续失败超过 8 秒或 `notify_token` 返回 401（如改密后失效），静默放弃本次请求不崩溃，并在 App 下次打开时自动重新签发 `notify_token`。
