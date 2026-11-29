import asyncio
import sys
from datetime import datetime, timedelta
from pathlib import Path
from unittest.mock import AsyncMock

import httpx

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

import db
import main
from scheduler import TaskScheduler, scheduler_instance


class _ApiClient:
    """Zero-warning ASGI test client backed by httpx.ASGITransport."""

    def __init__(self, app):
        self._app = app

    def request(self, method: str, url: str, **kwargs):
        async def _call():
            transport = httpx.ASGITransport(app=self._app)
            async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as client:
                return await client.request(method, url, **kwargs)

        return asyncio.run(_call())

    def get(self, url: str, **kwargs):
        return self.request("GET", url, **kwargs)

    def post(self, url: str, **kwargs):
        return self.request("POST", url, **kwargs)

    def delete(self, url: str, **kwargs):
        return self.request("DELETE", url, **kwargs)


def _setup_test_db(tmp_path, monkeypatch):
    monkeypatch.setattr(db, "DB_PATH", str(tmp_path / "test.db"))
    db.init_db()


def _create_user_and_session(username: str = "alice", password: str = "secret123"):
    ok, msg, user = db.create_user(username, password)
    assert ok, msg
    session_token = db.create_session(user["id"])
    return user, session_token


def test_issue_and_fetch_summary_with_notify_token(tmp_path, monkeypatch):
    _setup_test_db(tmp_path, monkeypatch)

    # 固定为北京时间凌晨 02:30，验证统计口径严格按自然日而不受凌晨 4 点偏移影响
    fixed_now = datetime(2026, 11, 29, 2, 30, 0, tzinfo=db.BEIJING_TZ)
    monkeypatch.setattr(db, "get_beijing_now", lambda: fixed_now)
    now_ts = int(fixed_now.timestamp())
    today_str = "2026-11-29"

    user, session_token = _create_user_and_session("alice", "secret123")
    other_user, _ = _create_user_and_session("bob", "secret123")

    # 插入不同 next_review_at 的错题：逾期昨日、今日到期、+1天、+3天、+4天、已掌握、他人错题
    with db.get_connection() as conn:
        cursor = conn.cursor()
        mistake_rows = [
            (user["id"], "codeforces", "100A", "Overdue Yesterday", "2026-11-28", "pending_review"),
            (user["id"], "codeforces", "100B", "Due Today", "2026-11-29", "pending_review"),
            (user["id"], "atcoder", "abc100_a", "Due +1d", "2026-11-30", "pending_review"),
            (user["id"], "luogu", "P1001", "Due +3d", "2026-12-02", "pending_review"),
            (user["id"], "luogu", "P1002", "Due +4d", "2026-12-03", "pending_review"),
            (user["id"], "codeforces", "100C", "Already Mastered", "2026-11-29", "mastered"),
            (other_user["id"], "codeforces", "999A", "Other User Due", "2026-11-29", "pending_review"),
        ]
        for uid, plat, pid, title, next_rev, status in mistake_rows:
            cursor.execute(
                """
                INSERT INTO mistakes (
                    user_id, platform, problem_id, problem_title, next_review_at, status
                ) VALUES (?, ?, ?, ?, ?, ?)
                """,
                (uid, plat, pid, title, next_rev, status),
            )
        conn.commit()

    # 插入比赛：已开赛 CODING、未来洛谷 (+7200s)、未来 AtCoder (+3600s)、未来 CF (+5400s)
    db.save_contests([
        {
            "id": "cf_running",
            "platform": "codeforces",
            "raw_id": "1900",
            "name": "Running CF Round",
            "start_time": (fixed_now - timedelta(minutes=10)).strftime("%Y-%m-%d %H:%M:%S"),
            "start_timestamp": now_ts - 600,
            "duration_seconds": 7200,
            "duration_str": "2h",
            "url": "https://codeforces.com/contest/1900",
            "phase": "CODING",
            "rule_type": "CF",
            "updated_at": fixed_now.strftime("%Y-%m-%d %H:%M:%S"),
        },
        {
            "id": "lg_future",
            "platform": "luogu",
            "raw_id": "2001",
            "name": "Luogu Monthly",
            "start_time": (fixed_now + timedelta(seconds=7200)).strftime("%Y-%m-%d %H:%M:%S"),
            "start_timestamp": now_ts + 7200,
            "duration_seconds": 10800,
            "duration_str": "3h",
            "url": "https://www.luogu.com.cn/contest/2001",
            "phase": "BEFORE",
            "rule_type": "OI",
            "updated_at": fixed_now.strftime("%Y-%m-%d %H:%M:%S"),
        },
        {
            "id": "ac_future",
            "platform": "atcoder",
            "raw_id": "abc400",
            "name": "AtCoder Beginner Contest 400",
            "start_time": (fixed_now + timedelta(seconds=3600)).strftime("%Y-%m-%d %H:%M:%S"),
            "start_timestamp": now_ts + 3600,
            "duration_seconds": 6000,
            "duration_str": "1h40m",
            "url": "https://atcoder.jp/contests/abc400",
            "phase": "BEFORE",
            "rule_type": "ICPC",
            "updated_at": fixed_now.strftime("%Y-%m-%d %H:%M:%S"),
        },
        {
            "id": "cf_future",
            "platform": "codeforces",
            "raw_id": "1920",
            "name": "Codeforces Round 980",
            "start_time": (fixed_now + timedelta(seconds=5400)).strftime("%Y-%m-%d %H:%M:%S"),
            "start_timestamp": now_ts + 5400,
            "duration_seconds": 7200,
            "duration_str": "2h",
            "url": "https://codeforces.com/contest/1920",
            "phase": "BEFORE",
            "rule_type": "CF",
            "updated_at": fixed_now.strftime("%Y-%m-%d %H:%M:%S"),
        },
    ])

    client = _ApiClient(main.app)

    # 1. 使用主会话令牌签发 notify_token
    issue_resp = client.post(
        "/api/notifications/token",
        headers={"Authorization": f"Bearer {session_token}"},
        json={"device_label": "Xiaomi 14"},
    )
    assert issue_resp.status_code == 200
    issue_data = issue_resp.json()
    assert issue_data["success"] is True
    notify_token = issue_data["notify_token"]
    assert isinstance(notify_token, str) and len(notify_token) >= 32

    # 2. 仅凭 X-Notify-Token 拉取摘要
    summary_resp = client.get(
        "/api/notifications/summary",
        headers={"X-Notify-Token": notify_token},
    )
    assert summary_resp.status_code == 200
    summary = summary_resp.json()
    assert summary["today"] == today_str
    assert summary["server_time"] == now_ts
    assert summary["mistakes"] == {
        "due_today": 2,
        "due_next_3_days": 2,
        "due_within_3_days": 4,
    }

    contests = summary["upcoming_contests"]
    assert [c["id"] for c in contests] == ["ac_future", "cf_future", "lg_future"]
    assert all(c["start_timestamp"] > now_ts for c in contests)
    assert [c["start_timestamp"] for c in contests] == sorted(c["start_timestamp"] for c in contests)
    assert set(contests[0].keys()) == {
        "id",
        "platform",
        "name",
        "start_time",
        "start_timestamp",
        "duration_seconds",
        "url",
    }

    # 3. 传入平台过滤参数 ?platforms=codeforces,atcoder 时过滤掉洛谷，且支持 contest_limit
    filtered_resp = client.get(
        "/api/notifications/summary?platforms=codeforces,atcoder",
        headers={"X-Notify-Token": notify_token},
    )
    assert filtered_resp.status_code == 200
    filtered_contests = filtered_resp.json()["upcoming_contests"]
    assert [c["id"] for c in filtered_contests] == ["ac_future", "cf_future"]

    limited_resp = client.get(
        "/api/notifications/summary?platforms=&contest_limit=2",
        headers={"X-Notify-Token": notify_token},
    )
    assert limited_resp.status_code == 200
    assert [c["id"] for c in limited_resp.json()["upcoming_contests"]] == ["ac_future", "cf_future"]

    # 4. 兼容主会话 Authorization: Bearer 回退，但无效 X-Notify-Token 不得静默回退
    session_summary_resp = client.get(
        "/api/notifications/summary",
        headers={"Authorization": f"Bearer {session_token}"},
    )
    assert session_summary_resp.status_code == 200
    assert session_summary_resp.json()["mistakes"] == summary["mistakes"]

    bad_notify_resp = client.get(
        "/api/notifications/summary",
        headers={"X-Notify-Token": "invalid_token", "Authorization": f"Bearer {session_token}"},
    )
    assert bad_notify_resp.status_code == 401


def test_notify_token_is_strictly_read_only_isolated(tmp_path, monkeypatch):
    _setup_test_db(tmp_path, monkeypatch)
    _, session_token = _create_user_and_session("alice", "secret123")
    client = _ApiClient(main.app)

    issue_resp = client.post(
        "/api/notifications/token",
        headers={"Authorization": f"Bearer {session_token}"},
        json={"device_label": "Xiaomi 14"},
    )
    assert issue_resp.status_code == 200
    notify_token = issue_resp.json()["notify_token"]

    # 塞进 Authorization: Bearer 访问业务接口与摘要接口均必须 401
    for path in ("/api/mistakes", "/api/settings", "/api/notifications/summary"):
        resp = client.get(path, headers={"Authorization": f"Bearer {notify_token}"})
        assert resp.status_code == 401

    # 仅带 X-Notify-Token 访问主业务接口也必须 401
    for path in ("/api/mistakes", "/api/settings", "/api/contests"):
        resp = client.get(path, headers={"X-Notify-Token": notify_token})
        assert resp.status_code == 401

    # 不能使用 notify_token 签发新令牌或修改配置
    reissue_resp = client.post(
        "/api/notifications/token",
        headers={"Authorization": f"Bearer {notify_token}"},
    )
    assert reissue_resp.status_code == 401

    update_settings_resp = client.post(
        "/api/settings",
        headers={"Authorization": f"Bearer {notify_token}"},
        json={"poll_interval_minutes": "60"},
    )
    assert update_settings_resp.status_code == 401


def test_revoke_token_and_password_change_revokes_notify_tokens(tmp_path, monkeypatch):
    _setup_test_db(tmp_path, monkeypatch)
    user, session_token = _create_user_and_session("alice", "secret123")
    _, other_session = _create_user_and_session("bob", "secret123")
    client = _ApiClient(main.app)

    # 签发第一个令牌并主动吊销
    resp1 = client.post(
        "/api/notifications/token",
        headers={"Authorization": f"Bearer {session_token}"},
        json={"device_label": "Xiaomi 14"},
    )
    assert resp1.status_code == 200
    token1 = resp1.json()["notify_token"]

    # 签发他人的通知令牌，验证跨用户隔离不可越权吊销
    other_resp = client.post(
        "/api/notifications/token",
        headers={"Authorization": f"Bearer {other_session}"},
        json={"device_label": "Bob Phone"},
    )
    assert other_resp.status_code == 200
    other_token = other_resp.json()["notify_token"]

    cross_del = client.request(
        "DELETE",
        "/api/notifications/token",
        headers={"Authorization": f"Bearer {session_token}"},
        json={"notify_token": other_token},
    )
    assert cross_del.status_code == 200
    assert cross_del.json() == {"success": True, "revoked": 0}
    assert client.get("/api/notifications/summary", headers={"X-Notify-Token": other_token}).status_code == 200

    del_resp = client.delete(
        "/api/notifications/token",
        headers={"X-Notify-Token": token1},
    )
    assert del_resp.status_code == 200
    assert del_resp.json() == {"success": True, "revoked": 1}

    # 吊销后立即失效
    after_del = client.get(
        "/api/notifications/summary",
        headers={"X-Notify-Token": token1},
    )
    assert after_del.status_code == 401

    # 重新签发后修改密码，旧 notify_token 必须全部失效
    resp2 = client.post(
        "/api/notifications/token",
        headers={"Authorization": f"Bearer {session_token}"},
        json={"device_label": "Xiaomi 14"},
    )
    assert resp2.status_code == 200
    token2 = resp2.json()["notify_token"]

    ok_before = client.get(
        "/api/notifications/summary",
        headers={"X-Notify-Token": token2},
    )
    assert ok_before.status_code == 200

    ok, msg = db.change_user_password(user["id"], "secret123", "newsecret456")
    assert ok, msg

    after_pwd = client.get(
        "/api/notifications/summary",
        headers={"X-Notify-Token": token2},
    )
    assert after_pwd.status_code == 401
    # 其他用户的通知令牌不受影响
    assert client.get("/api/notifications/summary", headers={"X-Notify-Token": other_token}).status_code == 200

    # 用主会话不带 body 吊销当前用户全部剩余活跃令牌 (退出登录场景)
    new_session = db.create_session(user["id"])
    tok_a = client.post("/api/notifications/token", headers={"Authorization": f"Bearer {new_session}"}).json()["notify_token"]
    tok_b = client.post("/api/notifications/token", headers={"Authorization": f"Bearer {new_session}"}).json()["notify_token"]
    bulk_del = client.delete("/api/notifications/token", headers={"Authorization": f"Bearer {new_session}"})
    assert bulk_del.status_code == 200
    assert bulk_del.json() == {"success": True, "revoked": 2}
    assert client.get("/api/notifications/summary", headers={"X-Notify-Token": tok_a}).status_code == 401
    assert client.get("/api/notifications/summary", headers={"X-Notify-Token": tok_b}).status_code == 401


def test_scheduler_refreshes_contests_independently_every_6h(tmp_path, monkeypatch):
    _setup_test_db(tmp_path, monkeypatch)
    _create_user_and_session("alice", "secret123")
    now_str = db.get_beijing_now().strftime("%Y-%m-%d %H:%M:%S")
    for uid in db.get_all_user_ids():
        db.set_config(uid, "poll_interval_minutes", "1440")
        db.set_config(uid, "last_sync_time", now_str)

    # 1. 验证 should_sync_contests 6 小时阈值判断 (21600s)
    orig_last_sync = scheduler_instance._last_contest_sync
    try:
        scheduler_instance._last_contest_sync = 1_000_000
        assert scheduler_instance.should_sync_contests(1_000_000 + 21599) is False
        assert scheduler_instance.should_sync_contests(1_000_000 + 21600) is True
        assert scheduler_instance.should_sync_contests(1_000_000 + 30000) is True
    finally:
        scheduler_instance._last_contest_sync = orig_last_sync

    # 2. 验证 run_loop 在所有用户 poll_interval_minutes=1440 且未到同步时间时，仍会独立触发 sync_contests
    sched = TaskScheduler()
    sched._last_contest_sync = 0
    sync_contests_mock = AsyncMock(return_value={"success": True, "count": 0})
    sync_all_mock = AsyncMock(return_value={"results": {}})
    monkeypatch.setattr(sched, "sync_contests", sync_contests_mock)
    monkeypatch.setattr(sched, "sync_all", sync_all_mock)

    async def stop_after_first_loop(_seconds):
        sched._is_running = False

    monkeypatch.setattr("scheduler.asyncio.sleep", stop_after_first_loop)

    asyncio.run(sched.run_loop())
    sync_contests_mock.assert_awaited_once()
    sync_all_mock.assert_not_awaited()
