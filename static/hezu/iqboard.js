'use strict';
// GPT 账号（网页版）：数据来自用户自己的 sub2api，由本站服务器转发（Key 不会到浏览器）。和 App 里的同一套功能。
(function () {
  // 浅色打底（和手机 App 同一套颜色）：按智商状态上色
  function tinted(el, color) { if (el && color) { el.classList.add('tinted'); el.style.setProperty('--tint', color); } return el; }
  const root = document.getElementById('gpt');
  if (!root) return;
  const showErr = m => { const b = document.createElement('div'); b.className = 'banner bad'; b.textContent = '页面出错：' + m + '（请截图发给我）'; root.prepend(b); };
  window.addEventListener('error', e => showErr((e.message || e) + (e.filename ? ' @' + e.filename.split('/').pop() + ':' + e.lineno : '')));
  window.addEventListener('unhandledrejection', e => showErr(e.reason && e.reason.message || String(e.reason)));
  root.innerHTML = '<div class="top"><h1>GPT 账号</h1></div><div class="view"><div class="group"><div class="empty">加载中…</div></div></div>';
  let CSRF = root.dataset.csrf;
  const API = '/api/app/gpt/';

  // ---------- 小工具 ----------
  function h(tag, attrs) {
    const el = document.createElement(tag);
    if (attrs) for (const k in attrs) {
      const v = attrs[k];
      if (v == null || v === false) continue;
      if (k === 'class') el.className = v;
      else if (k === 'text') el.textContent = v;
      else if (k.slice(0, 2) === 'on') el.addEventListener(k.slice(2), v);
      else if (k in el && k !== 'list') el[k] = v;
      else el.setAttribute(k, v);
    }
    for (let i = 2; i < arguments.length; i++) add(el, arguments[i]);
    return el;
  }
  function add(el, c) { if (c == null || c === false) return; if (Array.isArray(c)) c.forEach(x => add(el, x)); else el.append(c); }
  function setKids(el) { el.replaceChildren(); for (let i = 1; i < arguments.length; i++) add(el, arguments[i]); }

  async function api(method, path, body) {
    const send = () => fetch(API + path, {
      method, credentials: 'same-origin',
      headers: Object.assign(method !== 'GET' ? { 'X-CSRFToken': CSRF } : {}, body != null ? { 'Content-Type': 'application/json' } : {}),
      body: body == null ? undefined : JSON.stringify(body),
    });
    let r = await send();
    if (method !== 'GET' && r.status === 400) {
      const c = await fetch('/api/app/session', { credentials: 'same-origin' }).then(x => x.json()).catch(() => null);
      if (c && c.csrf) { CSRF = c.csrf; r = await send(); }
    }
    if (r.status === 401) { location.href = '/admin/login?next=/admin/gpt'; throw new Error('登录已过期'); }
    const d = await r.json().catch(() => ({}));
    if (!r.ok || d.ok === false) throw new Error(d.error || '出错了（' + r.status + '）');
    return d;
  }

  function dialog(title, body, buttons, cls) {
    const d = h('dialog', { class: 'dlg' + (cls ? ' ' + cls : '') });
    const close = v => { d.close(); d.remove(); if (d._done) d._done(v); };
    d.append(h('h3', { text: title }), h('div', { class: 'body' }, body),
      h('div', { class: 'foot' }, buttons.map(b => h('button', { class: 'btn ' + (b.cls || ''), type: 'button', text: b.text, onclick: async () => { if (b.run && await b.run() === false) return; close(b.value); } }))));
    d.addEventListener('cancel', e => { e.preventDefault(); close(undefined); });
    document.body.append(d); d.showModal();
    return new Promise(res => { d._done = res; });
  }
  const confirmBox = (t, m, ok, danger) => dialog(t, m, [{ text: '取消' }, { text: ok, cls: danger ? 'danger' : 'primary', value: true }]);
  let toastEl, toastTimer;
  function toast(t) {
    if (!toastEl) { toastEl = h('div', { class: 'vtoast', role: 'status' }); document.body.append(toastEl); }
    toastEl.textContent = t; toastEl.classList.add('show');
    clearTimeout(toastTimer); toastTimer = setTimeout(() => toastEl.classList.remove('show'), 1800);
  }
  async function copy(t, label) { try { await navigator.clipboard.writeText(t); toast('已复制' + (label || '')); } catch (e) { toast('浏览器不让复制'); } }

  const fmt = new Intl.DateTimeFormat('zh-CN', { timeZone: 'Asia/Shanghai', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false });
  const time = iso => { const d = new Date(iso); return isNaN(d) ? (iso || '') : fmt.format(d).replace(/\//g, '-'); };
  function until(iso) {
    const s = Math.round((new Date(iso) - Date.now()) / 1000);
    if (!iso || isNaN(s)) return '';
    if (s <= 0) return '已重置';
    const hh = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60);
    return hh >= 24 ? Math.floor(hh / 24) + ' 天 ' + hh % 24 + ' 小时后重置' : hh ? hh + ' 小时 ' + m + ' 分后重置' : Math.max(1, m) + ' 分钟后重置';
  }
  const iqCls = l => l === '正常' ? 'good' : l === '降智' ? 'bad' : 'muted';

  // ---------- 登录守护共用 ----------
  const ACT = { kick: ['已踢掉', 'bad'], allow: ['自动授权', 'good'], fail: ['踢失败', 'muted'] };
  const logRow = (e, withName) => h('div', { class: 'gpt-hrow' },
    h('span', { class: 'gpt-badge ' + (ACT[e.act] || ACT.fail)[1], text: (ACT[e.act] || ACT.fail)[0] }),
    withName ? h('b', { class: 'small', text: e.name }) : null,
    h('span', { class: 'small faint', text: e.who + (e.error ? ' · ' + e.error : '') }),
    h('span', { class: 'spacer' }),
    h('span', { class: 'small faint', title: new Date(e.t * 1000).toLocaleString(), text: ago(e.t) }));
  // 这个 Pro 号要不要限制登录设备；返回接口结果，取消了返回 null
  async function setLimit(a, on) {
    if (!on && !await confirmBox('不限制这个号？', '「' + (a.name || a.email) + '」以后不再自动踢设备，只看登录数量。\n已经授权的设备会留着，随时可以恢复限制。', '不限制')) return null;
    const r = await api('POST', 'accounts/' + a.id + '/guard/limit', { limit: on });
    toast(on ? '已恢复限制，3 分钟后开始守护' : '这个号不再限制登录设备');
    return r;
  }

  // ---------- 状态 ----------
  let S = { configured: null, url: '', accounts: [], plan: {}, filter: '', runId: null, run: {}, error: '' };

  // 第一次打开页面：连接设置已经写在页面里，账号列表可以用服务器 15 秒内的缓存；之后（改了东西、测试完）都拿最新的
  let first = true;
  async function load() {
    try {
      const root = document.getElementById('gpt');
      const c = first && root && 'url' in root.dataset ? { url: root.dataset.url, hasKey: !!root.dataset.hasKey } : await api('GET', 'config');
      const q = first ? '' : '?fresh=1';
      first = false;
      S.url = c.url; S.configured = !!(c.url && c.hasKey);
      if (S.configured) {
        const [a, p] = await Promise.all([api('GET', 'accounts' + q), api('GET', 'plan' + q).catch(() => ({ plan: {} }))]);
        S.accounts = a.accounts; S.plan = p.plan || {};
        loadDeviceCounts(q);
      }
      S.error = '';
    } catch (e) { S.error = e.message; }
    try { render(); } catch (e) { showErr(e.message + ' ' + ((e.stack || '').split('\n')[1] || '').trim()); }
  }

  // 账号列表上的登录设备数（服务器缓存 10 分钟；查完再画一次）
  let devLoading = false;
  function loadDeviceCounts(q) {
    if (devLoading) return;
    devLoading = true;
    api('GET', 'sessions/summary' + (q || '')).then(d => { S.dev = d.counts || {}; render(); })
      .catch(() => { S.dev = S.dev || {}; }).finally(() => { devLoading = false; });
  }
  function deviceChip(a) {
    if (!S.dev) return h('span', { class: 'faint', text: '设备…' });
    const c = S.dev[String(a.id)];
    if (!c) return null;
    if (c.error) return h('button', { class: 'gpt-devchip muted', type: 'button', title: c.error, text: '设备 ?', onclick: () => detail(a) });
    if (c.guard === 'on' || c.guard === 'settle') {
      return h('button', { class: 'gpt-devchip' + (c.unauth ? ' odd' : ' guard'), type: 'button',
        title: c.unauth ? c.unauth + ' 个没授权的登录，' + (c.guard === 'on' ? '下次检查会自动踢掉' : '改完授权 3 分钟后开始踢') : '只有授权的设备登录着',
        onclick: () => detail(a) }, '🛡 ' + c.n + ' 台设备' + (c.unauth ? ' · ' + c.unauth + ' 个未授权' : ''));
    }
    if (c.guard === 'watch' || c.guard === 'free') {
      return h('button', { class: 'gpt-devchip' + (c.odd ? ' odd' : ''), type: 'button', title: (c.odd ? '有 ' + c.odd + ' 个登录不在常用地点（' + c.usual + '）。' : '') + (c.guard === 'free' ? '这个号设成了不限制登录设备，只看数量' : 'Plus 账号只监测设备数量，不会自动踢'),
        onclick: () => detail(a) }, '💻 ' + c.n + ' 台设备' + (c.odd ? ' · ' + c.odd + ' 个异地' : '') + (c.guard === 'free' ? ' · 不限制' : ''));
    }
    const off = c.guard === 'off';
    return h('button', { class: 'gpt-devchip' + (c.odd ? ' odd' : ''), type: 'button', title: (c.odd ? '有 ' + c.odd + ' 个登录不在常用地点（' + c.usual + '）。' : '') + (off ? '登录守护已关闭（右上角「登录守护」里打开）' : '还没标记授权设备，登录守护没开始'),
      onclick: () => detail(a) }, '💻 ' + c.n + ' 台设备' + (c.odd ? ' · ' + c.odd + ' 个异地' : '') + (off ? ' · 守护已关' : ' · 未设授权'));
  }

  // ---------- 页面 ----------
  function render() {
    const top = h('div', { class: 'top' }, h('h1', { text: 'GPT 账号' }),
      S.configured ? h('span', { class: 'sub', text: '来自 ' + S.url.replace(/^https?:\/\//, '') }) : null, h('span', { class: 'spacer' }),
      S.configured ? [h('button', { class: 'btn', type: 'button', text: '🛡 登录守护', onclick: guardDialog }),
        h('button', { class: 'btn', type: 'button', text: '连接设置', onclick: setupDialog }),
        h('button', { class: 'btn primary', type: 'button', text: '＋ 授权登录', onclick: authDialog })] : null);
    const view = h('div', { class: 'view' });
    setKids(root, top, view);
    if (S.configured === false) return setKids(view, setupCard());
    if (S.configured === null) return setKids(view, h('div', { class: 'group' }, h('div', { class: 'empty', text: S.error || '加载中…' })));
    const list = sorted().filter(a => !S.filter || a.iq.label === S.filter);
    const plusN = S.accounts.filter(isPlus).length;
    setKids(view,
      counts(),
      planCard(),
      S.error ? h('div', { class: 'banner bad' }, S.error) : null,
      h('div', { class: 'group' },
        h('div', { class: 'group-head' }, h('span', { class: 'group-title', text: showPlus ? '账号' : 'Pro 账号' }), h('span', { class: 'pill', text: list.length + ' 个' }),
          plusN ? h('button', { class: 'btn small gpt-plus-toggle', type: 'button', onclick: toggleShowPlus, text: showPlus ? '隐藏 Plus 账号' : '显示 Plus 账号（' + plusN + '）' }) : null,
          h('span', { class: 'group-sum', text: '智商状态看最近一次糖果题（正确答案 21）；连续答错 3 次标记降智' })),
        list.length ? h('div', { class: 'gpt-list' }, list.map(accountRow))
          : h('div', { class: 'empty', text: S.accounts.length ? '没有这一类的账号。' : 'sub2api 里还没有 GPT 账号，点右上角「授权登录」添加。' })));
  }

  // 主要看 Pro 账号：Plus 账号默认收起来，点「显示 Plus 账号」才出来（记在这个浏览器里）
  const isPlus = a => /^plus/i.test(a.plan || '');
  let showPlus = false;
  try { showPlus = localStorage.getItem('gpt.showPlus') === '1'; } catch (e) { /* 隐私模式 */ }
  function toggleShowPlus() {
    showPlus = !showPlus;
    try { localStorage.setItem('gpt.showPlus', showPlus ? '1' : '0'); } catch (e) { /* 隐私模式 */ }
    render();
  }
  const visible = () => S.accounts.filter(a => showPlus || !isPlus(a));

  function sorted() {
    const order = { '降智': 0, '待确认': 1, '正常': 2 };
    return visible().sort((a, b) => (order[a.iq.label] ?? 3) - (order[b.iq.label] ?? 3) || a.name.localeCompare(b.name));
  }

  function counts() {
    const n = l => visible().filter(a => a.iq.label === l).length;
    const tile = (l, cls) => h('button', { class: 'tile gpt-count ' + cls + (S.filter === l ? ' on' : ''), type: 'button', onclick: () => { S.filter = S.filter === l ? '' : l; render(); } },
      h('div', { class: 'k', text: l }), h('div', { class: 'v', text: String(n(l)) }), h('div', { class: 's', text: S.filter === l ? '再点一下显示全部' : '点一下只看这一类' }));
    return h('div', { class: 'tiles gpt-tiles' }, tile('正常', 'good'), tile('降智', 'bad'), tile('待确认', 'muted'));
  }

  function planCard() {
    const on = !!S.plan.enabled, minutes = S.plan.intervalMinutes || 360;
    const toggle = h('input', { type: 'checkbox', checked: on, onchange: () => savePlan(toggle.checked, minutes) });
    // 间隔自己填多少分钟：改完按回车或点别处就保存
    const num = h('input', { type: 'number', min: '1', step: '1', inputmode: 'numeric', value: String(minutes), disabled: !on, 'aria-label': '间隔分钟数',
      onkeydown: e => { if (e.key === 'Enter') { e.preventDefault(); num.blur(); } },
      onchange: () => {
        const m = Math.round(+num.value);
        if (!(m >= 1)) { num.value = String(minutes); toast('间隔至少 1 分钟'); return; }
        if (m !== minutes) savePlan(true, m);
      } });
    const sel = h('label', { class: 'gpt-every' + (on ? '' : ' off') }, '每', num, '分钟');
    const running = S.runId != null;
    const done = (S.run.pass || 0) + (S.run.quality_fail || 0) + (S.run.infra_error || 0) + (S.run.skipped || 0);
    return h('div', { class: 'group gpt-plan' },
      h('label', { class: 'gpt-switch' }, toggle, h('span', { class: 'track' }), h('span', null, h('b', { text: '定期智商测试' }),
        h('small', { text: on && S.plan.nextRunAt ? '下次 ' + time(S.plan.nextRunAt) : '在 sub2api 里定时测糖果题，只测 GPT 账号' }))),
      sel,
      h('span', { class: 'spacer' }),
      h('button', { class: 'btn', type: 'button', disabled: running, onclick: () => testRun([]) },
        running ? '测试中 ' + done + '/' + (S.run.accounts || '…') : '▶ 立即测试全部账号'));
  }

  async function savePlan(enabled, minutes) {
    try { S.plan = (await api('POST', 'plan', { enabled, intervalMinutes: minutes })).plan; toast(enabled ? '已开启定期测试' : '已关闭定期测试'); }
    catch (e) { toast(e.message); }
    render();
  }

  async function testRun(ids) {
    try {
      const d = await api('POST', 'test', { account_ids: ids });
      S.runId = d.runId; S.run = { status: 'running' }; render(); toast(ids.length ? '已开始测试' : '已开始测试全部账号');
      while (S.runId != null) {
        await new Promise(r => setTimeout(r, 4000));
        try { S.run = (await api('GET', 'runs/' + S.runId)).run; } catch (e) { continue; }
        if (S.run.status !== 'running') { S.runId = null; await load(); toast('测试完成：答对 ' + (S.run.pass || 0) + '，答错 ' + (S.run.quality_fail || 0)); }
        else render();
      }
    } catch (e) { toast(e.message); }
  }

  function bar(label, w, cls) {
    const used = w && w.used != null ? w.used : null;
    return h('div', { class: 'gpt-bar' },
      h('div', { class: 'gpt-bar-head' }, h('span', { text: label }), h('b', { class: used >= 90 ? 'neg' : '', text: used == null ? '—' : Math.round(used) + '%' })),
      h('div', { class: 'gpt-track' }, h('i', { class: (used >= 90 ? 'hi ' : '') + cls, style: 'width:' + Math.min(100, Math.max(0, used || 0)) + '%' })),
      h('small', { text: w && w.resetAt ? until(w.resetAt) : ' ' }));
  }

  function dots(recent) {
    return h('span', { class: 'gpt-dots' }, (recent || []).slice(-8).map(ok => h('i', { class: ok ? 'ok' : 'no' })), (recent || []).length ? null : h('small', { class: 'faint', text: '还没测过' }));
  }

  const day = iso => { const d = new Date(iso); return isNaN(d) ? '' : (d.getMonth() + 1) + '-' + d.getDate(); };
  // 重置次数（sub2api 每次刷新额度时记下来的）
  function resetBadge(r) {
    if (!r) return null;
    if (!r.known) return h('span', { class: 'gpt-reset unknown', title: '在详情里点「刷新额度」后显示', text: '重置 ?' });
    const t = r.available ? '重置 ' + r.available + ' 次' : '没有重置次数';
    const tip = (r.expiresAt || []).map(e => day(e) + ' 到期').join('、') + (r.auto ? (r.expiresAt.length ? '；' : '') + '已开启自动重置' : '');
    return h('span', { class: 'gpt-reset' + (r.available ? '' : ' none'), title: tip || null, text: t + (r.available && r.expiresAt[0] ? ' · ' + day(r.expiresAt[0]) + ' 到期' : '') + (r.auto ? ' · 自动' : '') });
  }
  function resetText(r) {
    if (!r || !r.known) return '还没刷新过，点上面的「刷新额度」';
    return (r.available ? r.available + ' 次' : '0 次') + (r.expiresAt.length ? '（' + r.expiresAt.map(e => day(e) + ' 到期').join('、') + '）' : '') + (r.auto ? ' · 已开启自动重置' : '');
  }

  function accountRow(a) {
    const iq = a.iq;
    const status = a.status === 'error' ? h('span', { class: 'neg', text: '出错' }) : !a.schedulable ? h('span', { class: 'warn', text: '已暂停调度' })
      : a.rateLimitResetAt && until(a.rateLimitResetAt) !== '已重置' ? h('span', { class: 'warn', text: '限流中' }) : h('span', { class: 'faint', text: '正常调度' });
    return tinted(h('div', { class: 'gpt-row' },
      h('div', { class: 'gpt-who' },
        h('div', null, h('b', { text: a.name || a.email }), a.plan ? h('span', { class: 'gpt-plan-tag', text: a.plan }) : null),
        a.email && a.email !== a.name ? h('button', { class: 'gpt-email', type: 'button', title: '点一下复制', text: a.email, onclick: () => copy(a.email, '邮箱') }) : null,
        h('div', { class: 'gpt-meta' }, status, deviceChip(a), resetBadge(a.resets), a.lastUsedAt ? h('span', { class: 'faint', text: '最近使用 ' + time(a.lastUsedAt) }) : null)),
      h('div', { class: 'gpt-iq' },
        h('span', { class: 'gpt-badge ' + iqCls(iq.label), text: iq.label + (iq.label === '降智' && iq.consecutiveFails > 1 ? ' ×' + iq.consecutiveFails : '') }),
        dots(iq.recent)),
      bar('5 小时', a.fiveHour, 'c5'),
      bar('7 天', a.sevenDay, 'c7'),
      h('div', { class: 'gpt-actions' },
        h('button', { class: 'btn small', type: 'button', text: '测一次', onclick: () => testRun([a.id]) }),
        h('button', { class: 'btn small', type: 'button', text: '详情', onclick: () => detail(a) }))),
      iq.label === '正常' ? '#0a8558' : iq.label === '降智' ? '#d32f4c' : '#8891a5');
  }

  // ---------- 详情 ----------
  async function detail(a) {
    const info = h('div', { class: 'gpt-kv' });
    const kv = (k, v) => v ? [h('span', { class: 'muted', text: k }), h('span', { text: v })] : null;
    setKids(info, kv('账号', a.email), kv('名称', a.name), kv('套餐', a.plan), kv('订阅到期', a.subscriptionExpiresAt && time(a.subscriptionExpiresAt)),
      kv('状态', a.status === 'error' ? '出错：' + a.error : a.schedulable ? '正常调度' : '已暂停调度'),
      kv('训练数据', a.privacy === 'training_off' ? '已关闭' : a.privacy), kv('额度观测于', a.usageUpdatedAt && time(a.usageUpdatedAt)), kv('重置次数', resetText(a.resets)));
    const quotaBox = h('div', { class: 'gpt-quota' }, bar('5 小时', a.fiveHour, 'c5'), bar('7 天', a.sevenDay, 'c7'));
    const quotaInfo = h('div', { class: 'muted small' });
    const hist = h('div', { class: 'gpt-hist' }, h('div', { class: 'faint', text: '加载中…' }));
    const sched = h('input', { type: 'checkbox', checked: a.schedulable, onchange: async () => {
      try { await api('POST', 'accounts/' + a.id + '/schedulable', { schedulable: sched.checked }); toast(sched.checked ? '已恢复调度' : '已暂停调度'); load(); }
      catch (e) { toast(e.message); sched.checked = !sched.checked; }
    } });
    const refresh = h('button', { class: 'btn small', type: 'button', text: '刷新额度', onclick: async () => {
      refresh.disabled = true; refresh.textContent = '刷新中…';
      try {
        const q = (await api('GET', 'accounts/' + a.id + '/quota')).quota || {};
        const rc = q.rate_limit_reset_credits || {}, cr = q.credits || {};
        quotaInfo.textContent = '可用重置次数 ' + (rc.available_count || 0) + ' · 点数 ' + (cr.unlimited ? '无限' : (cr.balance || '—')) + ' · ' + ((q.rate_limit || {}).limit_reached ? '已到上限' : '当前可用');
        await load(); const fresh = S.accounts.find(x => x.id === a.id); if (fresh) setKids(quotaBox, bar('5 小时', fresh.fiveHour, 'c5'), bar('7 天', fresh.sevenDay, 'c7'));
      } catch (e) { quotaInfo.textContent = e.message; }
      refresh.disabled = false; refresh.textContent = '刷新额度';
    } });
    api('GET', 'accounts/' + a.id + '/results').then(d => {
      setKids(hist, d.results.length ? d.results.map(r => {
        const o = r.outcome, label = o === 'pass' ? '答对' : o === 'quality_fail' ? '答错' : o === 'skipped' ? '跳过' : '请求失败';
        return h('div', { class: 'gpt-hrow' },
          h('span', { class: 'gpt-badge ' + (o === 'pass' ? 'good' : o === 'quality_fail' ? 'bad' : 'muted'), text: label }),
          h('span', { class: 'mono small', text: r.model || '' }),
          h('span', { class: 'small faint', text: (r.reason || '') + (r.detail ? ' · ' + r.detail : '') }),
          h('span', { class: 'spacer' }),
          h('span', { class: 'small faint', text: (r.duration_ms ? (r.duration_ms / 1000).toFixed(1) + ' 秒 · ' : '') + time(r.created_at) }));
      }) : h('div', { class: 'faint', text: '还没有测试记录' }));
    }).catch(e => setKids(hist, h('div', { class: 'neg', text: e.message })));
    // 登录设备：点了才去 ChatGPT 查（每次都会用这个账号的令牌请求一次）
    const devBox = h('div', { class: 'gpt-devs' }, h('div', { class: 'faint small', text: '加载中…' }));
    const devBtn = h('button', { class: 'btn small', type: 'button', text: '重新查询', onclick: () => loadDevices(a, devBox, devBtn, true) });
    loadDevices(a, devBox, devBtn, false);
    await dialog(a.name || a.email, [
      info,
      h('div', { class: 'gpt-sec' }, h('b', { text: '额度' }), refresh), quotaBox, quotaInfo,
      h('div', { class: 'gpt-sec' }, h('b', { text: '操作' })),
      h('div', { class: 'gpt-ops' },
        h('button', { class: 'btn small', type: 'button', text: '测一次智商', onclick: () => testRun([a.id]) }),
        h('label', { class: 'check' }, sched, '参与调度'),
        h('button', { class: 'btn small danger', type: 'button', text: '删除这个账号', onclick: async () => {
          if (!await confirmBox('删除这个 GPT 账号？', '会从 sub2api 里删除「' + (a.name || a.email) + '」，不能恢复。', '删除', true)) return;
          try { await api('DELETE', 'accounts/' + a.id); toast('已删除'); document.querySelector('dialog.gpt-detail')?.close(); load(); } catch (e) { toast(e.message); }
        } })),
      h('div', { class: 'gpt-sec' }, h('b', { text: '登录设备' }), devBtn), devBox,
      h('div', { class: 'gpt-sec' }, h('b', { text: '智商测试记录（糖果题，正确答案 21）' })), hist,
    ], [{ text: '关闭', cls: 'primary' }], 'gpt-detail');
  }

  function ago(sec) {
    if (!sec) return '';
    const d = Math.max(0, Date.now() / 1000 - sec);
    return d < 3600 ? Math.max(1, Math.round(d / 60)) + ' 分钟前' : d < 86400 ? Math.round(d / 3600) + ' 小时前' : Math.round(d / 86400) + ' 天前';
  }
  async function loadDevices(a, box, btn, fresh) {
    btn.disabled = true; btn.textContent = '查询中…';
    try { const r = await api('GET', 'accounts/' + a.id + '/guard' + (fresh ? '?fresh=1' : '')); drawDevices(a, box, btn, r.sessions || {}, r.guard); }
    catch (e) { setKids(box, h('div', { class: 'neg small', text: e.message })); }
    btn.disabled = false; btn.textContent = '重新查询';
  }
  function drawDevices(a, box, btn, s, g) {
    g = g || { state: 'idle', devices: {} };
    const list = s.devices || [];
    const placeOf = d => [d.city, d.region, d.country].filter(Boolean).join(', ');
    const freq = {}; list.forEach(d => { const p = placeOf(d); if (p) freq[p] = (freq[p] || 0) + 1; });
    const usual = Object.keys(freq).sort((x, y) => freq[y] - freq[x])[0] || '';
    const odd = list.filter(d => placeOf(d) && placeOf(d) !== usual).length;
    S.dev = S.dev || {}; S.dev[String(a.id)] = { n: list.length, odd, usual, guard: g.state, unauth: g.unauth || 0 };   // 列表上的数字跟着更新
    const redraw = r => { drawDevices(a, box, btn, r.sessions || {}, r.guard); render(); };
    const guarding = g.state === 'on' || g.state === 'settle';
    const openLeft = g.openUntil ? Math.max(1, Math.round((g.openUntil - Date.now() / 1000) / 60)) : 0;
    const openBtn = openLeft
      ? h('button', { class: 'btn small', type: 'button', text: '结束放行（还剩 ' + openLeft + ' 分钟）', onclick: async () => {
        try { redraw(await api('POST', 'accounts/' + a.id + '/guard/open', { minutes: 0 })); } catch (e) { toast(e.message); } } })
      : h('button', { class: 'btn small', type: 'button', text: '允许新设备登录 10 分钟', title: '这 10 分钟里新登录的设备自动算授权（自己的设备退出后重新登录、换了新设备时用）', onclick: async () => {
        try { redraw(await api('POST', 'accounts/' + a.id + '/guard/open', { minutes: 10 })); toast('10 分钟内新登录的设备会自动授权'); } catch (e) { toast(e.message); } } });
    const free = g.state === 'free';
    const watch = g.state === 'watch' || free;
    const limitBtn = on => h('button', { class: 'btn small', type: 'button', text: on ? '恢复限制' : '不限制这个号',
      title: on ? '恢复后按之前的授权继续守护，3 分钟后开始踢没授权的设备' : '不限制后只看设备数量，不会自动踢；已授权的设备会留着',
      onclick: async e => {
        e.target.disabled = true;
        try { const r = await setLimit(a, on); if (r) redraw(r); else e.target.disabled = false; }
        catch (err) { toast(err.message); e.target.disabled = false; }
      } });
    const head = free ? h('div', { class: 'gpt-guard watch' }, h('div', { class: 'small' }, h('b', { text: '不限制' }), ' 这个 Pro 号不限制登录设备，只看数量，不会自动踢；需要的话可以手动退出某台设备。标着「已授权」的设备恢复限制后继续放行。'), limitBtn(true))
      : watch ? h('div', { class: 'gpt-guard watch' }, h('div', { class: 'small' }, h('b', { text: '只监测' }), ' Plus 账号只看登录设备数量，不用授权，也不会自动踢；需要的话可以手动退出某台设备。'))
      : h('div', { class: 'gpt-guard ' + g.state },
      h('div', { class: 'small' }, h('b', { text: g.state === 'on' ? '🛡 守护中' : g.state === 'settle' ? '🛡 马上开始守护' : g.state === 'off' ? '登录守护已关闭' : '登录守护：还没授权设备' }),
        ' ' + (g.state === 'idle' ? '把你自己的设备点「授权」，其他没授权的会被自动踢掉（每 5 分钟检查一次）。' :
          g.state === 'settle' ? '刚改过授权，3 分钟后开始踢没授权的设备，趁现在把要留的都授权好。' :
          g.state === 'on' ? '没授权的设备每 5 分钟检查一次，自动踢掉。' : '在页面右上角「登录守护」里打开。')),
      h('div', { class: 'gpt-guard-btns' }, openBtn, limitBtn(false)));
    setKids(box, head,
      h('div', { class: 'small ' + (odd ? 'neg' : 'muted'), text: list.length + ' 个登录会话' + (usual ? '，大多在 ' + usual : '') + (odd ? '；有 ' + odd + ' 个在别的地方' : '') }),
      list.map(d => {
        const p = placeOf(d), mark = (g.devices || {})[d.session_id] || 'no';
        const bad = guarding ? mark === 'no' : (p && p !== usual);
        const where = [d.display_name, (d.clients || []).join('、'), p].filter(Boolean).join(' · ');
        let ctl;
        if (d.is_current_device) {
          ctl = h('span', { class: 'gpt-badge muted', title: '这是 sub2api 自己用来调用这个账号的登录；永远放行，不能退出', text: 'sub2api 在用' });
        } else {
          const allowed = mark === 'allow';
          const tog = h('button', { class: 'btn small' + (allowed ? ' on' : ''), type: 'button', text: allowed ? '✓ 已授权' : mark === 'open' ? '放行中' : '授权',
            title: allowed ? '点一下取消授权' : '授权后不会被自动踢', onclick: async e => {
              e.target.disabled = true;
              try { redraw(await api('POST', 'accounts/' + a.id + '/guard/allow', { session_id: d.session_id, allow: !allowed })); toast(allowed ? '已取消授权' : '已授权这台设备'); }
              catch (err) { toast(err.message); e.target.disabled = false; }
            } });
          const out = h('button', { class: 'btn small danger', type: 'button', text: '退出', onclick: async e => {
            if (!await confirmBox('退出这台设备？', '让「' + (a.name || a.email) + '」在这台设备上退出登录：\n' + where + '\n\n对方要重新输入密码和验证码才能再登录。', '退出', true)) return;
            e.target.disabled = true; e.target.textContent = '退出中…';
            try { redraw(await api('POST', 'accounts/' + a.id + '/sessions/revoke', { session_id: d.session_id })); toast('已退出这台设备'); }
            catch (err) { toast(err.message); e.target.disabled = false; e.target.textContent = '退出'; }
          } });
          ctl = h('div', { class: 'gpt-dev-ctl' }, watch ? null : tog, out);
        }
        return h('div', { class: 'gpt-dev' + (bad ? ' odd' : '') + (mark === 'allow' ? ' ok' : '') },
          h('div', { class: 'gpt-dev-main' },
            h('div', null, h('b', { text: d.display_name || '未知设备' }), (d.clients || []).map(c => h('span', { class: 'gpt-badge ' + (/codex/i.test(c) ? 'muted' : 'good'), text: c })),
              guarding && mark === 'no' ? h('span', { class: 'gpt-badge bad', text: '未授权 · 会被踢' }) : null,
              watch && mark === 'allow' ? h('span', { class: 'gpt-badge good', title: '恢复限制后这台继续放行', text: '已授权' }) : null),
            h('div', { class: 'small faint', text: [d.description, p, d.session_id_tail ? '…' + d.session_id_tail : ''].filter(Boolean).join(' · ') })),
          h('div', { class: 'small faint r', text: '最近 ' + ago(d.last_signed_in_at) + (d.created_at ? '\n首次 ' + new Date(d.created_at * 1000).toLocaleDateString() : '') }),
          ctl);
      }),
      list.length ? null : h('div', { class: 'faint', text: '没有登录着的设备' }),
      (g.recent || []).length ? h('div', { class: 'gpt-recent' }, h('div', { class: 'small muted', text: '这个号最近的守护记录' }), g.recent.map(e => logRow(e, false))) : null,
      h('div', { class: 'faint small', text: watch ? '查询结果会缓存 10 分钟，点「重新查询」拿最新的。退出后对方要重新登录。' : '查询结果会缓存 10 分钟，点「重新查询」拿最新的。授权认的是这一次登录：设备退出后再登录会变成新的一条，先点「允许新设备登录 10 分钟」再登录就行。' }));
  }

  // ---------- 登录守护 ----------
  async function guardDialog() {
    const box = h('div', null, h('div', { class: 'faint', text: '加载中…' }));
    const draw = g => {
      const sw = h('input', { type: 'checkbox', checked: g.enabled, onchange: async () => {
        try { draw((await api('POST', 'guard', { enabled: sw.checked })).guard); toast(sw.checked ? '登录守护已打开' : '登录守护已关闭'); render(); } catch (e) { toast(e.message); sw.checked = !sw.checked; }
      } });
      const run = h('button', { class: 'btn small', type: 'button', text: '立即检查一次', onclick: async () => {
        run.disabled = true; run.textContent = '检查中…';
        try { const r = await api('POST', 'guard/run'); draw(r.guard); toast(r.result && r.result.busy ? '正在检查，稍等' : '检查完了，踢掉 ' + ((r.result || {}).kicked || 0) + ' 个'); loadDeviceCounts('?fresh=1'); }
        catch (e) { toast(e.message); run.disabled = false; run.textContent = '立即检查一次'; }
      } });
      const st = { on: ['🛡 守护中', 'good'], settle: ['🛡 马上开始', 'good'], idle: ['未授权设备', 'muted'], free: ['不限制', 'muted'], off: ['已关闭', 'muted'] };
      const accts = g.accounts || [];
      const row = r => {
        const acc = S.accounts.find(x => x.id === r.id) || { id: r.id, name: r.name };
        const [label, cls] = st[r.state] || st.idle;
        const btn = h('button', { class: 'btn small', type: 'button', text: r.state === 'free' ? '恢复限制' : '不限制',
          title: r.state === 'free' ? '恢复后按之前的授权继续守护' : '这个号不再自动踢设备，只看数量', onclick: async () => {
            btn.disabled = true;
            try { if (await setLimit(acc, r.state === 'free')) { draw((await api('GET', 'guard')).guard); loadDeviceCounts(); } else btn.disabled = false; }
            catch (e) { toast(e.message); btn.disabled = false; }
          } });
        return h('div', { class: 'gpt-hrow' },
          h('span', { class: 'gpt-badge ' + cls, text: label }),
          h('button', { class: 'gpt-name', type: 'button', title: '打开这个号的登录设备', text: r.name, onclick: () => { box.closest('dialog')?.close(); detail(acc); } }),
          h('span', { class: 'small faint', text: [r.n == null ? '' : r.n + ' 台设备', r.allowed ? r.allowed + ' 台已授权' : '', r.unauth ? r.unauth + ' 个未授权' : '',
            r.kicks ? '踢过 ' + r.kicks + ' 次（最近 ' + ago(r.lastKick) + '）' : ''].filter(Boolean).join(' · ') }),
          h('span', { class: 'spacer' }), btn);
      };
      setKids(box,
        h('label', { class: 'check' }, sw, '打开登录守护（Pro 账号）'),
        h('div', { class: 'small muted', text: '每 5 分钟检查一次 Pro 账号的登录设备，没授权的自动退出；不想限制的 Pro 号可以在下面点「不限制」。Plus 账号只监测设备数量。账号还没授权任何设备时不会踢；sub2api 自己的登录永远放行。点账号名打开它的登录设备去授权。' }),
        h('div', { class: 'gpt-ops' }, run, h('span', { class: 'small faint', text: g.last ? '上次检查 ' + ago(g.last) : '还没检查过' })),
        g.error ? h('div', { class: 'neg small', text: g.error }) : null,
        accts.length ? h('div', { class: 'gpt-sec' }, h('b', { text: 'Pro 账号' })) : null,
        accts.length ? h('div', { class: 'gpt-devs' }, accts.map(row)) : null,
        h('div', { class: 'gpt-sec' }, h('b', { text: '记录' })),
        g.log.length ? h('div', { class: 'gpt-devs' }, g.log.map(e => logRow(e, true))) : h('div', { class: 'faint small', text: '还没有踢过设备' }));
    };
    api('GET', 'guard').then(r => draw(r.guard)).catch(e => setKids(box, h('div', { class: 'neg', text: e.message })));
    await dialog('登录守护', [box], [{ text: '关闭', cls: 'primary' }], 'gpt-detail');
  }

  // ---------- 授权登录 ----------
  async function authDialog() {
    let session = '';
    const err = h('div', { class: 'neg' });
    const link = h('div', { class: 'small muted' });
    const cb = h('textarea', { rows: 3, placeholder: 'http://localhost:1455/auth/callback?code=…&state=…', spellcheck: false });
    const name = h('input', { type: 'text', placeholder: '名称（可不填，默认用邮箱）' });
    const open = h('button', { class: 'btn primary', type: 'button', text: '1. 打开授权页面', onclick: async () => {
      try {
        const d = await api('POST', 'oauth/start', {});
        session = d.sessionId; window.open(d.authUrl, '_blank', 'noopener');
        setKids(link, '已在新标签页打开（30 分钟内有效）。没弹出来的话：', h('a', { href: d.authUrl, target: '_blank', rel: 'noopener', text: '点这里打开' }));
        open.textContent = '重新打开授权页面';
      } catch (e) { err.textContent = e.message; }
    } });
    await dialog('授权登录 GPT', [
      h('div', { class: 'muted', text: '在打开的 OpenAI 页面里，用要添加的 GPT 账号登录并同意授权。' }), open, link,
      h('label', { class: 'field' }, '2. 登录完浏览器会跳到一个 http://localhost 开头、打不开的页面（这是正常的），把地址栏的完整地址粘贴到这里', cb),
      h('label', { class: 'field' }, '名称', name), err,
    ], [{ text: '取消' }, { text: '添加', cls: 'primary', run: async () => {
      if (!session) { err.textContent = '请先打开授权页面并登录'; return false; }
      try { const d = await api('POST', 'oauth/finish', { sessionId: session, callback: cb.value.trim(), name: name.value.trim() }); toast('已添加 ' + (d.account.email || '')); load(); }
      catch (e) { err.textContent = e.message; return false; }
    } }], 'gpt-auth');
  }

  // ---------- 连接设置 ----------
  function setupForm(done) {
    const url = h('input', { type: 'text', value: S.url, placeholder: 'https://api.example.com', spellcheck: false, autocomplete: 'off' });
    const key = h('input', { type: 'password', placeholder: S.configured ? '管理员 API Key（不改就留空）' : '管理员 API Key', autocomplete: 'off' });
    const err = h('div', { class: 'neg' });
    const save = async () => {
      err.textContent = '';
      try { const b = { url: url.value.trim() }; if (key.value.trim()) b.key = key.value.trim(); await api('POST', 'config', b); toast('已连接 sub2api'); done && done(); await load(); return true; }
      catch (e) { err.textContent = e.message; return false; }
    };
    return { save, el: [
      h('label', { class: 'field' }, 'sub2api 地址', url),
      h('label', { class: 'field' }, '管理员 API Key', key),
      h('div', { class: 'muted small gpt-help' },
        'GPT 账号、额度和智商测试都在你自己的 sub2api 里，这里只是读取和操作。\nKey 在 sub2api 后台创建：系统设置 → 安全与认证 → 管理员访问密钥 → 创建管理密钥，并勾选「全权访问」（不勾选的话读不到智商测试，也不能授权登录）。Key 只显示一次。\nKey 加密保存在本站服务器上，不会发到浏览器或手机。'),
      err] };
  }
  function setupCard() {
    const f = setupForm();
    return h('div', { class: 'group gpt-setup' }, h('div', { class: 'group-head' }, h('span', { class: 'group-title', text: '连接 sub2api' })),
      h('div', { class: 'gpt-setup-body' }, f.el, h('button', { class: 'btn primary', type: 'button', text: '保存并连接', onclick: f.save })));
  }
  async function setupDialog() {
    const f = setupForm();
    await dialog('连接设置', f.el, [{ text: '取消' }, { text: '保存', cls: 'primary', run: f.save }]);
  }

  load();
})();
