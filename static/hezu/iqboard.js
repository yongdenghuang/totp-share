'use strict';
// GPT 账号（网页版）：数据来自用户自己的 sub2api，由本站服务器转发（Key 不会到浏览器）。和 App 里的同一套功能。
(function () {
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

  // 线条图标（和左侧导航同一种风格）
  const SHIELD = '<path d="M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z"/>';
  const ICONS = {
    shield: SHIELD,
    shieldCheck: SHIELD + '<path d="m9 12 2 2 4-4"/>',
    shieldOff: '<path d="m2 2 20 20"/><path d="M5 5a1 1 0 0 0-1 1v7c0 5 3.5 7.5 7.67 8.94a1 1 0 0 0 .67.01c2.35-.82 4.48-1.97 5.86-3.71"/><path d="M9.31 3.65a12.25 12.25 0 0 0 1.93-1.37 1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1v7a9.8 9.8 0 0 1-.08 1.26"/>',
    laptop: '<path d="M18 5a2 2 0 0 1 2 2v8.53a2 2 0 0 0 .21.9l1.07 2.12a1 1 0 0 1-.9 1.45H3.62a1 1 0 0 1-.9-1.45l1.07-2.12a2 2 0 0 0 .21-.9V7a2 2 0 0 1 2-2z"/><path d="M20.05 15.99H3.95"/>',
    play: '<path d="M6 4.5v15a1 1 0 0 0 1.5.86l12.5-7.5a1 1 0 0 0 0-1.72L7.5 3.64A1 1 0 0 0 6 4.5z" fill="currentColor"/>',
    plus: '<path d="M5 12h14"/><path d="M12 5v14"/>',
    plug: '<path d="M12 22v-5"/><path d="M9 8V2"/><path d="M15 8V2"/><path d="M18 8v5a4 4 0 0 1-4 4h-4a4 4 0 0 1-4-4V8Z"/>',
    refresh: '<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16"/><path d="M8 16H3v5"/>',
    chevron: '<path d="m9 18 6-6-6-6"/>',
    flask: '<path d="M14 2v6a2 2 0 0 0 .25.96l5.5 10.08A2 2 0 0 1 18 22H6a2 2 0 0 1-1.75-2.96l5.5-10.08A2 2 0 0 0 10 8V2"/><path d="M6.45 15h11.1"/><path d="M8.5 2h7"/>',
    clock: '<circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/>',
    eye: '<path d="M2.06 12.35a1 1 0 0 1 0-.7 10.75 10.75 0 0 1 19.88 0 1 1 0 0 1 0 .7 10.75 10.75 0 0 1-19.88 0"/><circle cx="12" cy="12" r="3"/>',
    info: '<circle cx="12" cy="12" r="10"/><path d="M12 16v-4"/><path d="M12 8h.01"/>',
    trash: '<path d="M3 6h18"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>',
    check: '<path d="M20 6 9 17l-5-5"/>',
  };
  function ico(name, size) {
    const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const attrs = { viewBox: '0 0 24 24', width: size || 15, height: size || 15, fill: 'none', stroke: 'currentColor', 'stroke-width': 2,
      'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true', class: 'ico' };
    for (const k in attrs) s.setAttribute(k, attrs[k]);
    s.innerHTML = ICONS[name] || '';
    return s;
  }
  // 头像：账号名的第一个字母，颜色跟着智商状态
  const avatar = (a, cls) => h('span', { class: 'gpt-ava ' + (cls || ''), 'aria-hidden': 'true', text: ((a.name || a.email || '?').trim().charAt(0) || '?').toUpperCase() });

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
    d.append(h('h3', null, title), h('div', { class: 'body' }, body),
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
  const iqText = iq => iq.label + (iq.label === '降智' && iq.consecutiveFails > 1 ? ' ×' + iq.consecutiveFails : '');
  const schedState = a => a.status === 'error' ? ['bad', '出错'] : !a.schedulable ? ['warn', '已暂停调度']
    : a.rateLimitResetAt && until(a.rateLimitResetAt) !== '已重置' ? ['warn', '限流中'] : ['ok', '正常调度'];
  const REASON = { quota_exhausted: '额度用完', answer_mismatch: '答案不对', unknown_error: '出错', rate_limited: '限流', timeout: '超时' };

  // ---------- 登录守护共用 ----------
  const ACT = { kick: ['已踢掉', 'bad'], allow: ['自动授权', 'good'], fail: ['踢失败', 'muted'] };
  const logRow = (e, withName) => {
    const what = e.who + (e.error ? ' · ' + e.error : '');
    return h('div', { class: 'gpt-hrow' },
      h('span', { class: 'gpt-badge ' + (ACT[e.act] || ACT.fail)[1], text: (ACT[e.act] || ACT.fail)[0] }),
      withName ? h('b', { class: 'small gpt-log-name', text: e.name }) : null,
      h('span', { class: 'gpt-why small faint', title: what, text: what }),
      h('span', { class: 'gpt-when small faint', title: new Date(e.t * 1000).toLocaleString(), text: ago(e.t) }));
  };
  // 弹窗里的小节：标题、灰色说明、右边的按钮
  const sec = (title, note, btn) => h('div', { class: 'gpt-sec' }, h('b', { text: title }), note ? h('span', { class: 'small faint', text: note }) : null, h('span', { class: 'spacer' }), btn || null);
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
    if (!S.dev) return h('span', { class: 'gpt-devchip ghost', text: '设备…' });
    const c = S.dev[String(a.id)];
    if (!c) return null;
    const chip = (cls, icon, text, title) => h('button', { class: 'gpt-devchip ' + cls, type: 'button', title, onclick: () => detail(a) }, ico(icon, 12), text);
    if (c.error) return chip('muted', 'laptop', '设备 ?', c.error);
    const odd = c.odd ? '有 ' + c.odd + ' 个登录不在常用地点（' + c.usual + '）。' : '';
    const where = c.odd ? ' · ' + c.odd + ' 个异地' : '';
    if (c.guard === 'on' || c.guard === 'settle') {
      return chip(c.unauth ? 'odd' : 'guard', 'shieldCheck', c.n + ' 台设备' + (c.unauth ? ' · ' + c.unauth + ' 个未授权' : ''),
        c.unauth ? c.unauth + ' 个没授权的登录，' + (c.guard === 'on' ? '下次检查会自动踢掉' : '改完授权 3 分钟后开始踢') : '登录守护中：只有授权的设备登录着');
    }
    if (c.guard === 'free') return chip(c.odd ? 'odd' : '', 'shieldOff', c.n + ' 台设备' + where + ' · 不限制', odd + '这个号设成了不限制登录设备，只看数量');
    if (c.guard === 'watch') return chip(c.odd ? 'odd' : '', 'laptop', c.n + ' 台设备' + where, odd + 'Plus 账号只监测设备数量，不会自动踢');
    if (c.guard === 'off') return chip(c.odd ? 'odd' : '', 'shieldOff', c.n + ' 台设备' + where + ' · 守护已关', odd + '登录守护已关闭（右上角「登录守护」里打开）');
    return chip(c.odd ? 'odd' : 'idle', 'shield', c.n + ' 台设备' + where + ' · 未设授权', odd + '还没标记授权设备，登录守护没开始');
  }

  // ---------- 页面 ----------
  function render() {
    const top = h('div', { class: 'top' }, h('h1', { text: 'GPT 账号' }),
      S.configured ? h('span', { class: 'sub', text: '来自 ' + S.url.replace(/^https?:\/\//, '') }) : null, h('span', { class: 'spacer' }),
      S.configured ? [h('button', { class: 'btn', type: 'button', onclick: guardDialog }, ico('shieldCheck'), '登录守护'),
        h('button', { class: 'btn', type: 'button', onclick: setupDialog }, ico('plug'), '连接设置'),
        h('button', { class: 'btn primary', type: 'button', onclick: authDialog }, ico('plus'), '授权登录')] : null);
    const view = h('div', { class: 'view' });
    setKids(root, top, view);
    if (S.configured === false) return setKids(view, setupCard());
    if (S.configured === null) return setKids(view, h('div', { class: 'group' }, h('div', { class: 'empty', text: S.error || '加载中…' })));
    const list = sorted().filter(a => !S.filter || a.iq.label === S.filter);
    const plusN = S.accounts.filter(isPlus).length;
    const seg = (on, label, n, fn) => h('button', { class: on ? 'on' : '', type: 'button', 'aria-pressed': on ? 'true' : 'false', onclick: fn }, label, h('b', { text: String(n) }));
    setKids(view,
      counts(),
      planCard(),
      S.error ? h('div', { class: 'banner bad' }, S.error) : null,
      h('div', { class: 'group gpt-table' },
        h('div', { class: 'group-head' },
          h('span', { class: 'group-title', text: '账号' }),
          plusN ? h('div', { class: 'gpt-seg', role: 'group', 'aria-label': '显示哪些账号' },
            seg(!showPlus, 'Pro', S.accounts.length - plusN, () => { if (showPlus) toggleShowPlus(); }),
            seg(showPlus, '全部', S.accounts.length, () => { if (!showPlus) toggleShowPlus(); })) : h('span', { class: 'pill', text: list.length + ' 个' }),
          S.filter ? h('button', { class: 'gpt-filter', type: 'button', title: '显示全部', onclick: () => { S.filter = ''; render(); } }, '只看「' + S.filter + '」', h('span', { 'aria-hidden': 'true', text: '×' })) : null,
          h('span', { class: 'group-sum' }, ico('info', 13), '智商看最近一次糖果题（正确答案 21）')),
        list.length ? h('div', { class: 'gpt-list' },
          h('div', { class: 'gpt-thead', 'aria-hidden': 'true' }, h('span', { text: '账号' }), h('span', { text: '智商' }), h('span', { text: '5 小时额度' }), h('span', { text: '7 天额度' }), h('span')),
          list.map(accountRow))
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
    const vis = visible();
    const tip = { '正常': '最近一次糖果题答对', '降智': '最近一次糖果题答错', '待确认': '请求失败或还没测过' };
    const tile = (l, cls) => {
      const n = vis.filter(a => a.iq.label === l).length, on = S.filter === l;
      return h('button', { class: 'gpt-tile ' + cls + (on ? ' on' : ''), type: 'button', 'aria-pressed': on ? 'true' : 'false',
        title: on ? '再点一下显示全部' : '只看「' + l + '」的账号', onclick: () => { S.filter = on ? '' : l; render(); } },
        h('span', { class: 'k' }, h('i', { class: 'dot' }), l),
        h('span', { class: 'v' + (n ? '' : ' zero'), text: String(n) }),
        h('span', { class: 's', text: on ? '正在筛选，再点显示全部' : tip[l] }));
    };
    return h('div', { class: 'gpt-tiles' }, tile('正常', 'good'), tile('降智', 'bad'), tile('待确认', 'muted'), guardTile(vis));
  }

  // 登录守护这一格：几个号在守护，有没有要处理的
  function guardTile(vis) {
    const of = a => (S.dev && S.dev[String(a.id)]) || {}, pro = vis.filter(a => !isPlus(a));
    const on = pro.filter(a => of(a).guard === 'on' || of(a).guard === 'settle').length;
    const free = pro.filter(a => of(a).guard === 'free').length, idle = pro.filter(a => of(a).guard === 'idle').length;
    const off = pro.some(a => of(a).guard === 'off');
    const unauth = pro.reduce((t, a) => t + (of(a).guard === 'on' || of(a).guard === 'settle' ? of(a).unauth || 0 : 0), 0);
    // 最要紧的放前面：有没授权的登录 > 还没授权设备的号 > 不限制的号
    const sub = !S.dev ? '查询中…' : off ? '点开可以打开' :
      [unauth ? unauth + ' 个未授权登录' : '', idle ? idle + ' 个号还没授权设备' : '', free ? free + ' 个不限制' : ''].filter(Boolean).slice(0, 2).join(' · ') || '只有授权的设备登录着';
    return h('button', { class: 'gpt-tile guard' + (unauth ? ' alert' : '') + (off ? ' off' : ''), type: 'button', title: '打开登录守护', onclick: guardDialog },
      h('span', { class: 'k' }, ico('shieldCheck', 14), '登录守护'),
      h('span', { class: 'v' + (on || off ? '' : ' zero') }, off ? '已关闭' : String(on), off ? null : h('small', { text: ' 个号守护中' })),
      h('span', { class: 's', text: sub }));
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
        running ? [h('span', { class: 'gpt-spin' }), '测试中 ' + done + '/' + (S.run.accounts || '…')] : [ico('play', 13), '立即测试全部账号']));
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
    const lvl = used >= 90 ? 'hi' : used >= 70 ? 'mid' : '';
    return h('div', { class: 'gpt-bar k-' + cls },
      h('div', { class: 'gpt-bar-head' }, h('span', { class: 'lbl', text: label }),
        h('b', { class: lvl === 'hi' ? 'neg' : lvl === 'mid' ? 'warn' : '', text: used == null ? '—' : Math.round(used) + '%' }),
        h('small', { text: w && w.resetAt ? until(w.resetAt) : '' })),
      h('div', { class: 'gpt-track', role: 'progressbar', 'aria-label': label + '额度用量', 'aria-valuemin': '0', 'aria-valuemax': '100', 'aria-valuenow': used == null ? null : String(Math.round(used)) },
        h('i', { class: (lvl ? lvl + ' ' : '') + cls, style: 'width:' + Math.min(100, Math.max(0, used || 0)) + '%' })));
  }

  function dots(recent) {
    return h('span', { class: 'gpt-dots' }, (recent || []).slice(-8).map(ok => h('i', { class: ok ? 'ok' : 'no', title: ok ? '答对' : '答错' })), (recent || []).length ? null : h('small', { class: 'faint', text: '还没测过' }));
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
    const iq = a.iq, cls = iqCls(iq.label), st = schedState(a);
    return h('div', { class: 'gpt-row ' + cls, onclick: e => { if (!e.target.closest('button, a, input, label')) detail(a); } },
      h('div', { class: 'gpt-who' },
        avatar(a, cls),
        h('div', { class: 'gpt-who-main' },
          h('div', { class: 'gpt-name-line' }, h('b', { text: a.name || a.email, title: a.name || a.email }), a.plan ? h('span', { class: 'gpt-plan-tag', text: a.plan }) : null),
          a.email && a.email !== a.name ? h('button', { class: 'gpt-email', type: 'button', title: '点一下复制', text: a.email, onclick: () => copy(a.email, '邮箱') }) : null,
          h('div', { class: 'gpt-meta' },
            h('span', { class: 'gpt-st ' + st[0], title: a.status === 'error' ? a.error : null, text: st[1] }),
            deviceChip(a), resetBadge(a.resets),
            a.lastUsedAt ? h('span', { class: 'gpt-used', title: '最近一次被调用' }, ico('clock', 12), time(a.lastUsedAt)) : null))),
      h('div', { class: 'gpt-iq' },
        h('span', { class: 'gpt-badge ' + cls, text: iqText(iq) }),
        dots(iq.recent)),
      bar('5 小时', a.fiveHour, 'c5'),
      bar('7 天', a.sevenDay, 'c7'),
      h('div', { class: 'gpt-actions' },
        h('button', { class: 'btn small ghost', type: 'button', title: '马上测一次这个账号的智商', onclick: () => testRun([a.id]) }, ico('flask', 14), '测一次'),
        h('button', { class: 'btn small icon gpt-more', type: 'button', title: '详情', 'aria-label': '详情', onclick: () => detail(a) }, ico('chevron', 16))));
  }

  // ---------- 详情 ----------
  async function detail(a) {
    const iq = a.iq || { label: '' }, cls = iqCls(iq.label), st = schedState(a);
    const title = h('span', { class: 'gpt-dlg-title' }, avatar(a, cls + ' lg'),
      h('span', { class: 'gpt-dlg-name' }, h('span', { class: 'n', text: a.name || a.email }),
        h('span', { class: 'gpt-dlg-sub' }, a.plan ? h('span', { class: 'gpt-plan-tag', text: a.plan }) : null,
          iq.label ? h('span', { class: 'gpt-badge ' + cls, title: '智商状态（最近一次糖果题）', text: iqText(iq) }) : null,
          h('span', { class: 'gpt-st ' + st[0], text: st[1] }))));
    const info = h('div', { class: 'gpt-kv' });
    const kv = (k, v) => v ? [h('span', { class: 'muted', text: k }), h('span', { text: v })] : null;
    setKids(info, kv('账号', a.email), a.name !== a.email ? kv('名称', a.name) : null, kv('订阅到期', a.subscriptionExpiresAt && time(a.subscriptionExpiresAt)),
      kv('状态', a.status === 'error' ? '出错：' + a.error : a.schedulable ? '正常调度' : '已暂停调度'),
      kv('训练数据', a.privacy === 'training_off' ? '已关闭' : a.privacy), kv('额度观测于', a.usageUpdatedAt && time(a.usageUpdatedAt)), kv('重置次数', resetText(a.resets)));
    const quotaBox = h('div', { class: 'gpt-quota' }, bar('5 小时', a.fiveHour, 'c5'), bar('7 天', a.sevenDay, 'c7'));
    const quotaInfo = h('div', { class: 'muted small' });
    const hist = h('div', { class: 'gpt-hist' }, h('div', { class: 'faint', text: '加载中…' }));
    const sched = h('input', { type: 'checkbox', checked: a.schedulable, onchange: async () => {
      try { await api('POST', 'accounts/' + a.id + '/schedulable', { schedulable: sched.checked }); toast(sched.checked ? '已恢复调度' : '已暂停调度'); load(); }
      catch (e) { toast(e.message); sched.checked = !sched.checked; }
    } });
    const refresh = h('button', { class: 'btn small', type: 'button', onclick: async () => {
      refresh.disabled = true; setKids(refresh, h('span', { class: 'gpt-spin' }), '刷新中…');
      try {
        const q = (await api('GET', 'accounts/' + a.id + '/quota')).quota || {};
        const rc = q.rate_limit_reset_credits || {}, cr = q.credits || {};
        quotaInfo.textContent = '可用重置次数 ' + (rc.available_count || 0) + ' · 点数 ' + (cr.unlimited ? '无限' : (cr.balance || '—')) + ' · ' + ((q.rate_limit || {}).limit_reached ? '已到上限' : '当前可用');
        await load(); const fresh = S.accounts.find(x => x.id === a.id); if (fresh) setKids(quotaBox, bar('5 小时', fresh.fiveHour, 'c5'), bar('7 天', fresh.sevenDay, 'c7'));
      } catch (e) { quotaInfo.textContent = e.message; }
      refresh.disabled = false; setKids(refresh, ico('refresh', 13), '刷新额度');
    } }, ico('refresh', 13), '刷新额度');
    api('GET', 'accounts/' + a.id + '/results').then(d => {
      setKids(hist, d.results.length ? d.results.map(r => {
        const o = r.outcome, label = o === 'pass' ? '答对' : o === 'quality_fail' ? '答错' : o === 'skipped' ? '跳过' : '请求失败';
        const why = (REASON[r.reason] || r.reason || '') + (r.detail ? ' · ' + r.detail : '');
        return h('div', { class: 'gpt-hrow' },
          h('span', { class: 'gpt-badge ' + (o === 'pass' ? 'good' : o === 'quality_fail' ? 'bad' : 'muted'), text: label }),
          h('span', { class: 'mono small gpt-model', text: r.model || '' }),
          h('span', { class: 'gpt-why small faint', title: why, text: why }),
          h('span', { class: 'gpt-when small faint', text: (r.duration_ms ? (r.duration_ms / 1000).toFixed(1) + ' 秒 · ' : '') + time(r.created_at) }));
      }) : h('div', { class: 'faint', text: '还没有测试记录' }));
    }).catch(e => setKids(hist, h('div', { class: 'neg', text: e.message })));
    // 登录设备：点了才去 ChatGPT 查（每次都会用这个账号的令牌请求一次）
    const devBox = h('div', { class: 'gpt-devs' }, h('div', { class: 'faint small', text: '加载中…' }));
    const devBtn = h('button', { class: 'btn small', type: 'button', text: '重新查询', onclick: () => loadDevices(a, devBox, devBtn, true) });
    loadDevices(a, devBox, devBtn, false);
    await dialog(title, [
      info,
      sec('额度', null, refresh), quotaBox, quotaInfo,
      sec('操作'),
      h('div', { class: 'gpt-ops' },
        h('button', { class: 'btn small', type: 'button', onclick: () => testRun([a.id]) }, ico('flask', 14), '测一次智商'),
        h('label', { class: 'gpt-switch sm' }, sched, h('span', { class: 'track' }), h('span', { text: '参与调度' })),
        h('span', { class: 'spacer' }),
        h('button', { class: 'btn small danger', type: 'button', onclick: async () => {
          if (!await confirmBox('删除这个 GPT 账号？', '会从 sub2api 里删除「' + (a.name || a.email) + '」，不能恢复。', '删除', true)) return;
          try { await api('DELETE', 'accounts/' + a.id); toast('已删除'); document.querySelector('dialog.gpt-detail')?.close(); load(); } catch (e) { toast(e.message); }
        } }, ico('trash', 14), '删除这个账号')),
      sec('登录设备', null, devBtn), devBox,
      sec('智商测试记录', '糖果题，正确答案 21'), hist,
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
        const b = e.currentTarget; b.disabled = true;
        try { const r = await setLimit(a, on); if (r) redraw(r); else b.disabled = false; }
        catch (err) { toast(err.message); b.disabled = false; }
      } });
    const callout = (kind, icon, title, text, btns) => h('div', { class: 'gpt-guard ' + kind },
      h('span', { class: 'gpt-guard-ico' }, ico(icon, 17)),
      h('div', { class: 'gpt-guard-text' }, h('b', { text: title }), h('span', { class: 'small', text: text })),
      btns ? h('div', { class: 'gpt-guard-btns' }, btns) : null);
    const btns = () => [openBtn, limitBtn(false)];
    const head = free ? callout('free', 'shieldOff', '不限制', '这个 Pro 号不限制登录设备，只看数量，不会自动踢。标着「已授权」的设备恢复限制后继续放行。', [limitBtn(true)])
      : watch ? callout('watch', 'eye', '只监测', 'Plus 账号只看登录设备数量，不用授权，也不会自动踢；需要的话可以手动退出某台设备。')
      : g.state === 'on' ? callout('on', 'shieldCheck', '守护中', '没授权的设备每 5 分钟检查一次，自动踢掉。', btns())
      : g.state === 'settle' ? callout('settle', 'shieldCheck', '马上开始守护', '刚改过授权，3 分钟后开始踢没授权的设备，趁现在把要留的都授权好。', btns())
      : g.state === 'off' ? callout('off', 'shieldOff', '登录守护已关闭', '在页面右上角「登录守护」里打开。', btns())
      : callout('idle', 'shield', '还没授权设备', '把你自己的设备点「授权」，其他没授权的会被自动踢掉（每 5 分钟检查一次）。', btns());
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
          const tog = h('button', { class: 'btn small' + (allowed ? ' on' : ''), type: 'button',
            title: allowed ? '点一下取消授权' : '授权后不会被自动踢', onclick: async e => {
              const b = e.currentTarget; b.disabled = true;
              try { redraw(await api('POST', 'accounts/' + a.id + '/guard/allow', { session_id: d.session_id, allow: !allowed })); toast(allowed ? '已取消授权' : '已授权这台设备'); }
              catch (err) { toast(err.message); b.disabled = false; }
            } }, allowed ? [ico('check', 13), '已授权'] : mark === 'open' ? '放行中' : '授权');
          const out = h('button', { class: 'btn small danger', type: 'button', text: '退出', onclick: async e => {
            const b = e.currentTarget;
            if (!await confirmBox('退出这台设备？', '让「' + (a.name || a.email) + '」在这台设备上退出登录：\n' + where + '\n\n对方要重新输入密码和验证码才能再登录。', '退出', true)) return;
            b.disabled = true; b.textContent = '退出中…';
            try { redraw(await api('POST', 'accounts/' + a.id + '/sessions/revoke', { session_id: d.session_id })); toast('已退出这台设备'); }
            catch (err) { toast(err.message); b.disabled = false; b.textContent = '退出'; }
          } });
          ctl = h('div', { class: 'gpt-dev-ctl' }, watch ? null : tog, out);
        }
        return h('div', { class: 'gpt-dev' + (bad ? ' odd' : '') + (mark === 'allow' ? ' ok' : '') + (d.is_current_device ? ' cur' : '') },
          h('span', { class: 'gpt-dev-ico' }, ico('laptop', 17)),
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
    const box = h('div', { class: 'gpt-guard-panel' }, h('div', { class: 'faint', text: '加载中…' }));
    const st = { on: ['守护中', 'good'], settle: ['马上开始', 'good'], idle: ['还没授权设备', 'warn'], free: ['不限制', 'muted'], off: ['已关闭', 'muted'] };
    const draw = g => {
      const sw = h('input', { type: 'checkbox', checked: g.enabled, onchange: async () => {
        try { draw((await api('POST', 'guard', { enabled: sw.checked })).guard); toast(sw.checked ? '登录守护已打开' : '登录守护已关闭'); loadDeviceCounts(); render(); } catch (e) { toast(e.message); sw.checked = !sw.checked; }
      } });
      const run = h('button', { class: 'btn small', type: 'button', onclick: async () => {
        run.disabled = true; setKids(run, h('span', { class: 'gpt-spin' }), '检查中…');
        try { const r = await api('POST', 'guard/run'); draw(r.guard); toast(r.result && r.result.busy ? '正在检查，稍等' : '检查完了，踢掉 ' + ((r.result || {}).kicked || 0) + ' 个'); loadDeviceCounts('?fresh=1'); }
        catch (e) { toast(e.message); run.disabled = false; setKids(run, ico('refresh', 13), '立即检查'); }
      } }, ico('refresh', 13), '立即检查');
      const accts = g.accounts || [];
      const count = (...states) => accts.filter(r => states.includes(r.state)).length;
      const row = r => {
        const acc = S.accounts.find(x => x.id === r.id) || { id: r.id, name: r.name, iq: { label: '' } };
        const [label, cls] = st[r.state] || st.idle, isFree = r.state === 'free';
        const open = () => { box.closest('dialog')?.close(); detail(acc); };
        const btn = h('button', { class: 'btn small', type: 'button', text: isFree ? '恢复限制' : '不限制',
          title: isFree ? '恢复后按之前的授权继续守护' : '这个号不再自动踢设备，只看数量', onclick: async () => {
            btn.disabled = true;
            try { if (await setLimit(acc, isFree)) { draw((await api('GET', 'guard')).guard); loadDeviceCounts(); } else btn.disabled = false; }
            catch (e) { toast(e.message); btn.disabled = false; }
          } });
        return h('div', { class: 'gpt-acc', onclick: e => { if (!e.target.closest('button')) open(); } },
          avatar(acc, iqCls((acc.iq || {}).label)),
          h('div', { class: 'gpt-acc-main' },
            h('div', { class: 'gpt-name-line' }, h('button', { class: 'gpt-name', type: 'button', title: '打开这个号的登录设备', text: r.name, onclick: open }), h('span', { class: 'gpt-badge ' + cls, text: label })),
            h('div', { class: 'small faint', text: [r.n == null ? '' : r.n + ' 台设备', r.allowed ? r.allowed + ' 台已授权' : '', r.unauth ? r.unauth + ' 个未授权' : '',
              r.kicks ? '踢过 ' + r.kicks + ' 次 · 最近 ' + ago(r.lastKick) : '还没踢过'].filter(Boolean).join(' · ') })),
          btn);
      };
      const nOn = count('on', 'settle'), nFree = count('free'), nIdle = count('idle');
      setKids(box,
        h('div', { class: 'gpt-guard-top' + (g.enabled ? ' on' : '') },
          h('label', { class: 'gpt-switch' }, sw, h('span', { class: 'track' }), h('span', null, h('b', { text: g.enabled ? '登录守护已打开' : '登录守护已关闭' }),
            h('small', { text: g.last ? '上次检查 ' + ago(g.last) + ' · 每 5 分钟一次' : '还没检查过' }))),
          h('span', { class: 'spacer' }), run),
        g.error ? h('div', { class: 'banner bad small', text: g.error }) : null,
        h('div', { class: 'small muted', text: '没授权的登录会被自动退出。账号还没授权任何设备时不会踢；sub2api 自己的登录永远放行；Plus 账号只监测设备数量。点账号打开它的登录设备去授权。' }),
        accts.length ? sec('Pro 账号', [nOn ? nOn + ' 个守护中' : '', nFree ? nFree + ' 个不限制' : '', nIdle ? nIdle + ' 个还没授权设备' : ''].filter(Boolean).join(' · ')) : null,
        accts.length ? h('div', { class: 'gpt-acc-list' }, accts.map(row)) : null,
        sec('记录', g.log.length ? '最近 ' + g.log.length + ' 条' : ''),
        g.log.length ? h('div', { class: 'gpt-log' }, g.log.map(e => logRow(e, true))) : h('div', { class: 'faint small', text: '还没有踢过设备' }));
    };
    api('GET', 'guard').then(r => draw(r.guard)).catch(e => setKids(box, h('div', { class: 'neg', text: e.message })));
    await dialog('登录守护', [box], [{ text: '关闭', cls: 'primary' }], 'gpt-detail gpt-guard-dlg');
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
