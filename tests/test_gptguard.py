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
                        8: [dev("cur8", current=True), dev("x8")],
                        10: [dev("cur10", current=True), dev("p1"), dev("p2", city="Tokyo")]}
        self.revoked = []
        self.items = [{"id": 7, "name": "pro-01", "type": "oauth", "credentials": {"plan_type": "pro"}},
                      {"id": 8, "name": "pro-02", "type": "oauth", "credentials": {"plan_type": "pro"}},
                      {"id": 10, "name": "plus-01", "type": "oauth", "credentials": {"plan_type": "plus"}},
                      {"id": 9, "name": "apikey", "type": "apikey"}]
        self.fail = set()          # 这些会话踢的时候报错
        self.on_revoke = None      # 踢完一个之后调用（模拟同一轮里有人在页面上改设置）

    def __call__(self, method, path, body=None, query=None, url=None, key=None, timeout=None):
        if path == "/api/v1/admin/accounts":
            return {"items": [dict(a) for a in self.items]}
        aid = int(path.split("/accounts/")[1].split("/")[0])
        if path.endswith("/sessions/revoke"):
            assert not any(d["session_id"] == body["session_id"] and d["is_current_device"] for d in self.devices[aid])
            if body["session_id"] in self.fail:
                raise gptlink.Sub2apiError("OpenAI 暂时出错")
            self.revoked.append((aid, body["session_id"]))
            if self.on_revoke:
                self.on_revoke()
            self.devices[aid] = [d for d in self.devices[aid] if d["session_id"] != body["session_id"]]
        return {"devices": [dict(d) for d in self.devices[aid]], "fetched_at": 1}


def setup(ctx, monkeypatch):
    fake = Fake()
    monkeypatch.setattr(gptlink, "call", fake)
    monkeypatch.setattr(gptlink, "get_config", lambda: ("http://s", "k"))
    gptlink._sessions.clear()
    gptguard._plans["at"] = 0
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
    assert g["enabled"] and [e["act"] for e in g["log"]] == ["kick", "kick"] and g["log"][0]["name"] == "pro-01"
    # 列表上的数量也带上未授权个数
    s = call(a, "get", f"{API}/sessions/summary").get_json()["counts"]
    assert s["7"]["guard"] == "on" and s["7"]["unauth"] == 0 and s["8"]["guard"] == "idle"
    assert s["10"]["guard"] == "watch" and s["10"]["n"] == 3 and s["10"]["unauth"] == 0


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


def test_plus_accounts_are_only_watched(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    monkeypatch.setattr(gptguard, "SETTLE", 0)
    a = ctx.admin()
    r = call(a, "get", f"{API}/accounts/10/guard").get_json()
    assert r["guard"]["state"] == "watch" and r["guard"]["unauth"] == 0 and len(r["sessions"]["devices"]) == 3
    assert call(a, "post", f"{API}/accounts/10/guard/allow", json={"session_id": "p1", "allow": True}).status_code == 400
    assert call(a, "post", f"{API}/accounts/10/guard/open", json={"minutes": 10}).status_code == 400
    # 就算以前存过授权记录，Plus 账号也不踢
    with ctx.app.app_context():
        gptguard.update(lambda g: gptguard.acct(g, 10)["allow"].append("p1"))
        gptguard.run_once()
    assert all(aid != 10 for aid, _ in fake.revoked)
    assert len(fake.devices[10]) == 3
    # 手动退出 Plus 账号的设备还是可以
    assert call(a, "post", f"{API}/accounts/10/sessions/revoke", json={"session_id": "p2"}).get_json()["guard"]["state"] == "watch"


def test_pro_account_can_be_set_free(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    monkeypatch.setattr(gptguard, "SETTLE", 0)
    a = ctx.admin()
    call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "mine", "allow": True})
    r = call(a, "post", f"{API}/accounts/7/guard/limit", json={"limit": False}).get_json()
    assert r["guard"]["state"] == "free" and r["guard"]["unauth"] == 0
    assert call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "other1", "allow": True}).status_code == 400
    assert call(a, "post", f"{API}/accounts/7/guard/open", json={"minutes": 10}).status_code == 400
    assert call(a, "post", f"{API}/accounts/10/guard/limit", json={"limit": True}).status_code == 400
    with ctx.app.app_context():
        gptguard.run_once()
    assert fake.revoked == []                      # 不限制：不踢
    assert call(a, "get", f"{API}/sessions/summary").get_json()["counts"]["7"]["guard"] == "free"
    # 恢复限制：授权记录还在，按原来的授权踢
    r = call(a, "post", f"{API}/accounts/7/guard/limit", json={"limit": True}).get_json()
    assert r["guard"]["state"] == "on" and r["guard"]["devices"]["mine"] == "allow"
    with ctx.app.app_context():
        gptguard.run_once()
    assert sorted(fake.revoked) == [(7, "other1"), (7, "other2")]


def test_settings_changed_mid_round_are_respected(ctx, monkeypatch):
    """算完要踢谁之后，同一轮里刚设成不限制的号，剩下的不再踢"""
    fake = setup(ctx, monkeypatch)
    monkeypatch.setattr(gptguard, "SETTLE", 0)
    a = ctx.admin()
    call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "mine", "allow": True})
    fake.on_revoke = lambda: gptguard.update(lambda g: gptguard.acct(g, 7).update(free=True))
    with ctx.app.app_context():
        gptguard.run_once()
    assert len(fake.revoked) == 1                  # 踢了第一个，第二个前看到已经不限制了
    assert len(fake.devices[7]) == 3


def test_failed_kick_is_logged_once_per_hour(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    monkeypatch.setattr(gptguard, "SETTLE", 0)
    a = ctx.admin()
    call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "mine", "allow": True})
    fake.fail = {"other1"}
    with ctx.app.app_context():
        gptguard.run_once()
        gptguard.run_once()
        acts = [(e["act"], e["who"]) for e in gptguard.load()["log"]]
    assert [x[0] for x in acts].count("fail") == 1 and [x[0] for x in acts].count("kick") == 1
    monkeypatch.setattr(gptguard, "FAIL_QUIET", 0)
    with ctx.app.app_context():
        gptguard.run_once()
        assert [e["act"] for e in gptguard.load()["log"]].count("fail") == 2
    fake.fail = set()
    with ctx.app.app_context():
        gptguard.run_once()
        g = gptguard.load()
    assert (7, "other1") in fake.revoked and not g["accounts"]["7"].get("failed")


def test_empty_device_list_keeps_authorizations(ctx, monkeypatch):
    """这次没查对（连 sub2api 自己那个都没有）时，不清掉授权记录"""
    fake = setup(ctx, monkeypatch)
    a = ctx.admin()
    call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "mine", "allow": True})
    fake.devices[7] = []
    with ctx.app.app_context():
        gptguard.run_once()
        assert gptguard.load()["accounts"]["7"]["allow"] == ["mine"]


def test_quiet_round_writes_only_the_check_time(ctx, monkeypatch):
    setup(ctx, monkeypatch)
    saves = []
    orig = gptguard.save
    monkeypatch.setattr(gptguard, "save", lambda g: (saves.append(1), orig(g)))
    with ctx.app.app_context():
        gptguard.run_once()
    assert len(saves) == 1


def test_overview_and_recent_records(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    monkeypatch.setattr(gptguard, "SETTLE", 0)
    a = ctx.admin()
    call(a, "post", f"{API}/accounts/7/guard/allow", json={"session_id": "mine", "allow": True})
    call(a, "post", f"{API}/accounts/8/guard/limit", json={"limit": False})
    with ctx.app.app_context():
        gptguard.run_once()
    rows = {r["id"]: r for r in call(a, "get", f"{API}/guard").get_json()["guard"]["accounts"]}
    assert set(rows) == {7, 8}                     # 只列 Pro 号
    assert rows[7]["state"] == "on" and rows[7]["n"] == 2 and rows[7]["allowed"] == 1 and rows[7]["kicks"] == 2 and rows[7]["lastKick"]
    assert rows[8]["state"] == "free" and rows[8]["kicks"] == 0 and rows[7]["name"] == "pro-01"
    r = call(a, "get", f"{API}/accounts/7/guard").get_json()["guard"]
    assert [e["act"] for e in r["recent"]] == ["kick", "kick"]
    # 不限制的号也标出授权过的设备
    call(a, "post", f"{API}/accounts/7/guard/limit", json={"limit": False})
    r = call(a, "get", f"{API}/accounts/7/guard").get_json()["guard"]
    assert r["state"] == "free" and r["devices"]["mine"] == "allow" and r["devices"]["cur"] == "current"


def test_new_account_is_not_mistaken_for_plus(ctx, monkeypatch):
    fake = setup(ctx, monkeypatch)
    a = ctx.admin()
    call(a, "get", f"{API}/accounts/7/guard")                                  # 套餐缓存里还没有 11
    fake.items.append({"id": 11, "name": "pro-new", "type": "oauth", "credentials": {"plan_type": "pro"}})
    fake.devices[11] = [dev("cur11", current=True), dev("n1")]
    r = call(a, "get", f"{API}/accounts/11/guard").get_json()["guard"]
    assert r["state"] == "idle"
