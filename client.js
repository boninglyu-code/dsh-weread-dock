/**
 * dsh-weread —— 客户端：界面右边框的「微信读书」胶囊 + 数据面板。
 *
 * 三块能力，全部只读本地数据、不碰微信读书接口：
 *   1. 胶囊本身：单击唤出/收起侧栏，双击回书架，右键开面板。颜色可自选，存 localStorage。
 *   2. 统计页：累计时长、完读率、Top 时长榜、最近在读（读 library\stats.json）。
 *   3. 荐书页：AI 读书分析 + 扩展类 / 补短板类 / 深挖类 三组书目（读 library\insights.json）。
 *
 * 侧栏本体由 C:\Users\bonin\weread-agent\weread-dock.ps1 提供（真 Edge 窗口，
 * 不是 iframe —— 微信读书明令禁止第三方嵌入，嵌入会被封号）。
 */
(function () {
  'use strict';

  var EP = 'http://127.0.0.1:19222';
  var ID = 'dsh-weread-launcher';
  var STYLE_ID = 'dsh-weread-launcher-style';
  var COLORS = [
    ['#2f6bf0', '微信读书蓝'],
    ['#1f7a5a', '墨绿'],
    ['#22646f', '青'],
    ['#2c4a7c', '墨蓝'],
    ['#5b3f8c', '紫'],
    ['#8c3f5d', '玫瑰'],
    ['#9c3b2e', '砖红'],
    ['#b06a1f', '琥珀'],
    ['#3a3a3a', '石墨']
  ];
  var KEY_ACCENT = 'dsh-weread-accent2';
  var KEY_POS = 'dsh-weread-pos';

  var accent = '#2f6bf0';
  try { accent = localStorage.getItem(KEY_ACCENT) || accent; } catch (e) {}

  /* 胶囊位置：side = right|left，top = 0..1（相对视口高度，默认 0.5 居中） */
  var pos = { side: 'right', top: 0.5 };
  try {
    var savedPos = JSON.parse(localStorage.getItem(KEY_POS) || 'null');
    if (savedPos && (savedPos.side === 'left' || savedPos.side === 'right') && isFinite(savedPos.top)) {
      pos = { side: savedPos.side, top: Math.min(0.94, Math.max(0.06, Number(savedPos.top))) };
    }
  } catch (e) {}
  var suppressClick = 0;

  function savePos() {
    try { localStorage.setItem(KEY_POS, JSON.stringify(pos)); } catch (e) {}
  }

  function applyPos() {
    var b = document.getElementById(ID);
    if (!b) return;
    b.style.top = (pos.top * 100).toFixed(2) + '%';
    b.style.transform = 'translateY(-50%)';
    if (pos.side === 'right') {
      b.style.right = '0'; b.style.left = 'auto';
      b.style.borderRadius = '14px 0 0 14px';
    } else {
      b.style.left = '0'; b.style.right = 'auto';
      b.style.borderRadius = '0 14px 14px 0';
    }
    var p = document.getElementById(ID + '-panel');
    if (p) {
      var gap = pos.side === 'right' ? '52px' : '52px';
      if (pos.side === 'right') { p.style.right = gap; p.style.left = 'auto'; }
      else { p.style.left = gap; p.style.right = 'auto'; }
      p.style.top = (pos.top * 100).toFixed(2) + '%';
      p.style.transform = 'translateY(-50%)';
    }
    var t = document.getElementById(ID + '-toast');
    if (t) { if (pos.side === 'right') { t.style.right = '52px'; t.style.left = 'auto'; } else { t.style.left = '52px'; t.style.right = 'auto'; } }
  }

  var state = { stats: null, insights: null, marks: null, tab: 'stats', opened: false, err: '' };
  var timer = null;

  function esc(s) {
    return String(s == null ? '' : s)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function fmtHours(min) {
    min = Number(min) || 0;
    if (min < 60) return min + ' 分钟';
    var h = Math.floor(min / 60), m = Math.round(min % 60);
    return m ? h + ' 小时 ' + m + ' 分' : h + ' 小时';
  }

  var CSS = [
    '#' + ID + '{position:fixed;right:0;top:50%;transform:translateY(-50%);z-index:2147483000;',
    'display:flex;flex-direction:column;align-items:center;gap:8px;width:34px;padding:12px 6px;',
    'border-radius:14px 0 0 14px;background:var(--wr-accent);',
    'background:linear-gradient(180deg,color-mix(in srgb,var(--wr-accent) 88%,white),color-mix(in srgb,var(--wr-accent) 88%,black));',
    'box-shadow:-3px 0 14px rgba(0,0,0,.18),inset 0 0 0 1px rgba(255,255,255,.10);',
    'color:#fff;cursor:pointer;user-select:none;',
    'font:500 12px/1.15 "Segoe UI",-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;',
    'transition:width .16s ease,filter .16s ease,transform .16s ease;-webkit-font-smoothing:antialiased;}',
    '#' + ID + ':hover{width:44px;filter:brightness(1.08);}',
    '#' + ID + '.open{width:44px;}',
    '#' + ID + ' .wr-text{writing-mode:vertical-rl;text-orientation:upright;letter-spacing:3px;white-space:nowrap;}',
    '#' + ID + ' .wr-dot{width:7px;height:7px;border-radius:50%;background:rgba(255,255,255,.35);',
    'box-shadow:0 0 0 2px rgba(255,255,255,.12);transition:background .2s ease;}',
    '#' + ID + '[data-on="1"] .wr-dot{background:#7ce7b4;box-shadow:0 0 6px #7ce7b4;}',
    '#' + ID + '{transition:opacity .22s ease,transform .22s ease;}',
    '#' + ID + '.idle{opacity:0;transform:translateX(26px);pointer-events:none;}',
    '#' + ID + '-notch{position:fixed;right:0;top:50%;margin-top:-48px;width:4px;height:96px;border-radius:3px 0 0 3px;'
      + 'background:rgba(47,107,240,.28);z-index:2147482990;cursor:pointer;transition:opacity .2s ease;}',
    '#' + ID + '-notch.hide{opacity:0;pointer-events:none;}',
    '#' + ID + ' .wr-more{width:100%;text-align:center;font-size:13px;line-height:1;padding:3px 0;border-radius:6px;' +
    'background:rgba(255,255,255,.18);margin-bottom:2px;}' +
    '#' + ID + ' .wr-more:hover{background:rgba(255,255,255,.32);}',

    /* panel */
    '#' + ID + '-panel{--wr-panel-bg:#fff;--wr-panel-fg:#1c1c1c;position:fixed;right:52px;',
    'z-index:2147483000;width:372px;max-height:78vh;display:none;flex-direction:column;',
    'border-radius:14px;background:#fff;color:#1c1c1c;box-shadow:0 18px 60px rgba(0,0,0,.28),0 0 0 1px rgba(0,0,0,.06);',
    'font:13px/1.55 "Segoe UI",-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;overflow:hidden;}',
    '#' + ID + '-panel.show{display:flex;}',
    '#' + ID + '-panel:popover-open{display:flex;}',
    '#' + ID + '-panel .wr-hbtn{all:unset;cursor:pointer;font-size:12px;padding:3px 8px;border-radius:8px;margin-right:6px;'
      + 'color:#4a4a4a;background:rgba(0,0,0,.06);}',
    '#' + ID + '-panel .wr-hbtn:hover{background:rgba(0,0,0,.12);}',
    'body[data-ds-dark-theme] #' + ID + '-panel,html[data-ds-dark-theme] #' + ID + '-panel{--wr-panel-bg:#232323;--wr-panel-fg:#ececec;box-shadow:0 18px 60px rgba(0,0,0,.6),0 0 0 1px rgba(255,255,255,.08);}',
    '#' + ID + '-panel .wr-head{display:flex;align-items:center;gap:8px;padding:12px 14px;border-bottom:1px solid rgba(0,0,0,.07);}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-head{border-bottom-color:rgba(255,255,255,.09);}',
    '#' + ID + '-panel .wr-head b{font-size:14px;font-weight:600;}',
    '#' + ID + '-panel .wr-head .wr-x{margin-left:auto;cursor:pointer;border:0;background:rgba(0,0,0,.06);color:#555;',
    'width:26px;height:26px;line-height:1;border-radius:8px;font-size:14px;display:flex;align-items:center;justify-content:center;}',
    '#' + ID + '-panel .wr-head .wr-x:hover{background:rgba(0,0,0,.06);}',
    '#' + ID + '-panel .wr-tabs{display:flex;gap:4px;padding:8px 10px 0;}',
    '#' + ID + '-panel .wr-tab{all:unset;cursor:pointer;padding:6px 12px;border-radius:8px 8px 0 0;color:#666;font-size:12.5px;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-tab{color:#a8a8a8;}',
    '#' + ID + '-panel .wr-tab.on{background:rgba(0,0,0,.05);color:#1c1c1c;font-weight:600;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-tab.on{background:rgba(255,255,255,.10);color:#fff;}',
    '#' + ID + '-panel .wr-body{padding:14px 14px 18px;overflow-y:auto;overscroll-behavior:contain;flex:1;}',
    '#' + ID + '-panel .wr-alert{margin:0 0 10px;padding:9px 11px;border-radius:9px;background:rgba(214,69,69,.12);color:#b93a3a;font-size:12.5px;line-height:1.5;}',
    '#' + ID + '-panel .wr-muted{color:#8a8a8a;font-size:11.5px;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-muted{color:#9a9a9a;}',

    /* stats */
    '#' + ID + '-panel .wr-kpis{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-bottom:14px;}',
    '#' + ID + '-panel .wr-kpi{background:rgba(0,0,0,.035);border-radius:10px;padding:9px 11px;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-kpi{background:rgba(255,255,255,.06);}',
    '#' + ID + '-panel .wr-kpi .v{font-size:17px;font-weight:600;letter-spacing:.2px;}',
    '#' + ID + '-panel .wr-kpi .k{font-size:11px;color:#8a8a8a;margin-top:2px;}',
    '#' + ID + '-panel h4{margin:16px 0 8px;font-size:12px;font-weight:600;color:#8a8a8a;letter-spacing:.4px;}',
    '#' + ID + '-panel .wr-row{display:flex;align-items:center;gap:8px;padding:5px 0;font-size:12.5px;}',
    '#' + ID + '-panel .wr-row .n{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}',
    '#' + ID + '-panel .wr-row .t{color:#8a8a8a;font-variant-numeric:tabular-nums;font-size:11.5px;}',
    '#' + ID + '-panel .wr-bar{height:4px;border-radius:2px;background:rgba(0,0,0,.07);overflow:hidden;margin-top:3px;}',
    '#' + ID + '-panel .wr-bar i{display:block;height:100%;background:var(--wr-accent);border-radius:2px;}',

    /* insights */
    '#' + ID + '-panel .wr-sum{font-size:12.5px;line-height:1.7;background:rgba(0,0,0,.03);padding:11px 12px;border-radius:10px;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-sum{background:rgba(255,255,255,.05);}',
    '#' + ID + '-panel .wr-obs{display:grid;grid-template-columns:1fr 1fr;gap:6px;margin-top:10px;}',
    '#' + ID + '-panel .wr-obs div{background:rgba(0,0,0,.03);border-radius:8px;padding:7px 9px;font-size:11.5px;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-obs div{background:rgba(255,255,255,.05);}',
    '#' + ID + '-panel .wr-obs b{display:block;font-size:13px;margin-bottom:1px;}',
    '#' + ID + '-panel .wr-grp{margin-top:16px;}',
    '#' + ID + '-panel .wr-grp-h{display:flex;align-items:baseline;gap:8px;margin-bottom:2px;}',
    '#' + ID + '-panel .wr-grp-h b{font-size:13px;}',
    '#' + ID + '-panel .wr-grp-h span{font-size:11px;color:#8a8a8a;}',
    '#' + ID + '-panel .wr-book{margin-top:9px;padding:9px 11px;border-radius:10px;background:rgba(0,0,0,.035);}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-book{background:rgba(255,255,255,.06);}',
    '#' + ID + '-panel .wr-book .bt{font-size:12.5px;font-weight:600;display:flex;align-items:center;gap:6px;}',
    '#' + ID + '-panel .wr-book .bt .p{margin-left:auto;font-weight:500;font-size:11px;color:#8a8a8a;font-variant-numeric:tabular-nums;}',
    '#' + ID + '-panel .wr-book .ba{font-size:11px;color:#8a8a8a;margin-top:1px;}',
    '#' + ID + '-panel .wr-book .br{font-size:11.8px;line-height:1.6;margin-top:5px;}',
    '#' + ID + '-panel .wr-plan{margin:6px 0 0;padding-left:18px;}',
    '#' + ID + '-panel .wr-plan li{margin:5px 0;font-size:12px;line-height:1.6;}',

    /* appearance */
    '#' + ID + '-panel .wr-swatches{display:grid;grid-template-columns:repeat(4,1fr);gap:8px;}',
    '#' + ID + '-panel .wr-sw{all:unset;cursor:pointer;height:42px;border-radius:10px;position:relative;',
    'box-shadow:inset 0 0 0 1px rgba(0,0,0,.12);}',
    '#' + ID + '-panel .wr-quote{padding:9px 11px 9px 12px;margin:0 0 8px;border-radius:0 10px 10px 0;border-left:3px solid var(--wr-accent);background:color-mix(in srgb,var(--wr-accent) 7%,transparent);font-size:12.5px;line-height:1.75;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-quote{background:rgba(255,255,255,.06);}',
    '#' + ID + '-panel .wr-quote .qm{margin-top:6px;font-size:11px;color:#8a8a8a;}',
    '#' + ID + '-panel .wr-sw.on{box-shadow:0 0 0 2px #fff,0 0 0 4px var(--wr-accent);}',
    '#' + ID + '-panel .wr-sw span{position:absolute;left:6px;bottom:4px;font-size:9.5px;color:#fff;',
    'text-shadow:0 1px 2px rgba(0,0,0,.5);}',
    '#' + ID + '-panel .wr-custom{display:flex;align-items:center;gap:10px;margin-top:14px;}',
    '#' + ID + '-panel .wr-custom input[type=color]{all:unset;width:42px;height:32px;border-radius:8px;',
    'box-shadow:inset 0 0 0 1px rgba(0,0,0,.15);cursor:pointer;}',
    '#' + ID + '-panel .wr-btn{all:unset;cursor:pointer;padding:6px 12px;border-radius:8px;font-size:12px;',
    'background:rgba(0,0,0,.06);}',
    '#' + ID + '-panel .wr-btn:hover{background:rgba(0,0,0,.10);}',
    '#' + ID + '-panel .wr-btn-on{background:var(--wr-accent) !important;color:#fff;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-btn{background:rgba(255,255,255,.10);}',
    '#' + ID + '-panel .wr-foot{padding:9px 14px;border-top:1px solid rgba(0,0,0,.07);display:flex;align-items:center;gap:8px;}',
    'body[data-ds-dark-theme] #' + ID + '-panel .wr-foot{border-top-color:rgba(255,255,255,.09);}',
    '#' + ID + '-toast{position:fixed;right:52px;top:50%;transform:translateY(-50%);z-index:2147483001;',
    'padding:10px 14px;border-radius:10px;background:rgba(24,24,24,.92);color:#fff;',
    'font:13px/1.5 "Microsoft YaHei",sans-serif;box-shadow:0 8px 24px rgba(0,0,0,.3);max-width:260px;',
    'white-space:pre-line;opacity:0;transition:opacity .18s ease;pointer-events:none;}'
  ].join('\n');

  function ensureStyle() {
    if (document.getElementById(STYLE_ID)) return;
    var s = document.createElement('style');
    s.id = STYLE_ID;
    s.textContent = CSS;
    document.head.appendChild(s);
  }

  function applyAccent(c) {
    accent = c;
    try { localStorage.setItem(KEY_ACCENT, c); } catch (e) {}
    var root = document.getElementById(ID);
    if (root) root.style.setProperty('--wr-accent', c);
    var p = document.getElementById(ID + '-panel');
    if (p) p.style.setProperty('--wr-accent', c);
    document.documentElement.style.setProperty('--wr-accent', c);
  }

  /* 面板自己拉不起进程，所以问宿主：宿主那边有 /weread-dock/ensure，
     它会把 PowerShell sidecar 拉起来并等到 /health 通过。 */
  var ensurePromise = null;
  function ensureHost() {
    if (!ensurePromise) {
      ensurePromise = fetch('/weread-dock/ensure', { cache: 'no-store' })
        .then(function (r) { return r.json(); })
        .catch(function () { return { ok: false }; })
        .then(function (d) {
          ensurePromise = null;
          return !!(d && d.ok);
        });
    }
    return ensurePromise;
  }

  function call(path, read, retried) {
    var ctrl = typeof AbortController !== 'undefined' ? new AbortController() : null;
    var t = setTimeout(function () { if (ctrl) ctrl.abort(); }, 6000);
    return fetch(EP + path, { cache: 'no-store', signal: ctrl ? ctrl.signal : undefined })
      .then(function (r) { state.down = false; return read ? r.json() : r.text(); })
      .catch(function (e) {
        state.down = true;
        if (retried) throw e;
        // 第一次连不上不是错误，只是 sidecar 还没起来：让宿主拉一次再重试。
        return ensureHost().then(function (ok) {
          if (!ok) throw e;
          return call(path, read, true);
        });
      })
      .finally(function () { clearTimeout(t); });
  }

  function toast(text) {
    var el = document.getElementById(ID + '-toast');
    if (!el) {
      el = document.createElement('div');
      el.id = ID + '-toast';
      document.body.appendChild(el);
    }
    el.textContent = text;
    requestAnimationFrame(function () { el.style.opacity = '1'; });
    clearTimeout(el._t);
    el._t = setTimeout(function () { el.style.opacity = '0'; }, 2800);
  }

  function setOn(on) {
    var el = document.getElementById(ID);
    if (el) el.setAttribute('data-on', on ? '1' : '0');
  }

  function pollStatus() {
    var ctrl = typeof AbortController !== 'undefined' ? new AbortController() : null;
    var t = setTimeout(function () { if (ctrl) ctrl.abort(); }, 2500);
    fetch(EP + '/status', { cache: 'no-store', signal: ctrl ? ctrl.signal : undefined })
      .then(function (r) { return r.json(); })
      .then(function (j) {
        state.err = (j && j.error) || '';
        setOn(!!j.visible);
        // 阅读窗口贴着右边时，把面板整体让到窗口左边，避免互相遮挡
        var docked = !!(j && j.visible);
        if (docked) document.documentElement.setAttribute('data-wr-docked', '1');
        else document.documentElement.removeAttribute('data-wr-docked');
        var pv = document.getElementById(ID + '-panel');
        if (pv && state.opened) placePanel(pv);
      })
      .catch(function () { setOn(false); })
      .then(function () { clearTimeout(t); });
  }

  /* ---------------- panel ---------------- */

  function kpi(v, k) {
    return '<div class="wr-kpi"><div class="v">' + esc(v) + '</div><div class="k">' + esc(k) + '</div></div>';
  }

  function renderStats() {
    var s = state.stats;
    if (!s || !s.totals) {
      if (state.down) {
        return '<div class="wr-alert">侧栏服务没连上（127.0.0.1:19222）。</div>' +
          '<div class="wr-muted" style="margin-top:8px">点下面这个按钮让宿主拉起来；数据都还在，不会丢。</div>' +
          '<div class="wr-foot"><button class="wr-btn" data-start>启动侧栏服务</button></div>';
      }
      return '<div class="wr-muted">还没有统计数据。点下面的「同步我的书架」，第一次大约 6 分钟。</div>' +
        '<div class="wr-foot"><button class="wr-btn" data-sync>同步我的书架</button></div>';
    }
    var t = s.totals;
    var h = '<div class="wr-kpis">' +
      kpi(t.hours + ' 小时', '累计阅读') +
      kpi(t.books + ' 本', '书架藏书') +
      kpi(t.finished + ' 本 / ' + t.finishRate + '%', '已读完') +
      kpi(t.marks + ' 条', '划线（' + t.marksBooks + ' 本）') +
      '</div>';
    h += '<h4>阅读时长 Top 6</h4>';
    var max = 1;
    (s.top || []).forEach(function (b) { if (b.minutes > max) max = b.minutes; });
    (s.top || []).slice(0, 6).forEach(function (b) {
      h += '<div class="wr-row" style="display:block">' +
        '<div class="wr-row" style="padding:0"><span class="n">' + esc(b.title) + '</span>' +
        '<span class="t">' + esc(fmtHours(b.minutes)) + ' · ' + esc(b.progress) + '%</span></div>' +
        '<div class="wr-bar"><i style="width:' + Math.max(3, Math.round(b.minutes * 100 / max)) + '%"></i></div>' +
        '</div>';
    });
    if (s.recent && s.recent.length) {
      h += '<h4>最近在读</h4>';
      s.recent.slice(0, 5).forEach(function (b) {
        h += '<div class="wr-row"><span class="n">' + esc(b.title) + '</span>' +
          '<span class="t">' + esc(fmtHours(b.minutes)) + ' · ' + esc(b.progress) + '%</span></div>';
      });
    }
    if (s.categories && s.categories.length) {
      h += '<h4>藏书分类</h4>';
      s.categories.slice(0, 5).forEach(function (c) {
        h += '<div class="wr-row"><span class="n">' + esc(c.name) + '</span>' +
          '<span class="t">' + esc(c.count) + ' 本 · ' + esc(c.finished) + ' 本读完</span></div>';
      });
    }
    h += '<div class="wr-foot" style="border:0;padding:10px 0 0"><span class="wr-muted">数据时间 ' +
      esc(s.generatedAt || '') + '</span></div>';
    return h;
  }

  function renderHighlights() {
    var d = state.marks;
    if (!d) return '<div class="wr-muted">正在翻你的划线…</div>';
    if (d.ok === false) return '<div class="wr-muted">还读不到划线。先点「刷新统计」同步一次书架。</div>';
    var items = d.items || [];
    if (!items.length) {
      return '<div class="wr-muted">这本书里还没有划线。</div>' +
        '<div class="wr-foot"><button class="wr-btn" data-sync>同步书架</button></div>';
    }
    var h = '<div class="wr-muted" style="margin-bottom:8px">共 ' + esc(d.total) + ' 条划线，随机翻 ' +
      items.length + ' 条——每一条都是当时停下来的地方。</div>';
    items.forEach(function (it) {
      h += '<div class="wr-quote">' + esc(it.text) +
        '<div class="qm">' + esc(it.book || '') + (it.chapter ? ' · ' + esc(it.chapter) : '') + '</div></div>';
    });
    h += '<div class="wr-foot"><button class="wr-btn" data-more>换一组</button>' +
      '<button class="wr-btn" data-reloadstats>刷新统计</button></div>';
    return h;
  }

  function renderInsights() {
    var d = state.insights;
    if (!d || !d.groups) return '<div class="wr-muted">还没有分析结果。</div>';
    var h = '<div class="wr-sum">' + esc(d.summary) + '</div>';
    if (d.observations) {
      h += '<div class="wr-obs">';
      d.observations.forEach(function (o) {
        h += '<div><b>' + esc(o.value) + '</b><span class="wr-muted">' + esc(o.label) + '</span>' +
          '<div class="wr-muted" style="margin-top:3px">' + esc(o.note) + '</div></div>';
      });
      h += '</div>';
    }
    (d.groups || []).forEach(function (g) {
      h += '<div class="wr-grp"><div class="wr-grp-h"><b>' + esc(g.name) + '</b>' +
        '<span>' + esc(g.kicker || '') + '</span></div>';
      (g.items || []).forEach(function (it) {
        h += '<div class="wr-book"><div class="bt">' + esc(it.title) +
          '<span class="p">' + esc(it.progress) + '% · ' + esc(fmtHours(it.minutes)) + '</span></div>' +
          '<div class="ba">' + esc(it.author) + ' · ' + esc(it.category) + '</div>' +
          '<div class="br">' + esc(it.reason) + '</div></div>';
      });
      h += '</div>';
    });
    if (d.plan && d.plan.length) {
      h += '<h4>怎么读</h4><ul class="wr-plan">';
      d.plan.forEach(function (p) { h += '<li>' + esc(p) + '</li>'; });
      h += '</ul>';
    }
    h += '<div class="wr-foot" style="border:0;padding:10px 0 0"><span class="wr-muted">' +
      esc(d.basis || '') + ' · ' + esc(d.generatedAt || '') + '</span></div>';
    return h;
  }

  function renderLook() {
    var h = '<h4>胶囊颜色</h4><div class="wr-swatches">';
    COLORS.forEach(function (c) {
      h += '<button class="wr-sw' + (c[0].toLowerCase() === accent.toLowerCase() ? ' on' : '') +
        '" data-color="' + c[0] + '" style="background:' + c[0] + '"><span>' + esc(c[1]) + '</span></button>';
    });
    h += '</div>';
    h += '<div class="wr-custom"><input type="color" value="' + esc(accent) + '" data-colorinput>' +
      '<span class="wr-muted">自定义任何颜色，立刻生效并记住。</span></div>';
    h += '<div class="wr-custom"><button class="wr-btn" data-reset>恢复默认蓝</button>' +
      '<button class="wr-btn" data-reloadstats>刷新统计</button></div>';
    h += '<h4>胶囊位置</h4><div class="wr-muted">直接上下拖动胶囊最省事；也可以点下面这些按钮。</div>';
    h += '<div class="wr-custom"><button class="wr-btn' + (pos.side === 'right' ? ' wr-btn-on' : '') +
      '" data-side="right">贴右边</button><button class="wr-btn' + (pos.side === 'left' ? ' wr-btn-on' : '') +
      '" data-side="left">贴左边</button></div>';
    h += '<div class="wr-custom"><button class="wr-btn" data-pos="0.12">上</button>' +
      '<button class="wr-btn" data-pos="0.5">中</button>' +
      '<button class="wr-btn" data-pos="0.88">下</button></div>';
    h += '<div class="wr-custom"><span class="wr-muted">当前位置：' + esc(pos.side === 'right' ? '右边' : '左边') +
      ' · 垂直 ' + Math.round(pos.top * 100) + '%</span></div>';
    h += '<h4>关闭与退出</h4><div class="wr-custom">' +
      '<button class="wr-btn" data-hidepanel>只隐藏阅读窗口</button>' +
      '<button class="wr-btn" data-quit>完全退出</button></div>' +
      '<div class="wr-muted">「完全退出」会把右侧阅读窗口一并关掉，并停掉后台服务；下次点胶囊、按 Ctrl+Alt+W，' +
      '或者双击桌面的「微信读书侧栏」都会重新起来。按 Esc 关掉这张卡片。</div>';
    h += '<h4>面板里还有什么</h4><div class="wr-muted">' +
      '「统计」= 累计时长 / 完读率 / 时长榜 / 最近在读；「划线」= 从你的划线里随机翻几条，看看当时为什么停下来；「荐书」= AI 读书分析 + 扩展类、补短板类、深挖类三组书目，' +
      '每组都标了你当前读到的百分比，先清掉已经过半的那些最划算。</div>';
    return h;
  }

  function renderBody() {
    var body = document.getElementById(ID + '-panel-body');
    if (!body) return;
    if (state.tab === 'stats') body.innerHTML = renderStats();
    else if (state.tab === 'marks') body.innerHTML = renderHighlights();
    else if (state.tab === 'insights') body.innerHTML = renderInsights();
    else body.innerHTML = renderLook();
    placePanel(document.getElementById(ID + '-panel'));
  }

  function setTab(tab) {
    state.tab = tab;
    var p = document.getElementById(ID + '-panel');
    if (!p) return;
    Array.prototype.forEach.call(p.querySelectorAll('.wr-tab'), function (b) {
      b.classList.toggle('on', b.getAttribute('data-tab') === tab);
    });
    if (tab === 'stats' && !state.stats) loadStats();
    if (tab === 'marks' && !state.marks) loadHighlights();
    if (tab === 'insights' && !state.insights) loadInsights();
    renderBody();
  }

  function loadStats() {
    return call('/stats', true).then(function (d) {
      state.stats = d;
      if (state.tab === 'stats') renderBody();
      return d;
    }).catch(function () { state.stats = null; renderBody(); });
  }

  function loadHighlights() {
    state.marks = null;
    if (state.tab === 'marks') renderBody();
    return call('/highlights?count=6', true).then(function (d) {
      state.marks = d;
      if (state.tab === 'marks') renderBody();
      return d;
    }).catch(function () {
      state.marks = { ok: false };
      if (state.tab === 'marks') renderBody();
    });
  }

  function loadInsights() {
    return call('/insights', true).then(function (d) {
      state.insights = d;
      if (state.tab === 'insights') renderBody();
      return d;
    }).catch(function () { state.insights = null; renderBody(); });
  }

  // 面板垂直位置按实际高度算，避免 transform/fixed 被宿主的包含块规则带偏
  function placePanel(p) {
    if (!p) return;
    // 宿主如果有 !important 的全局样式，普通内联也会被压掉，这里用 important 兜底
    try {
      p.style.setProperty('position', 'fixed', 'important');
      p.style.setProperty('right', '52px', 'important');
      p.style.setProperty('width', '372px', 'important');
      p.style.setProperty('z-index', '2147483000', 'important');
    } catch (e) {}
    var vh = window.innerHeight || 800;
    var docked = document.documentElement.getAttribute('data-wr-docked') === '1';
    var off = docked ? 502 : 0;
    try { p.style.setProperty('right', (52 + off) + 'px', 'important'); } catch (e) {}
    var h = p.offsetHeight || 0;
    var top = h ? Math.max(12, Math.round((vh - h) / 2)) : Math.round(vh * 0.12);
    p.style.top = top + 'px';
  }

  function buildPanel() {    if (document.getElementById(ID + '-panel')) return;
    // 用 <dialog> + showModal：渲染在 top layer，宿主滚动/祖先 transform 都影响不到它。
    var p = document.createElement('div');
    p.id = ID + '-panel';
    p.setAttribute('popover', 'manual');
    var dark = false;
    try { dark = !!(document.body && document.body.hasAttribute('data-ds-dark-theme')); } catch (e) {}
    p.innerHTML = '<style>' + CSS + '</style>' + [
      '<div class="wr-head"><b>微信读书</b><span class="wr-muted" data-headnote></span>' +
      '<button class="wr-hbtn" data-shelf title="回到书架">书架</button>' +
      '<button class="wr-x" data-close title="关闭">✕</button></div>',
      '<div class="wr-tabs">',
      '  <button class="wr-tab on" data-tab="stats">统计</button>',
      '  <button class="wr-tab" data-tab="marks">划线</button>',
      '  <button class="wr-tab" data-tab="insights">荐书</button>',
      '  <button class="wr-tab" data-tab="look">外观</button>',
      '</div>',
      '<div class="wr-body" id="' + ID + '-panel-body"></div>'
    ].join('');
    document.documentElement.appendChild(p);
    // 关键样式直接写在元素上：宿主页面的样式表被隔离/被覆盖时也不会跑到页面下面去
    // 关键样式写在元素上：宿主样式表被隔离或被 !important 覆盖时也不会掉进正文流。
    // 位置不用 transform（宿主给 html 加 transform 会把 fixed 的包含块变成 html），
    // 改成按窗口高度算出 top 像素值，窗口大小变化时重新摆。
    p.style.cssText = [
      'position:fixed', 'inset:auto', 'margin:0', 'padding:0', 'border:0;',
      'width:372px', 'max-height:78vh', 'z-index:2147483000',
      'display:none', 'flex-direction:column', 'overflow:hidden',
      'border-radius:18px', 'box-shadow:0 18px 60px rgba(0,0,0,.28)',
      'background:var(--wr-panel-bg,#fff)',
      'color:var(--wr-panel-fg,#1c1c1c)',
      'font:14px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif'
    ].join(';') + ';';
    p.style.setProperty('--wr-accent', accent);
    placePanel(p);
    if (!placePanel.bound) {
      placePanel.bound = true;
      window.addEventListener('resize', function () {
        var el = document.getElementById(ID + '-panel');
        if (el) placePanel(el);
      });
    }

    // 只要还在面板里动鼠标/打字/滚动，就一直续时；停手 2 秒才收起
    ['mousemove', 'mousedown', 'wheel', 'keydown', 'input'].forEach(function (evt) {
      p.addEventListener(evt, function () { if (state.opened) armAutoCollapse(2000); }, true);
    });
    p.addEventListener('mouseleave', function () { armAutoCollapse(1400); });

    p.addEventListener('click', function (ev) {
      var t = ev.target;
      if (!t) return;
      if (t.hasAttribute('data-close')) { closePanel(); return; }
      if (t.hasAttribute('data-shelf')) {
        call('/shelf').then(function () { toast('已切回书架'); }).catch(function () { toast('侧栏服务未运行'); });
        return;
      }
      var tab = t.getAttribute('data-tab');
      if (tab) { setTab(tab); return; }
      var col = t.getAttribute('data-color');
      if (col) { applyAccent(col); renderBody(); return; }
      var side = t.getAttribute('data-side');
      if (side) { pos.side = side; savePos(); applyPos(); renderBody(); return; }
      var pt = t.getAttribute('data-pos');
      if (pt !== null && pt !== undefined && pt !== '' && isFinite(Number(pt))) {
        pos.top = Math.min(0.94, Math.max(0.06, Number(pt)));
        savePos(); applyPos(); renderBody(); return;
      }
      if (t.hasAttribute('data-start')) {
        toast('正在拉起侧栏服务…');
        ensureHost().then(function (ok) {
          if (!ok) { toast('还是没起来，等两秒再点一次'); return; }
          state.down = false;
          toast('侧栏服务已启动');
          loadStats();
          loadInsights();
        });
        return;
      }
      if (t.hasAttribute('data-hidepanel')) {
        call('/toggle').then(function (d) {
          toast(d && d.visible ? '阅读窗口已打开' : '阅读窗口已隐藏');
          renderBody();
        }).catch(function () { toast('侧栏服务没在跑'); });
        return;
      }
      if (t.hasAttribute('data-quit')) {
        toast('正在退出…');
        call('/quit').then(function () {
          closePanel();
          toast('已退出。双击桌面「微信读书侧栏」可以再打开');
        }).catch(function () {
          closePanel();
          toast('已退出');
        });
        return;
      }
      if (t.hasAttribute('data-more')) { loadHighlights(); return; }
      if (t.hasAttribute('data-reset')) { applyAccent('#2f6bf0'); renderBody(); return; }
      if (t.hasAttribute('data-reloadstats')) {
        toast('正在重新统计…');
        call('/refreshstats', true).then(function (d) {
          state.stats = d; renderBody(); toast('统计已更新');
        }).catch(function () { toast('刷新失败：侧栏服务没在跑？'); });
        return;
      }
    });

    p.addEventListener('input', function (ev) {
      var t = ev.target;
      if (t && t.hasAttribute && t.hasAttribute('data-colorinput')) applyAccent(t.value);
    });
  }

  function openPanel(tab) {
    buildPanel();
    var p = document.getElementById(ID + '-panel');
    p.classList.add('show');
    p.style.setProperty('display', 'flex', 'important');
    try { if (p.showPopover && !p.matches(':popover-open')) p.showPopover(); } catch (e) {}
    armAutoCollapse(2000);
    var b = document.getElementById(ID);
    if (b) { b.classList.add('open'); b.classList.remove('idle'); }
    if (typeof window.__wrRevealCapsule === 'function') window.__wrRevealCapsule();
    state.opened = true;
    setTab(tab || state.tab || 'stats');
    if (!state.stats) loadStats();
    if (!state.insights) loadInsights();
  }

  var collapseTimer = null;
  function armAutoCollapse(ms) {
    clearTimeout(collapseTimer);
    collapseTimer = setTimeout(function () { if (state.opened) closePanel(); }, ms || 2000);
  }

  function closePanel() {
    var p = document.getElementById(ID + '-panel');
    if (p) {
      p.classList.remove('show');
      p.style.setProperty('display', 'none', 'important');
      try { if (p.hidePopover && p.matches(':popover-open')) p.hidePopover(); } catch (e) {}
    }
    var b = document.getElementById(ID);
    if (b) b.classList.remove('open');
    state.opened = false;
  }

  /* ---------------- button ---------------- */

  function mount() {
    if (!document.body) return;
    ensureStyle();
    document.documentElement.style.setProperty('--wr-accent', accent);

    if (document.getElementById(ID)) return;

    var btn = document.createElement('div');
    btn.id = ID;
    btn.setAttribute('role', 'button');
    btn.setAttribute('tabindex', '0');
    btn.setAttribute('aria-label', '微信读书侧栏');
    btn.setAttribute('data-on', '0');
    btn.innerHTML = '<span class="wr-more" title="统计 / 荐书 / 外观">⋯</span>' +
      '<span class="wr-dot"></span><span class="wr-text">微信读书</span>';
    btn.style.setProperty('--wr-accent', accent);

    // ---- 闲置自动收起：平时只留右边缘一条 4px 提示，鼠标靠近才滑出胶囊 ----
    var notch = document.getElementById(ID + '-notch');
    if (!notch) {
      notch = document.createElement('div');
      notch.id = ID + '-notch';
      notch.className = 'hide';
      notch.title = '微信读书（鼠标移到右边缘滑出）';
      document.documentElement.appendChild(notch);
    }
    var idleTimer = null;
    function revealCapsule() {
      clearTimeout(idleTimer);
      btn.classList.remove('idle');
      if (notch) notch.classList.add('hide');
    }
    function hideCapsuleSoon(ms) {
      clearTimeout(idleTimer);
      idleTimer = setTimeout(function () {
        if (state.opened) return;
        if (btn.matches && btn.matches(':hover')) return;
        if (typeof drag !== 'undefined' && drag) return;
        btn.classList.add('idle');
        if (notch) notch.classList.remove('hide');
      }, ms || 1600);
    }
    if (notch) {
      notch.addEventListener('mouseenter', revealCapsule);
      notch.addEventListener('click', revealCapsule);
    }
    document.addEventListener('mousemove', function (ev) {
      if (!ev) return;
      if (ev.clientX >= window.innerWidth - 72) { revealCapsule(); hideCapsuleSoon(3200); }
      else if (!state.opened) hideCapsuleSoon(900);
    }, true);
    btn.addEventListener('mouseenter', function () { clearTimeout(idleTimer); });
    btn.addEventListener('mouseleave', function () { hideCapsuleSoon(1200); });
    hideCapsuleSoon(3200);
    window.__wrRevealCapsule = revealCapsule;

    var clickTimer = null;
    btn.addEventListener('click', function (ev) {
      if (ev && ev.target && ev.target.closest && ev.target.closest('.wr-more')) { togglePanel(ev); return; }
      if (ev && ev.button !== 0) return;
      if (ev && ev.altKey) { togglePanel(ev); return; }   // Alt+左键 = 右键的备份入口
      if (Date.now() < suppressClick) return;             // 刚拖动过，不算点击
      if (clickTimer) return;
      clickTimer = setTimeout(function () {
        clickTimer = null;
        call('/toggle').then(function (d) {
          if (d && d.error === 'edge-missing') toast('没找到 Microsoft Edge。\n装上 Edge 之后再点一次胶囊。');
        }).catch(function () {
          // 宿主通常在几次重试内就拉起来了，别一上来就让用户重开 DSH。
          ensureHost().then(function (ok) {
            toast(ok ? '侧栏服务已启动，再点一次胶囊' : '侧栏服务没起来，稍后再点一次');
          });
        });
        setTimeout(pollStatus, 900);
      }, 240);
    });

    btn.addEventListener('dblclick', function () {
      if (clickTimer) { clearTimeout(clickTimer); clickTimer = null; }
      call('/shelf').catch(function () { toast('侧栏服务未运行'); });
      setTimeout(pollStatus, 1200);
    });

    var lastCtx = 0;
    function togglePanel(ev) {
      if (ev) { ev.preventDefault(); ev.stopPropagation(); }
      var now = Date.now();
      if (now - lastCtx < 350) return;   // 同一个手势会连发好几个事件，只处理第一个
      lastCtx = now;
      if (state.opened) closePanel();
      else openPanel(state.tab || 'stats');
    }
    // 右键：宿主/其它脚本可能在捕获阶段拦 contextmenu，所以鼠标类事件全都监听一遍，
    // 谁先到就用谁；window 捕获 + 元素本级双保险，靠时间戳去重。
    function isCapsule(ev) {
      var el = ev.target;
      var btnEl = document.getElementById(ID);
      if (!btnEl || !el) return false;
      return btnEl === el || btnEl.contains(el);
    }
    function onCtxLike(ev) {
      if (!isCapsule(ev)) return;
      var t = ev.type;
      if (t === 'click') { if (ev.button === 0 && ev.altKey) togglePanel(ev); return; }
      if (ev.button !== 2) return;   // 只认右键
      togglePanel(ev);
    }
    if (!state.wired) {
      state.wired = true;
      ['mousedown', 'mouseup', 'pointerdown', 'pointerup', 'auxclick', 'contextmenu', 'click'].forEach(function (t) {
        window.addEventListener(t, onCtxLike, true);
        btn.addEventListener(t, onCtxLike, true);
      });
    }

    // 键盘：Enter / 空格 = 打开面板（以前这里走 btn.click()，只会去开 Edge 窗口）
    btn.addEventListener('keydown', function (ev) {
      if (ev.key === 'Enter' || ev.key === ' ') {
        ev.preventDefault(); ev.stopPropagation();
        if (state.opened) closePanel(); else openPanel(state.tab || 'stats');
      }
      if (ev.key === 'Escape') closePanel();
    });
    btn.setAttribute('role', 'button');
    btn.setAttribute('tabindex', '0');

    document.addEventListener('pointerdown', function (ev) {
      if (!state.opened) return;
      var btnEl = document.getElementById(ID);
      var panel = document.getElementById(ID + '-panel');
      if (btnEl && btnEl.contains(ev.target)) return;
      if (panel && panel.contains(ev.target)) return;
      closePanel();
    }, true);

    document.addEventListener('keydown', function (ev) {
      if (ev.key === 'Escape' && state.opened) closePanel();
    });

    /* 拖动胶囊调位置：上下拖，松手记住；左右边由面板里切换 */
    var drag = null;
    btn.addEventListener('pointerdown', function (ev) {
      if (ev.button !== 0) return;
      if (ev.target && ev.target.closest && ev.target.closest('.wr-more')) return;
      drag = { y: ev.clientY, top: pos.top, moved: false };
      try { btn.setPointerCapture(ev.pointerId); } catch (e) {}
    });
    if (!state.dragWired) {
      state.dragWired = true;
      window.addEventListener('pointermove', function (ev) {
        if (!drag) return;
        var dy = ev.clientY - drag.y;
        if (!drag.moved && Math.abs(dy) < 5) return;
        drag.moved = true;
        pos.top = Math.min(0.94, Math.max(0.06, drag.top + dy / (window.innerHeight || 800)));
        applyPos();
      }, true);
      window.addEventListener('pointerup', function () {
        if (!drag) return;
        var moved = drag.moved;
        drag = null;
        if (moved) { suppressClick = Date.now() + 400; savePos(); }
      }, true);
    }

    document.body.appendChild(btn);
    applyPos();    pollStatus();
    if (timer) clearInterval(timer);
    timer = setInterval(pollStatus, 8000);
  }

  function boot() {
    mount();
    try {
      var mo = new MutationObserver(function () {
        if (!document.getElementById(ID)) mount();
      });
      mo.observe(document.body, { childList: true });
    } catch (e) {}
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
  else boot();
  setTimeout(boot, 900);
  setTimeout(boot, 2600);
})();
