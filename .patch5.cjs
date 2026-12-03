const fs = require('fs');
const file = 'runtime/weread-dock.ps1';
let t = fs.readFileSync(file, 'utf8');
const b0 = t;
const EOL = '\r\n';

const js = `(function () {
  if (window.__wrShelfInstalled) return;
  window.__wrShelfInstalled = true;
  function add() {
    if (document.getElementById('wr-shelf-btn')) return;
    var b = document.createElement('div');
    b.id = 'wr-shelf-btn';
    b.textContent = '书架';
    b.title = '返回书架';
    b.style.cssText = 'position:fixed;right:10px;bottom:96px;z-index:2147483646;padding:3px 10px;border-radius:14px;' +
      'font:12px/1.5 -apple-system,"Segoe UI","PingFang SC","Microsoft YaHei";color:#fff;background:rgba(47,107,240,.86);' +
      'box-shadow:0 4px 14px rgba(0,0,0,.18);cursor:pointer;user-select:none;transition:opacity .2s ease;opacity:.72;';
    b.onmouseenter = function () { b.style.opacity = '1'; };
    b.onmouseleave = function () { b.style.opacity = '.72'; };
    b.onclick = function (e) {
      e.stopPropagation(); e.preventDefault();
      location.href = 'https://weread.qq.com/web/shelf';
    };
    document.body.appendChild(b);
  }
  add();
  setInterval(add, 3000);
})();`;

const fn = [
  'function Install-ReaderButton {',
  '    try {',
  '        $t = Get-WereadTarget',
  '        if (-not $t) { return $false }',
  "        $src = @'",
  js,
  "'@",
  "        [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Page.addScriptToEvaluateOnNewDocument' -Params @{ source = $src } -TimeoutSec 10)",
  "        [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Runtime.evaluate' -Params @{ expression = $src; awaitPromise = $false } -TimeoutSec 10)",
  "        Write-Log 'reader shelf button installed'",
  '        return $true',
  '    } catch {',
  '        Write-Log "reader button failed: $($_.Exception.Message)"',
  '        return $false',
  '    }',
  '}',
  '',
  ''
].join(EOL);

if (!t.includes('function Install-ReaderButton {')) {
  const anchor = 'function Hide-Panel {';
  if (!t.includes(anchor)) { console.log('MISS anchor'); process.exit(1); }
  t = t.replace(anchor, fn + anchor);
  console.log('fn inserted');
} else console.log('fn already present');

const sHook = ['            Start-LoginCheck', '            [void](Install-ReaderButton)', '            return $true'].join(EOL);
if (!t.includes('            [void](Install-ReaderButton)' + EOL + '            return $true')) {
  const a = ['            Start-LoginCheck', '            return $true'].join(EOL);
  if (t.includes(a)) { t = t.replace(a, sHook); console.log('start hook ok'); }
  else console.log('start hook: anchor missing');
} else console.log('start hook present');

// 修掉可能存在的、没有对应函数的 toggle 钩子重复
const dup = ['        [void](Install-ReaderButton)' + EOL + '        [void](Install-ReaderButton)'].join('');
if (t.includes(dup)) { t = t.replace(dup, '        [void](Install-ReaderButton)'); console.log('dedup hook'); }

if (t !== b0) {
  fs.writeFileSync(file, '\ufeff' + t.replace(/^\ufeff/, ''), 'utf8');
  console.log('written');
}
