"""GPT 账号（接 sub2api）：用假的 sub2api 测转发、汇总、授权回调解析。全部是假数据。"""
from datetime import datetime, timedelta, timezone

import gptlink
from conftest import BASE_URL

API = "/api/app/gpt"


def call(c, method, path, **kw):
    return getattr(c, method)(path, base_url=BASE_URL, **kw)


class FakeSub2api:
    def __init__(self):
        self.calls = []
        self.plans = []

    def __call__(self, method, path, body=None, query=None, url=None, key=None, timeout=None):
        self.calls.append((method, path, body, query))
        future = (datetime.now(timezone.utc) + timedelta(hours=2)).isoformat()
        past = (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat()
        if path == "/api/v1/admin/accounts":
            return {"items": [
                {"id": 7, "name": "plus-01", "status": "active", "schedulable": True,
                 "credentials": {"email": "a@example.com", "plan_type": "plus"},
                 "extra": {"codex_5h_used_percent": 42.5, "codex_5h_reset_at": future,
                           "codex_7d_used_percent": 80, "codex_7d_reset_at": past,
                           "auto_reset_credit_enabled": True,
                           "codex_reset_credit_snapshot": {"available_count": 2, "credits": [
                               {"expires_at": "2026-12-12T00:00:00Z"}, {"expires_at": "2026-12-01T00:00:00Z"}]}}},
                {"id": 8, "name": "pro-01", "status": "error", "error_message": "401", "credentials": {}, "extra": {}}],
                "total": 2}
        if path.endswith("/states/by-accounts"):
            return [{"account_id": 7, "kind": "candy", "last_outcome": "quality_fail", "consecutive_fails": 3, "state": "flagged", "recent": [True, False, False, False]},
                    {"account_id": 8, "kind": "candy", "last_outcome": "infra_error"}]
        if path == "/api/v1/admin/iqtest/plans" and method == "GET":
            return self.plans
        if path == "/api/v1/admin/iqtest/plans" and method == "POST":
            self.plans.append(dict(body, id=1)); return self.plans[-1]
        if path.startswith("/api/v1/admin/iqtest/plans/") and method == "PUT":
            self.plans[0] = dict(body, id=1); return self.plans[0]
        if path.endswith("/sessions/revoke"):
            return {"devices": [], "fetched_at": 2}
        if path.endswith("/sessions"):
            return {"devices": [{"display_name": "Mac", "clients": ["Codex"], "city": "Honolulu", "last_signed_in_at": 1795536860}], "fetched_at": 1}
        if path.endswith("/runs/adhoc"):
            return {"run_id": 99}
        if path.endswith("/generate-auth-url"):
            return {"auth_url": "https://auth.openai.com/oauth/authorize?state=abc", "session_id": "s1"}
        if path.endswith("/create-from-oauth"):
            return {"id": 9, "name": "new", "credentials": {"email": "n@example.com"}}
        return {}


def setup(ctx, monkeypatch):
    fake = FakeSub2api()
    monkeypatch.setattr(gptlink, "call", fake)
    gptlink.clear_cache()
    return fake


def test_requires_login_and_config(ctx, monkeypatch):
    c = ctx.client()
    assert call(c, "get", f"{API}/accounts").status_code == 401
    a = ctx.admin()
    assert call(a, "get", f"{API}/config").get_json() == {"ok": True, "url": "", "hasKey": False}
    assert call(a, "post", f"{API}/config", json={"url": "ftp://x"}).status_code == 400


def test_config_saves_key_encrypted(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    a = ctx.admin()
    r = call(a, "post", f"{API}/config", json={"url": "sub.example.com/", "key": "adm_sc_1_secretvalue"})
    assert r.get_json() == {"ok": True, "url": "https://sub.example.com", "hasKey": True}
    assert fake.calls[0][1] == "/api/v1/admin/accounts"          # 保存前先试连一次
    rows = ctx.sql("SELECT value FROM settings WHERE key='sub2api_key_enc'")
    assert rows and "secretvalue" not in rows[0]["value"]
    assert "secretvalue" not in call(a, "get", f"{API}/config").get_data(as_text=True)


def test_accounts_summary(ctx, monkeypatch):
    setup(ctx, monkeypatch)
    d = call(ctx.admin(), "get", f"{API}/accounts").get_json()
    a, b = d["accounts"]
    assert a["email"] == "a@example.com" and a["plan"] == "plus"
    assert a["fiveHour"]["used"] == 42.5 and a["sevenDay"]["used"] == 0          # 已经重置过的窗口当 0
    assert a["iq"]["label"] == "降智" and a["iq"]["consecutiveFails"] == 3
    assert b["iq"]["label"] == "待确认" and b["status"] == "error" and b["fiveHour"]["used"] is None
    assert a["resets"] == {"known": True, "available": 2, "auto": True,
                           "expiresAt": ["2026-12-01T00:00:00Z", "2026-12-12T00:00:00Z"]}   # 最早过期的排前面
    assert b["resets"]["known"] is False and b["resets"]["available"] is None


def test_plan_test_and_oauth(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    a = ctx.admin()
    assert call(a, "post", f"{API}/plan", json={"enabled": True, "intervalMinutes": 0.5}).get_json()["plan"]["intervalMinutes"] == 1
    call(a, "post", f"{API}/plan", json={"enabled": True, "intervalMinutes": 120})
    assert len(fake.plans) == 1 and fake.plans[0]["platforms"] == ["openai"] and fake.plans[0]["checks"] == [{"kind": "candy", "model": "auto"}]
    assert call(a, "post", f"{API}/test", json={}).get_json()["runId"] == 99
    adhoc = next(x for x in fake.calls if x[1].endswith("/runs/adhoc"))
    assert adhoc[2]["account_ids"] == [7, 8]
    s = call(a, "post", f"{API}/oauth/start", json={}).get_json()
    assert s["sessionId"] == "s1"
    bad = call(a, "post", f"{API}/oauth/finish", json={"sessionId": "s1", "callback": "随便写的"})
    assert bad.status_code == 400
    ok = call(a, "post", f"{API}/oauth/finish", json={"sessionId": "s1", "callback": "http://localhost:1455/auth/callback?code=c123&scope=x&state=abc"}).get_json()
    assert ok["account"]["email"] == "n@example.com"
    create = next(x for x in fake.calls if x[1].endswith("/create-from-oauth"))
    assert create[2] == {"session_id": "s1", "code": "c123", "state": "abc", "concurrency": 10, "priority": 1}


def test_connection_is_reused_and_recovers():
    """和 sub2api 的连接反复用；对方把闲置连接关掉以后，自动重连。"""
    import http.server
    import threading
    conns, drop = [], []

    class H(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def setup(self):
            super().setup()
            conns.append(1)

        def do_GET(self):
            body = b'{"code":0,"data":{"ok":1}}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            if drop:                  # 像服务器闲置超时那样，悄悄把连接关掉
                self.close_connection = True

        def log_message(self, *a):
            pass

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{srv.server_address[1]}"
    try:
        for _ in range(3):
            assert gptlink.call("GET", "/x", url=url, key="k") == {"ok": 1}
        assert len(conns) == 1                       # 三次请求只连了一次
        drop.append(1)
        assert gptlink.call("GET", "/x", url=url, key="k") == {"ok": 1}   # 这次回完以后服务器关掉了连接
        drop.clear()
        import time as _t
        _t.sleep(0.05)
        assert gptlink.call("GET", "/x", url=url, key="k") == {"ok": 1}   # 发现连接断了，自动重连
        assert len(conns) == 2
    finally:
        srv.shutdown()


def test_sessions_cached_summary_and_revoke(ctx, monkeypatch):
    # 登录设备：列表上的数量走缓存；退出设备转给 sub2api，并把缓存换成退出后的列表
    fake = setup(ctx, monkeypatch)
    gptlink._sessions.clear()
    a = ctx.admin()
    d = call(a, "get", f"{API}/accounts/7/sessions").get_json()
    assert d["ok"] and d["sessions"]["devices"][0]["clients"] == ["Codex"]
    assert fake.calls[-1][:2] == ("GET", "/api/v1/admin/openai/accounts/7/sessions")
    n = len(fake.calls)
    call(a, "get", f"{API}/accounts/7/sessions")
    assert len(fake.calls) == n                       # 10 分钟内用缓存
    call(a, "get", f"{API}/accounts/7/sessions?fresh=1")
    assert len(fake.calls) == n + 1
    assert call(a, "post", f"{API}/accounts/7/sessions/revoke", json={}).status_code == 400
    r = call(a, "post", f"{API}/accounts/7/sessions/revoke", json={"session_id": "us_x"}).get_json()
    assert r["ok"] and r["sessions"]["devices"] == []
    assert fake.calls[-1][:3] == ("POST", "/api/v1/admin/openai/accounts/7/sessions/revoke", {"session_id": "us_x"})
    assert call(a, "get", f"{API}/accounts/7/sessions").get_json()["sessions"]["devices"] == []


def test_sessions_brief_flags_other_places():
    data = {"devices": [{"city": "Honolulu", "country": "US"}, {"city": "Honolulu", "country": "US"}, {"city": "Moscow", "country": "RU"}, {}]}
    assert gptlink.sessions_brief(data) == {"n": 4, "odd": 1, "usual": "Honolulu, US"}
    assert gptlink.sessions_brief(None) == {"n": 0, "odd": 0, "usual": ""}
