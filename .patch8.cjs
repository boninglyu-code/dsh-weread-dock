const fs = require('fs');
const file = 'runtime/weread-dock.ps1';
let t = fs.readFileSync(file, 'utf8');
const EOL = '\r\n';
const before = t;

// 1) 新增 Get-WereadTargets（所有 weread 页面目标）
const fnTargets = [
  'function Get-WereadTargets {',
  '    try {',
  '        $r = Invoke-WebRequest "http://127.0.0.1:$DebugPort/json/list" -UseBasicParsing -TimeoutSec 4',
  '        $list = $r.Content | ConvertFrom-Json',
  '        return @($list | Where-Object { $_.type -eq \'page\' -and $_.url -like \'*weread.qq.com*\' })',
  '    } catch {',
  '        return @()',
  '    }',
  '}',
  '',
  ''
].join(EOL);
if (!t.includes('function Get-WereadTargets {')) {
  t = t.replace('function Install-ReaderButton {', fnTargets + 'function Install-ReaderButton {');
  console.log('targets fn added');
}

// 2) 注入逻辑改为遍历所有目标
const oldHead = [
  '        $t = Get-WereadTarget',
  '        if (-not $t) { return $false }'
].join(EOL);
const newHead = [
  '        $targets = Get-WereadTargets',
  '        if (-not $targets -or $targets.Count -eq 0) { return $false }'
].join(EOL);
if (t.includes(oldHead)) { t = t.replace(oldHead, newHead); console.log('head changed'); }

const oldTail = [
  "        [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Page.addScriptToEvaluateOnNewDocument' -Params @{ source = $src } -TimeoutSec 10)",
  "        [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Runtime.evaluate' -Params @{ expression = $src; awaitPromise = $false } -TimeoutSec 10)",
  "        Write-Log 'reader shelf button installed'",
  '        return $true'
].join(EOL);
const newTail = [
  '        $done = 0',
  '        foreach ($t in $targets) {',
  '            try {',
  "                [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Page.addScriptToEvaluateOnNewDocument' -Params @{ source = $src } -TimeoutSec 8)",
  "                [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Runtime.evaluate' -Params @{ expression = $src; awaitPromise = $false } -TimeoutSec 8)",
  '                $done++',
  '            } catch { }',
  '        }',
  '        if ($done -gt 0) { Write-Log "reader quickbar installed in $done page(s)"; return $true }',
  '        return $false'
].join(EOL);
if (t.includes(oldTail)) { t = t.replace(oldTail, newTail); console.log('tail changed'); }

if (t !== before) {
  fs.writeFileSync(file, '\ufeff' + t.replace(/^\ufeff/, ''), 'utf8');
  console.log('written');
} else {
  console.log('NO CHANGE');
}
