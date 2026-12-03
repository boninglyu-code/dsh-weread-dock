cd 'D:\02.兴趣爱好\09.微信读书侧栏'
$p = (Resolve-Path runtime\weread-dock.ps1).Path
$t = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)
$nl = "`r`n"

$js = @'
(function () {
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
})();
'@

$fn = @"

function Install-ReaderButton {
    try {
        `$t = Get-WereadTarget
        if (-not `$t) { return `$false }
        `$src = @'
$js
'@
        [void](Invoke-Cdp -WsUrl `$t.webSocketDebuggerUrl -Method 'Page.addScriptToEvaluateOnNewDocument' -Params @{ source = `$src } -TimeoutSec 10)
        `$r = Invoke-Cdp -WsUrl `$t.webSocketDebuggerUrl -Method 'Runtime.evaluate' -Params @{ expression = `$src; awaitPromise = `$false } -TimeoutSec 10
        Write-Log 'reader shelf button installed'
        return `$true
    } catch {
        Write-Log "reader button failed: `$(`$_.Exception.Message)"
        return `$false
    }
}

function Hide-Panel {
"@

$a = "function Hide-Panel {"
if ($t.Contains($a)) {
  $t = $t.Replace($a, $fn -replace "`r`n", $nl -replace "`n", $nl)
  'fn inserted'
} else { 'MISS fn' }

# Start-Panel 里 dock 完成后注入
$a2 = "            Start-LoginCheck" + $nl + "            return `$true"
$b2 = "            Start-LoginCheck" + $nl + "            [void](Install-ReaderButton)" + $nl + "            return `$true"
if ($t.Contains($a2)) { $t = $t.Replace($a2, $b2); 'start hook ok' } else { 'MISS start hook' }

# Toggle-Panel 里显示已有窗口后注入
$a3 = "        Start-LoginCheck" + $nl + "        return `$true" + $nl + "    }" + $nl + "    return (Start-Panel)"
$b3 = "        Start-LoginCheck" + $nl + "        [void](Install-ReaderButton)" + $nl + "        return `$true" + $nl + "    }" + $nl + "    return (Start-Panel)"
if ($t.Contains($a3)) { $t = $t.Replace($a3, $b3); 'toggle hook ok' } else { 'MISS toggle hook' }

[IO.File]::WriteAllText($p, $t, (New-Object Text.UTF8Encoding($true)))
$errs = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errs)
"parse errors: $($errs.Count)"
if ($errs.Count) { $errs | Select-Object -First 3 | ForEach-Object { "L$($_.Extent.StartLineNumber): $($_.Message)" } }
