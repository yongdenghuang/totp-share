"""GPT 登录守护：标记授权设备、放行窗口、后台踢未授权会话。全部是假数据。"""
import time

import gptguard
import gptlink
from conftest import BASE_URL

API = "/api/app/gpt"


def call(c, method, path, **kw):
    return getattr(c, method)(path, base_url=BASE_URL, **kw)


def dev(sid, created=1000, current=False, city="Honolulu"):
    return {"session_id": sid, "display_name": "Computer", "description": "Computer · Windows 10",
            "clients": ["ChatGPT Web"], "city": city, "country": "US",
            "created_at": created, "last_signed_in_at": created, "is_current_device": current}


class Fake:
    def __init__(self):
        self.devices = {7: [dev("cur", current=True), dev("mine"), dev("other1"), dev("other2", city="Tokyo")],
                        8: [dev("cur8", current=True), dev("x8")]}
        self.revoked = []

    def __call__(self, method, path, body=None, query=None, url=None, key=None, timeout=None):
        if path == "/api/v1/admin/accounts":
            return {"items": [{"id": 7, "name": "plus-01", "type": "oauth"}, {"id": 8, "name": "plus-02", "type": "oauth"},
                              {"id": 9, "name": "apikey", "type": "apikey"}]}
        aid = int(path.split("/accounts/")[1].split("/")[0])
        if path.endswith("/sessions/revoke"):
            assert not any(d["session_id"] == body["session_id"] and d["is_current_device"] for d in self.devices[aid])
            self.revoked.append((aid, body["session_id"]))
            self.devices[aid] = [d for d in self.devices[aid] if d["session_id"] != body["session_id"]]
        return {"devices": [dict(d) for d in self.devices[aid]], "fetched_at": 1}


def setup(ctx, monkeypatch):
    fake = Fake()
    monkeypatch.setattr(gptlink, "call", fake)
    monkeypatch.setattr(gptlink, "get_config", lambda: ("http://s", "k"))
    gptlink._sessions.clear()
    return fake


def test_nothing_marked_kicks_nobody(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    a = ctx.admin()
    r = call(a, "get", f"{API}/accounts/7/guard").get_json()
    assert r["guard"]["state"] == "idle" and r["guard"]["unauth"] == 3
    assert r["guard"]["devices"]["cur"] == "current"
    with ctx.app.app_context():
        gptguard.run_once()
    assert fake.revoked == []


def test_marked_account_kicks_others_after_settle(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    a = ctx.admin()
    assert call(a, "post", f"{API}/accounts/7/guard/allow", json={}).status_code == 400
    r = call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "mine", "allow": True}).get_json()
    assert r["guard"]["state"] == "settle" and r["guard"]["devices"]["mine"] == "allow"
    with ctx.app.app_context():
        gptguard.run_once()
    assert fake.revoked == []                     # 刚改过，先不踢
    monkeypatch.setattr(gptguard, "SETTLE", 0)
    with ctx.app.app_context():
        gptguard.run_once()
    assert sorted(fake.revoked) == [(7, "other1"), (7, "other2")]   # 账号 8 没标记，不动
    assert [d["session_id"] for d in fake.devices[7]] == ["cur", "mine"]
    g = call(a, "get", f"{API}/guard").get_json()["guard"]
    assert g["enabled"] and [e["act"] for e in g["log"]] == ["kick", "kick"] and g["log"][0]["name"] == "plus-01"
    # 列表上的数量也带上未授权个数
    s = call(a, "get", f"{API}/sessions/summary").get_json()["counts"]
    assert s["7"]["guard"] == "on" and s["7"]["unauth"] == 0 and s["8"]["guard"] == "idle"


def test_open_window_authorizes_new_logins(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    monkeypatch.setattr(gptguard, "SETTLE", 0)
    a = ctx.admin()
    call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "mine", "allow": True})
    r = call(a, "post", f"{API}/accounts/7/guard/open", json={"minutes": 10}).get_json()
    assert r["guard"]["openUntil"] > time.time()
    fake.devices[7].append(dev("relogin", created=int(time.time())))     # 窗口里新登录的
    with ctx.app.app_context():
        gptguard.run_once()
    left = [d["session_id"] for d in fake.devices[7]]
    assert "relogin" in left and "other1" not in left
    with ctx.app.app_context():
        g = gptguard.load()
    assert set(g["accounts"]["7"]["allow"]) == {"mine", "relogin"}
    # 取消授权后下一轮就踢
    call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "relogin", "allow": False})
    call(a, "post", f"{API}/accounts/7/guard/open", json={"minutes": 0})
    with ctx.app.app_context():
        gptguard.run_once()
    assert "relogin" not in [d["session_id"] for d in fake.devices[7]]


def test_disabled_does_nothing(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    monkeypatch.setattr(gptguard, "SETTLE", 0)
    a = ctx.admin()
    call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "mine", "allow": True})
    assert call(a, "post", f"{API}/guard", json={"enabled": False}).get_json()["guard"]["enabled"] is False
    with ctx.app.app_context():
        gptguard.run_once()
    assert fake.revoked == []
    assert call(a, "get", f"{API}/accounts/7/guard").get_json()["guard"]["state"] == "off"
