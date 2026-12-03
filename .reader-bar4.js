(function () {
  if (window.__wrBar4) { return 'already'; }
  window.__wrBar4 = true;

  function isDark() {
    try {
      var bg = getComputedStyle(document.body).backgroundColor || '';
      var m = bg.match(/\d+/g);
      if (!m || m.length < 3) { return false; }
      var lum = 0.299 * (+m[0]) + 0.587 * (+m[1]) + 0.114 * (+m[2]);
      return lum < 110;
    } catch (e) { return false; }
  }

  function css() {
    var dark = isDark();
    var bg = dark ? '#1c1c1d' : '#ffffff';
    var fg = dark ? '#eef0f4' : '#1f2329';
    var sub = dark ? '#9aa0aa' : '#8a8f99';
    var hover = dark ? '#2b2b2e' : '#f2f5fb';
    var line = dark ? 'rgba(255,255,255,.08)' : 'rgba(0,0,0,.06)';
    return [
      '#wr-bar{position:fixed;right:10px;bottom:120px;z-index:2147483647;display:flex;flex-direction:column;gap:8px;margin:0;padding:0;}',
      '#wr-bar button{all:unset;box-sizing:border-box;width:56px;height:44px;display:flex;align-items:center;justify-content:center;',
      'border-radius:14px;color:#fff;background:rgba(47,107,240,.92);border:1px solid rgba(255,255,255,.28);',
      'box-shadow:0 6px 18px rgba(0,0,0,.22);font:14px/1 -apple-system,"Segoe UI","PingFang SC","Microsoft YaHei";',
      'cursor:pointer;opacity:.88;transition:opacity .15s ease,transform .15s ease;}',
      '#wr-bar button:hover{opacity:1;}',
      '#wr-bar button:focus-visible{outline:2px solid #fff;outline-offset:2px;}',
      '#wr-scrim{position:fixed;inset:0;z-index:2147483646;background:rgba(0,0,0,.34);display:none;}',
      '#wr-cat{position:fixed;left:0;right:0;bottom:0;z-index:2147483647;max-height:76vh;display:none;flex-direction:column;',
      'background:' + bg + ';color:' + fg + ';border-radius:18px 18px 0 0;box-shadow:0 -14px 40px rgba(0,0,0,.32);',
      'font:15px/1.5 -apple-system,"Segoe UI","PingFang SC","Microsoft YaHei";overflow:hidden;}',
      '#wr-cat.wr-on{display:flex;}',
      '#wr-cat .h{display:flex;align-items:center;gap:10px;padding:14px 16px 10px;border-bottom:1px solid ' + line + ';}',
      '#wr-cat .h b{font-size:16px;font-weight:600;}',
      '#wr-cat .h span{color:' + sub + ';font-size:13px;}',
      '#wr-cat .h .x{margin-left:auto;width:32px;height:32px;border-radius:10px;display:flex;align-items:center;justify-content:center;',
      'cursor:pointer;color:' + sub + ';font-size:18px;}',
      '#wr-cat .h .x:hover{background:' + hover + ';}',
      '#wr-cat .s{padding:10px 16px;}',
      '#wr-cat .s input{all:unset;box-sizing:border-box;width:100%;padding:9px 12px;border-radius:10px;',
      'background:' + hover + ';color:' + fg + ';font-size:14px;}',
      '#wr-cat .list{overflow:auto;padding:4px 8px 14px;}',
      '#wr-cat .list button{all:unset;box-sizing:border-box;display:block;width:100%;padding:11px 12px;border-radius:10px;',
      'font-size:15px;line-height:1.4;color:' + fg + ';cursor:pointer;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}',
      '#wr-cat .list button:hover{background:' + hover + ';}',
      '#wr-cat .list button.cur{background:' + hover + ';font-weight:600;box-shadow:inset 3px 0 0 #2f6bf0;}',
      '#wr-toast{position:fixed;left:50%;bottom:150px;transform:translateX(-50%);z-index:2147483647;padding:9px 16px;border-radius:12px;',
      'background:rgba(20,22,26,.92);color:#fff;font:14px/1.3 -apple-system,"Segoe UI","PingFang SC";display:none;}'
    ].join('');
  }

  function ensureStyle() {
    var st = document.getElementById('wr-bar-style');
    if (!st) {
      st = document.createElement('style');
      st.id = 'wr-bar-style';
      (document.head || document.documentElement).appendChild(st);
    }
    st.textContent = css();
  }

  function toast(msg) {
    var t = document.getElementById('wr-toast');
    if (!t) { return; }
    t.textContent = msg;
    t.style.display = 'block';
    clearTimeout(t.__tm);
    t.__tm = setTimeout(function () { t.style.display = 'none'; }, 2200);
  }

  function chapters() {
    return Array.prototype.slice.call(document.querySelectorAll('.readerCatalog_list_item_inner'));
  }

  function currentIndex(list) {
    for (var i = 0; i < list.length; i++) {
      var cls = list[i].className || '';
      if (cls.indexOf('active') >= 0 || cls.indexOf('current') >= 0) { return i; }
    }
    return -1;
  }

  function buildList(box, keyword, cur) {
    var list = chapters();
    var kw = (keyword || '').trim();
    box.innerHTML = '';
    var shown = 0;
    for (var i = 0; i < list.length; i++) {
      var title = (list[i].textContent || '').trim();
      if (!title) { continue; }
      if (kw && title.indexOf(kw) < 0) { continue; }
      shown++;
      var b = document.createElement('button');
      b.type = 'button';
      b.textContent = (i + 1) + '. ' + title;
      if (i === cur) { b.className = 'cur'; }
      b.setAttribute('data-idx', String(i));
      box.appendChild(b);
    }
    if (!shown) {
      var e = document.createElement('div');
      e.style.cssText = 'padding:14px;color:#8a8f99;font-size:14px';
      e.textContent = kw ? '没有匹配的章节' : '没读到目录，稍后再试';
      box.appendChild(e);
    }
    return shown;
  }

  function openCatalog() {
    var cat = document.getElementById('wr-cat');
    var scrim = document.getElementById('wr-scrim');
    if (!cat) { return; }
    var list = chapters();
    var cur = currentIndex(list);
    var box = cat.querySelector('.list');
    var input = cat.querySelector('input');
    input.value = '';
    var shown = buildList(box, '', cur);
    cat.querySelector('.cnt').textContent = (cur >= 0 ? (cur + 1) + '/' + list.length + ' 章' : list.length + ' 章');
    cat.classList.add('wr-on');
    scrim.style.display = 'block';
    if (cur >= 0) {
      var curBtn = box.querySelector('button.cur');
      if (curBtn) { setTimeout(function () { curBtn.scrollIntoView({ block: 'center' }); }, 30); }
    }
    setTimeout(function () { try { input.focus(); } catch (e) { } }, 60);
    cat.__shown = shown;
  }

  function closeCatalog() {
    var cat = document.getElementById('wr-cat');
    var scrim = document.getElementById('wr-scrim');
    if (cat) { cat.classList.remove('wr-on'); }
    if (scrim) { scrim.style.display = 'none'; }
  }

  function gotoChapter(idx) {
    var list = chapters();
    var el = list[idx];
    if (!el) { toast('这一章好像被网站换掉了'); return; }
    var live = el;
    if (live.scrollIntoView) { try { live.scrollIntoView({ block: 'center' }); } catch (e) { } }
    live.click();
    closeCatalog();
  }

  function shelf() {
    var b = document.querySelector('[data-wr-shelf-btn]');
    if (b) { b.click(); return; }
    location.href = 'https://weread.qq.com/web/shelf';
  }

  function ensure() {
    if (!document.body) { return; }
    ensureStyle();
    if (!document.getElementById('wr-bar')) {
      var bar = document.createElement('div');
      bar.id = 'wr-bar';
      bar.innerHTML = '<button type="button" data-a="shelf" title="回到书架">书架</button>' +
        '<button type="button" data-a="cat" title="目录">目录</button>';
      document.body.appendChild(bar);

      var scrim = document.createElement('div');
      scrim.id = 'wr-scrim';
      scrim.addEventListener('click', closeCatalog);
      document.body.appendChild(scrim);

      var cat = document.createElement('div');
      cat.id = 'wr-cat';
      cat.innerHTML = '<div class="h"><b>目录</b><span class="cnt"></span><span class="x" title="关闭">×</span></div>' +
        '<div class="s"><input type="search" placeholder="搜索章节"></div><div class="list"></div>';
      document.body.appendChild(cat);

      var toastEl = document.createElement('div');
      toastEl.id = 'wr-toast';
      document.body.appendChild(toastEl);

      bar.addEventListener('click', function (ev) {
        var btn = ev.target.closest ? ev.target.closest('button') : null;
        if (!btn) { return; }
        var a = btn.getAttribute('data-a');
        if (a === 'shelf') { shelf(); }
        else { openCatalog(); }
      });
      cat.querySelector('.x').addEventListener('click', closeCatalog);
      cat.querySelector('input').addEventListener('input', function (ev) {
        var list = chapters();
        buildList(cat.querySelector('.list'), ev.target.value, currentIndex(list));
      });
      cat.querySelector('.list').addEventListener('click', function (ev) {
        var btn = ev.target.closest ? ev.target.closest('button') : null;
        if (!btn) { return; }
        gotoChapter(parseInt(btn.getAttribute('data-idx'), 10));
      });
      document.addEventListener('keydown', function (ev) {
        if (ev.key === 'Escape') { closeCatalog(); }
      }, true);
    } else {
      // 主题变了要重刷样式
      ensureStyle();
    }
  }

  ensure();
  setInterval(function () {
    try { ensure(); } catch (e) { }
  }, 2500);
  setTimeout(function () { try { ensure(); } catch (e) { } }, 900);
  return 'ok';
})()
