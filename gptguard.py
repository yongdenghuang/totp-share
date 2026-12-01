"""GPT 账号登录守护：自己标记「授权设备」，没标记的登录会话后台自动退出（踢掉）。

ChatGPT 给的设备信息很粗（十几个会话都是「Windows 10 · 网页 · US」），没法按设备特征认，
所以授权是认具体的登录会话（session_id）。授权过的设备退出再登录会变成新会话，
这时候在账号上点「允许新设备登录 10 分钟」，这段时间里新登录的会话自动算授权。

规则：
- 只守护 Pro 账号；Plus 账号只监测设备数量，不授权、不踢。
- Pro 账号也可以单独设成「不限制」（free），跟 Plus 一样只看数量；授权记录留着，恢复限制后接着用。
- sub2api 自己正在用的会话（is_current_device）永远放行，sub2api 也会拒绝退出它。
- 一个账号还没标记任何授权设备时不踢（避免刚上线就把所有人踢光），页面上会提示。
- 刚改过授权的账号等 3 分钟再踢，留时间把几台设备都标完。
- 每个账号每轮最多踢 10 个，剩下的下一轮继续。

数据存在 settings 表的 gpt_guard（JSON）里。后台线程每 5 分钟检查一次。
"""
import json
import os
import threading
import time

from flask import jsonify, request

import gptlink

KEY = "gpt_guard"
EVERY = 300           # 每 5 分钟检查一次
SETTLE = 180          # 改完授权 3 分钟后才踢
OPEN_DEFAULT = 10     # 允许新设备登录：默认 10 分钟
MAX_KICK = 10         # 每个账号每轮最多踢几个
LOG_KEEP = 100
_core = None
_lock = threading.Lock()      # 读改写 gpt_guard 时加锁（页面和后台线程都会改）
_run_lock = threading.Lock()  # 同一时间只跑一轮检查
_wake = threading.Event()
_thread = None


# ---------- 存取 ----------
def load():
    try:
        g = json.loads(_core.get_setting(KEY) or "{}")
    except ValueError:
        g = {}
    if not isinstance(g, dict):
        g = {}
    g.setdefault("enabled", True)
    g.setdefault("accounts", {})
    g.setdefault("log", [])
    return g


def save(g):
    g["log"] = (g.get("log") or [])[:LOG_KEEP]
    _core.set_setting(KEY, json.dumps(g, ensure_ascii=False, separators=(",", ":")))


def acct(g, aid):
    a = g["accounts"].setdefault(str(aid), {})
    a.setdefault("allow", [])
    return a


def update(fn):
    with _lock:
        g = load()
        out = fn(g)
        save(g)
        return out if out is not None else g


# ---------- 哪些账号守护 ----------
def guarded(plan):
    """只守护 Pro 账号（plan_type 是 pro 开头的）；Plus 等其他套餐只看设备数量"""
    return str(plan or "").strip().lower().startswith("pro")


def plan_of(a):
    return (a.get("credentials") or {}).get("plan_type") or a.get("parent_plan_type") or ""


_plans = {"at": 0, "map": {}}


def plans(fresh=False):
    """账号 id → 套餐（1 分钟缓存）"""
    if fresh or time.monotonic() - _plans["at"] > 60:
        data = gptlink.call("GET", "/api/v1/admin/accounts", query={"platform": "openai", "page": 1, "page_size": 1000})
        _plans["map"] = {a["id"]: plan_of(a) for a in (data or {}).get("items") or [] if a.get("id") is not None}
        _plans["at"] = time.monotonic()
    return _plans["map"]


# ---------- 判断 ----------
def opened_for(a, d, now=None):
    """这个会话是不是在「允许新设备登录」的时间段里登录的"""
    now = now or time.time()
    start, until = a.get("openFrom") or 0, a.get("openUntil") or 0
    created = d.get("created_at") or 0
    return bool(until and start <= created <= until and created <= now + 60)


def view(g, aid, data, now=None, plan="pro"):
    """给页面看的：每台设备是否授权、这个账号守护状态"""
    now = now or time.time()
    if not guarded(plan):
        devices = (data or {}).get("devices") or []
        return {"state": "watch", "note": "Plus 账号只监测设备数量，不会踢", "unauth": 0, "openUntil": 0, "settleUntil": 0,
                "devices": {d.get("session_id") or "": "current" if d.get("is_current_device") else "watch" for d in devices}}
    a = g["accounts"].get(str(aid)) or {}
    if a.get("free"):
        devices = (data or {}).get("devices") or []
        return {"state": "free", "note": "这个号不限制登录设备，只看数量", "unauth": 0, "openUntil": 0, "settleUntil": 0,
                "devices": {d.get("session_id") or "": "current" if d.get("is_current_device") else "watch" for d in devices}}
    allow = set(a.get("allow") or [])
    devices = (data or {}).get("devices") or []
    marked = [d for d in devices if d.get("session_id") in allow]
    settle = (a.get("changedAt") or 0) + SETTLE
    if not g.get("enabled"):
        state, note = "off", "登录守护已关闭"
    elif not marked:
        state, note = "idle", "还没标记授权设备，暂时不踢"
    elif now < settle:
        state, note = "settle", "刚改过授权，稍后开始踢未授权的设备"
    else:
        state, note = "on", "没授权的设备会被自动踢掉"
    out = {}
    for d in devices:
        sid = d.get("session_id") or ""
        out[sid] = ("current" if d.get("is_current_device") else
                    "allow" if sid in allow else
                    "open" if opened_for(a, d, now) else "no")
    unauth = sum(1 for v in out.values() if v == "no")
    return {"state": state, "note": note, "devices": out, "unauth": unauth,
            "openUntil": (a.get("openUntil") or 0) if (a.get("openUntil") or 0) > now else 0,
            "settleUntil": settle if settle > now else 0}


def plan(g, aid, data, now=None, acct_plan="pro"):
    """这一轮这个账号要做什么：返回 (要自动授权的会话, 要踢的设备)"""
    now = now or time.time()
    if not guarded(acct_plan):
        return [], []
    a = g["accounts"].get(str(aid)) or {}
    if a.get("free"):
        return [], []
    allow = set(a.get("allow") or [])
    devices = (data or {}).get("devices") or []
    grant = [d["session_id"] for d in devices if d.get("session_id") and d["session_id"] not in allow
             and not d.get("is_current_device") and opened_for(a, d, now)]
    allow |= set(grant)
    if not g.get("enabled") or not any(d.get("session_id") in allow for d in devices):
        return grant, []
    if now < (a.get("changedAt") or 0) + SETTLE:
        return grant, []
    kick = [d for d in devices if d.get("session_id") and not d.get("is_current_device")
            and d["session_id"] not in allow]
    return grant, kick[:MAX_KICK]


def _place(d):
    return gptlink.session_place(d)


def _who(d):
    return " · ".join(x for x in (d.get("description") or d.get("display_name"), ", ".join(d.get("clients") or []), _place(d)) if x)


# ---------- 一轮检查 ----------
def run_once():
    if not _run_lock.acquire(blocking=False):
        return {"busy": True}
    try:
        return _run()
    finally:
        _run_lock.release()


def _run():
    url, key = gptlink.get_config()
    g = load()
    if not (url and key):
        return {"skipped": "还没设置 sub2api"}
    data = gptlink.call("GET", "/api/v1/admin/accounts", query={"platform": "openai", "page": 1, "page_size": 1000}, url=url, key=key)
    accounts = [a for a in (data or {}).get("items") or [] if a.get("id") is not None and a.get("type") == "oauth"]
    _plans["map"] = {a["id"]: plan_of(a) for a in accounts}
    _plans["at"] = time.monotonic()
    kicked, errors = 0, []
    for ac in accounts:
        aid, name = ac["id"], ac.get("name") or f"#{ac['id']}"
        try:
            sess = gptlink.call("GET", f"/api/v1/admin/openai/accounts/{aid}/sessions", url=url, key=key, timeout=60)
        except Exception as e:
            errors.append(f"{name}：{str(e)[:100]}")
            continue
        gptlink.sessions_put(aid, sess)
        with _lock:
            g = load()
            grant, kick = plan(g, aid, sess, acct_plan=plan_of(ac))
            a = acct(g, aid)
            present = {d.get("session_id") for d in sess.get("devices") or []}
            # 已经退出的会话不用再记着；放行窗口里新登录的自动加入授权（不限制的号授权记录原样留着）
            if not a.get("free"):
                a["allow"] = [s for s in a["allow"] if s in present] + [s for s in grant if s not in a["allow"]]
            for s in grant:
                d = next((x for x in sess["devices"] if x.get("session_id") == s), {})
                g["log"].insert(0, {"t": int(time.time()), "aid": aid, "name": name, "act": "allow", "who": _who(d)})
            save(g)
        for d in kick:
            try:
                sess = gptlink.call("POST", f"/api/v1/admin/openai/accounts/{aid}/sessions/revoke",
                                    body={"session_id": d["session_id"]}, url=url, key=key, timeout=90)
                gptlink.sessions_put(aid, sess)
                kicked += 1
                entry = {"t": int(time.time()), "aid": aid, "name": name, "act": "kick", "who": _who(d)}
            except Exception as e:
                entry = {"t": int(time.time()), "aid": aid, "name": name, "act": "fail", "who": _who(d), "error": str(e)[:120]}
            update(lambda g, e=entry: g["log"].insert(0, e))
    def fin(g):
        g["last"] = int(time.time())
        g["error"] = "；".join(errors)[:400]
    update(fin)
    return {"kicked": kicked, "errors": errors}


def _loop():
    time.sleep(20)
    while True:
        try:
            with _core.app.app_context():
                if load().get("enabled"):
                    run_once()
        except Exception as e:      # 后台线程不能死
            try:
                with _core.app.app_context():
                    update(lambda g: g.update(error=f"检查出错：{str(e)[:200]}", last=int(time.time())))
            except Exception:
                pass
        _wake.wait(EVERY)
        _wake.clear()


def start_thread():
    global _thread
    if _thread is None and not _core.app.config.get("TESTING") and os.environ.get("GPT_GUARD", "1") != "0":
        _thread = threading.Thread(target=_loop, name="gpt-guard", daemon=True)
        _thread.start()


def status(g=None):
    g = g or load()
    return {"enabled": bool(g.get("enabled")), "last": g.get("last") or 0, "error": g.get("error") or "",
            "every": EVERY, "log": (g.get("log") or [])[:30]}


def install(core):
    global _core
    _core = core
    app, limiter, login_required = core.app, core.limiter, core.login_required
    P = gptlink.PREFIX
    lim = limiter.limit("120 per minute")

    def body():
        d = request.get_json(silent=True)
        return d if isinstance(d, dict) else {}

    @app.before_request
    def gpt_guard_start():
        start_thread()

    @app.route(P + "guard")
    @lim
    @login_required
    def gpt_guard_get():
        return jsonify(ok=True, guard=status())

    @app.route(P + "guard", methods=["POST"])
    @lim
    @login_required
    def gpt_guard_set():
        on = bool(body().get("enabled"))
        g = update(lambda g: g.update(enabled=on))
        return jsonify(ok=True, guard=status(g))

    @app.route(P + "guard/run", methods=["POST"])
    @limiter.limit("6 per minute")
    @login_required
    def gpt_guard_run():
        r = run_once()
        return jsonify(ok=True, result=r, guard=status())

    @app.route(P + "accounts/<int:aid>/guard")
    @lim
    @login_required
    def gpt_guard_account(aid):
        data = gptlink.sessions_cached(aid, lambda: gptlink.call("GET", f"/api/v1/admin/openai/accounts/{aid}/sessions", timeout=60),
                                       fresh=request.args.get("fresh") == "1")
        return jsonify(ok=True, sessions=data, guard=view(load(), aid, data, plan=plans().get(aid, "")))

    @app.route(P + "accounts/<int:aid>/guard/allow", methods=["POST"])
    @lim
    @login_required
    def gpt_guard_allow(aid):
        d = body()
        sid = str(d.get("session_id") or "").strip()
        if not sid:
            return jsonify(ok=False, error="缺少会话"), 400
        on = bool(d.get("allow"))
        if not guarded(plans().get(aid, "")):
            return jsonify(ok=False, error="Plus 账号只监测设备数量，不用授权"), 400
        if (load()["accounts"].get(str(aid)) or {}).get("free"):
            return jsonify(ok=False, error="这个号设成了不限制，先恢复限制再授权"), 400

        def fn(g):
            a = acct(g, aid)
            if on and sid not in a["allow"]:
                a["allow"].append(sid)
            if not on:
                a["allow"] = [s for s in a["allow"] if s != sid]
            a["changedAt"] = int(time.time())
        g = update(fn)
        data = gptlink.sessions_cached(aid, lambda: gptlink.call("GET", f"/api/v1/admin/openai/accounts/{aid}/sessions", timeout=60))
        return jsonify(ok=True, sessions=data, guard=view(g, aid, data, plan=plans().get(aid, "")))

    @app.route(P + "accounts/<int:aid>/guard/limit", methods=["POST"])
    @lim
    @login_required
    def gpt_guard_limit(aid):
        """这个 Pro 号要不要限制登录设备。不限制 = 只看数量、不踢；恢复限制时等 3 分钟再踢。"""
        on = bool(body().get("limit"))
        if not guarded(plans().get(aid, "")):
            return jsonify(ok=False, error="Plus 账号本来就只监测设备数量"), 400

        def fn(g):
            a = acct(g, aid)
            if on:
                a.pop("free", None)
                a["changedAt"] = int(time.time())
            else:
                a["free"] = True
        g = update(fn)
        data = gptlink.sessions_cached(aid, lambda: gptlink.call("GET", f"/api/v1/admin/openai/accounts/{aid}/sessions", timeout=60))
        return jsonify(ok=True, sessions=data, guard=view(g, aid, data, plan=plans().get(aid, "")))

    @app.route(P + "accounts/<int:aid>/guard/open", methods=["POST"])
    @lim
    @login_required
    def gpt_guard_open(aid):
        """允许新设备登录 N 分钟（0 = 关掉）。这段时间里新登录的会话自动算授权。"""
        try:
            minutes = max(0, min(60, int(body().get("minutes", OPEN_DEFAULT))))
        except (TypeError, ValueError):
            minutes = OPEN_DEFAULT
        now = int(time.time())
        if not guarded(plans().get(aid, "")):
            return jsonify(ok=False, error="Plus 账号只监测设备数量，不用放行"), 400
        if (load()["accounts"].get(str(aid)) or {}).get("free"):
            return jsonify(ok=False, error="这个号设成了不限制，不用放行"), 400

        def fn(g):
            a = acct(g, aid)
            if minutes:
                a["openFrom"], a["openUntil"] = now - 60, now + minutes * 60
            else:
                a["openUntil"] = now - 1
        g = update(fn)
        data = gptlink.sessions_cached(aid, lambda: gptlink.call("GET", f"/api/v1/admin/openai/accounts/{aid}/sessions", timeout=60))
        return jsonify(ok=True, sessions=data, guard=view(g, aid, data, plan=plans().get(aid, "")))

    return run_once
