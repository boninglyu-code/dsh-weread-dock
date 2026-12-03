const fs = require('fs');
const file = 'runtime/weread-dock.ps1';
let t = fs.readFileSync(file, 'utf8');
const before = t;
const EOL = '\r\n';
const readerJs = fs.readFileSync('.reader-bar.js', 'utf8').replace(/\r?\n/g, EOL);

// 1) 用新的「书架 / 目录 / 顶部」工具条替换旧的单个书架按钮 JS
const oldStart = "        $src = @'";
const idx = t.indexOf(oldStart);
if (idx < 0) { console.log('MISS src block'); process.exit(1); }
const endMarker = "'@" + EOL + "        [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Page.addScriptToEvaluateOnNewDocument'";
const endIdx = t.indexOf(endMarker, idx);
if (endIdx < 0) { console.log('MISS src end'); process.exit(1); }
t = t.slice(0, idx) + "        $src = @'" + EOL + readerJs + EOL + t.slice(endIdx + 2 + EOL.length);
console.log('js replaced');

// 2) 新增 -ReaderWatch 参数
const paramAnchor = "[switch]$Server,";
if (t.includes(paramAnchor) && !t.includes('[switch]$ReaderWatch')) {
  t = t.replace(paramAnchor, paramAnchor + EOL + '    [switch]$ReaderWatch,');
  console.log('param added');
}

// 3) ReaderWatch 循环函数 + 分发分支
const watchFn = [
  'function Watch-ReaderBar {',
  '    $deadline = (Get-Date).AddHours(6)',
  '    while ((Get-Date) -lt $deadline) {',
  '        try {',
  '            $h = Get-PanelWindow',
  '            if ($h -ne [IntPtr]::Zero -and [WDock]::IsWindowVisible($h)) { [void](Install-ReaderButton) }',
  '        } catch { }',
  '        Start-Sleep -Seconds 6',
  '    }',
  '}',
  '',
  ''
].join(EOL);
if (!t.includes('function Watch-ReaderBar {')) {
  t = t.replace('function Install-ReaderButton {', watchFn + 'function Install-ReaderButton {');
  console.log('watch fn added');
}

const dispAnchor = 'if ($LoginCheck) {';
const watchBranch = [
  'if ($ReaderWatch) { Watch-ReaderBar; exit }',
  ''
].join(EOL) + EOL;
if (t.includes(dispAnchor) && !t.includes('if ($ReaderWatch) {')) {
  t = t.replace(dispAnchor, watchBranch + dispAnchor);
  console.log('dispatch added');
}

// 4) Ensure / Auto 时把 watch 拉起来（只拉一次）
const ensureStart = '        if (-not (Test-Port $ControlPort)) {';
if (t.includes(ensureStart) && !t.includes('Start-ReaderWatch')) {
  const fn2 = [
    'function Start-ReaderWatch {',
    '    try {',
    '        $pidFile = Join-Path $DataHome ' + "'watch.pid'",
    '        if (Test-Path $pidFile) {',
    '            $old = ([IO.File]::ReadAllText($pidFile)).Trim()',
    '            if ($old -and (Get-Process -Id $old -ErrorAction SilentlyContinue)) { return }',
    '        }',
    '        $ps = Get-PsExe',
    '        $line = \'"{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -ReaderWatch -ProfileDir "{2}" -DataHome "{3}" -ControlPort {4} -DebugPort {5}\' -f $ps, $PSCommandPath, $ProfileDir, $DataHome, $ControlPort, $DebugPort',
    '        $p = Start-Process -FilePath $ps -ArgumentList $line -WindowStyle Hidden -PassThru',
    '        [IO.File]::WriteAllText($pidFile, [string]$p.Id)',
    '        Write-Log "reader watch started: $($p.Id)"',
    '    } catch { Write-Log "reader watch failed: $($_.Exception.Message)" }',
    '}',
    '',
    ''
  ].join(EOL);
  t = t.replace('function Install-ReaderButton {', fn2 + 'function Install-ReaderButton {');
  t = t.replace('        if (-not (Test-Port $ControlPort)) {', '        Start-ReaderWatch' + EOL + '        if (-not (Test-Port $ControlPort)) {');
  console.log('watch spawn added');
}

if (t !== before) {
  fs.writeFileSync(file, '\ufeff' + t.replace(/^\ufeff/, ''), 'utf8');
  console.log('written');
}
