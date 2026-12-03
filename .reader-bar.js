(function () {
  if (window.__wrBar3) { return 'already'; }
  window.__wrBar3 = true;

  var CSS = [
    '#wr-bar{position:fixed;right:10px;bottom:118px;z-index:2147483647;display:flex;flex-direction:column;gap:8px;' +
      'margin:0;padding:0;border:0;background:transparent;inset:auto 10px 118px auto;width:54px;height:auto;}',
    '#wr-bar:popover-open{display:flex;}',
    '#wr-bar button{all:unset;box-sizing:border-box;width:54px;height:34px;display:flex;align-items:center;justify-content:center;' +
      'border-radius:13px;color:#fff;background:rgba(47,107,240,.92);border:1px solid rgba(255,255,255,.3);' +
      'box-shadow:0 6px 18px rgba(0,0,0,.25);font:12.5px/1 -apple-system,"Segoe UI","PingFang SC","Microsoft YaHei";' +
      'cursor:pointer;opacity:.9;transition:opacity .15s ease;}',
    '#wr-bar button:hover{opacity:1;}',
    '#wr-cat{position:fixed;inset:auto 10px 170px auto;width:296px;max-height:64vh;overflow:auto;padding:6px;margin:0;border:0;' +
      'border-radius:16px;background:#fff;color:#1f2329;box-shadow:0 18px 48px rgba(0,0,0,.28);' +
      'font:13px/1.5 -apple-system,"Segoe UI","PingFang SC","Microsoft YaHei";z-index:2147483648;}',
    '#wr-cat:popover-open{display:block;}',
    '#wr-cat h4{margin:8px 10px 6px;font-size:12px;color:#8a8f99;font-weight:600;}',
    '#wr-cat button{all:unset;box-sizing:border-box;display:block;width:100%;padding:7px 10px;border-radius:10px;' +
      'cursor:pointer;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}',
    '#wr-cat button:hover{background:#f2f5fb;}',
    '@media (prefers-color-scheme: dark){#wr-cat{background:#2a2a2c;color:#e8e8ea;} #wr-cat button:hover{background:#36363a;}}'
  ].join('');

  function ensureStyle() {
    if (document.getElementById('wr-bar-style')) { return; }
    var st = document.createElement('style');
    st.id = 'wr-bar-style';
    st.textContent = CSS;
    (document.head || document.documentElement).appendChild(st);
  }

  function chapterButtons() {
    var items = document.querySelectorAll('.readerCatalog_list_item_inner');
    var frag = document.createDocumentFragment();
    var h = document.createElement('h4');
    h.textContent = '目录 · 共 ' + items.length + ' 章';
    frag.appendChild(h);
    for (var i = 0; i < items.length; i++) {
      (function (idx) {
        var b = document.createElement('button');
        b.textContent = (items[idx].textContent || '').trim() || ('第 ' + (idx + 1) + ' 章');
        b.addEventListener('click', function (ev) {
          ev.stopPropagation();
          var live = document.querySelectorAll('.readerCatalog_list_item_inner')[idx];
          if (live) { live.click(); }
          hideCat();
        });
        frag.appendChild(b);
      })(i);
    }
    return frag;
  }

  function hideCat() {
    var c = document.getElementById('wr-cat');
    if (c) { try { c.hidePopover(); } catch (e) { c.removeAttribute('open'); } }
  }

  function toggleCat() {
    var c = document.getElementById('wr-cat');
    if (!c) { return; }
    if (c.matches(':popover-open')) { hideCat(); return; }
    c.innerHTML = '';
    c.appendChild(chapterButtons());
    try { c.showPopover(); } catch (e) { c.setAttribute('open', ''); }
  }

  function build() {
    ensureStyle();
    var old = document.getElementById('wr-quickbar');
    if (old) { old.remove(); }
    if (document.getElementById('wr-bar')) { return; }

    var bar = document.createElement('div');
    bar.id = 'wr-bar';
    bar.setAttribute('popover', 'manual');

    var b1 = document.createElement('button');
    b1.textContent = '书架';
    b1.title = '回到书架';
    b1.addEventListener('click', function (e) {
      e.stopPropagation();
      location.href = 'https://weread.qq.com/web/shelf';
    });

    var b2 = document.createElement('button');
    b2.textContent = '目录';
    b2.title = '选择章节';
    b2.addEventListener('click', function (e) { e.stopPropagation(); toggleCat(); });

    bar.appendChild(b1);
    bar.appendChild(b2);

    var cat = document.createElement('div');
    cat.id = 'wr-cat';
    cat.setAttribute('popover', 'manual');

    document.body.appendChild(bar);
    document.body.appendChild(cat);
    try { bar.showPopover(); } catch (e) { }
  }

  build();
  setInterval(function () {
    try { build(); } catch (e) { }
  }, 2000);

  return 'installed';
})();
