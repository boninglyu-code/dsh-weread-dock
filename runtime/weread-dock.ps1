<#
  微读侧栏 · sidecar

  把一个真正处在阅读状态里的微信读书窗口，停靠在 DSH 界面的右侧；
  同时在本机 127.0.0.1 上开一个小型控制接口，供浏览器侧的面板读取统计数据。

  用法：
    -Dock          打开并停靠阅读窗口
    -Toggle        开 / 关阅读窗口
    -Auto          随机启动：拉起热键监听和控制接口，再打开窗口
    -Ensure        只拉起热键监听和控制接口（宿主插件启动时调用）
    -Sync          前台跑一次书架同步（同步 + 统计）
    -Stop          停止本机侧栏服务
    -Hotkey        前台跑热键监听
    -Server        前台跑控制接口

  说明：Windows PowerShell 5.1 读取无 BOM 的 UTF-8 脚本会按 GBK 解析，本文件必须带 BOM。
#>
param(
    [switch]$Dock,
    [switch]$Toggle,
    [switch]$Auto,
    [switch]$Ensure,
    [switch]$Sync,
    [switch]$Stop,
    [switch]$Hotkey,
    [switch]$Server,
    [switch]$ReaderWatch,
    [switch]$LoginCheck,
    [int]$Width = 440,
    [int]$Gutter = 46,
    [int]$ControlPort = 19222,
    [int]$DebugPort = 9222,
    [string]$ProfileDir = '',
    [string]$DataHome = ''
)

$ErrorActionPreference = 'Stop'
$Version = '0.2.5'

# ---- 路径 -------------------------------------------------------------------

$here = Split-Path -Parent $PSCommandPath
$runtimeDir = $here

function Resolve-DataHome {
    if ($DataHome) { return $DataHome }
    if ($env:WEREAD_DOCK_HOME) { return $env:WEREAD_DOCK_HOME }
    # 老式的「脚本即数据目录」
    if ((Test-Path (Join-Path $here 'Default\Network\Cookies')) -or (Test-Path (Join-Path $here 'library'))) {
        return $here
    }
    $legacy = Join-Path $env:LOCALAPPDATA 'weread-dock'
    if (Test-Path (Join-Path $legacy 'Default\Network\Cookies')) { return $legacy }
    return (Join-Path $env:LOCALAPPDATA 'dsh-weread')
}
$DataHome = Resolve-DataHome

$libDir     = Join-Path $DataHome 'library'
$logFile    = Join-Path $DataHome 'weread-dock.log'
$stateFile  = Join-Path $DataHome 'dock-state.json'
$hotkeyPid  = Join-Path $DataHome 'hotkey.pid'
$srvPidFile = Join-Path $DataHome 'control.pid'
$syncPidFile = Join-Path $DataHome 'sync.pid'
$syncStateFile = Join-Path $DataHome 'sync.json'

if (-not (Test-Path $DataHome)) { New-Item -ItemType Directory -Path $DataHome -Force | Out-Null }
if (-not (Test-Path $libDir))  { New-Item -ItemType Directory -Path $libDir -Force | Out-Null }

if (-not $ProfileDir) {
    if (Test-Path (Join-Path $DataHome 'Default\Network\Cookies')) {
        $ProfileDir = $DataHome
    } else {
        $ProfileDir = Join-Path $DataHome 'profile'
        if (-not (Test-Path $ProfileDir)) { New-Item -ItemType Directory -Path $ProfileDir -Force | Out-Null }
    }
}

# ---- Win32 ------------------------------------------------------------------

if (-not ('WDock' -as [type])) {
    Add-Type -Namespace '' -Name 'WDock' -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, out RECT pvParam, uint fWinIni);
[DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
'@
}

# 125%/150% 缩放下，不声明 DPI 感知会让 SetWindowPos 的坐标被二次缩放，窗口就贴不到屏幕右边
try { [void][WDock]::SetThreadDpiAwarenessContext([IntPtr]::new(-4)) } catch { try { [void][WDock]::SetProcessDPIAware() } catch { } }

$SPI_GETWORKAREA = 0x0030
$SW_HIDE = 0
$SW_SHOW = 5
$SWP_SHOWWINDOW = 0x0040
$SWP_NOACTIVATE = 0x0010
$HWND_TOPMOST = [IntPtr]::new(-1)
$HWND_NOTOPMOST = [IntPtr]::new(-2)

# ---- 小工具 -----------------------------------------------------------------

function Write-Log([string]$msg) {
    try {
        $line = ('{0} {1}' -f (Get-Date -Format 'HH:mm:ss'), $msg)
        Add-Content -Path $logFile -Value $line -Encoding UTF8
    } catch { }
}

function Write-JsonFile([string]$Path, $Object) {
    $json = $Object | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($Path, $json, (New-Object Text.UTF8Encoding($false)))
}

function Read-TextFile([string]$Path) {
    if (-not (Test-Path $Path)) { return '' }
    return ([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)).TrimStart([char]0xFEFF)
}

try { Add-Type -AssemblyName System.Net.WebSockets -ErrorAction SilentlyContinue } catch { }

function Invoke-Cdp {
    param([string]$WsUrl, [string]$Method, [hashtable]$Params = @{}, [int]$TimeoutSec = 60)
    $ws = [System.Net.WebSockets.ClientWebSocket]::new()
    $cts = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($TimeoutSec))
    try {
        $null = $ws.ConnectAsync([Uri]$WsUrl, $cts.Token).GetAwaiter().GetResult()
        $payload = @{ id = 1; method = $Method; params = $Params } | ConvertTo-Json -Depth 20 -Compress
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
        $null = $ws.SendAsync([ArraySegment[byte]]::new($bytes), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $cts.Token).GetAwaiter().GetResult()
        $buf = New-Object byte[] 4194304
        $sb = [System.Text.StringBuilder]::new()
        while ($true) {
            $r = $ws.ReceiveAsync([ArraySegment[byte]]::new($buf), $cts.Token).GetAwaiter().GetResult()
            if ($r.Count -gt 0) { [void]$sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $r.Count)) }
            if ($r.EndOfMessage) { break }
        }
        return ($sb.ToString() | ConvertFrom-Json)
    } finally { $ws.Dispose() }
}

function Get-WereadTarget {
    try {
        $list = (Invoke-WebRequest "http://127.0.0.1:$DebugPort/json/list" -UseBasicParsing -TimeoutSec 4).Content | ConvertFrom-Json
        return ($list | Where-Object { $_.url -like '*weread.qq.com*' -and $_.type -eq 'page' } | Select-Object -First 1)
    } catch { return $null }
}

function Invoke-PageJs([string]$WsUrl, [string]$Js, [int]$TimeoutSec = 20) {
    $r = Invoke-Cdp -WsUrl $WsUrl -Method 'Runtime.evaluate' -Params @{ expression = $Js; awaitPromise = $true; returnByValue = $true } -TimeoutSec $TimeoutSec
    if ($r.result.exceptionDetails) { throw "JS error: $($r.result.exceptionDetails.text)" }
    return $r.result.result.value
}

# 登录态：直接问书架接口，比看页面上有没有「登录」两个字可靠
function Test-WereadLogin {
    $target = Get-WereadTarget
    if (-not $target) { return $false }
    try {
        $v = Invoke-PageJs $target.webSocketDebuggerUrl "(async () => { try { const r = await fetch('/web/shelf/sync?synckey=0&teenmode=0&album=1', {credentials:'include'}); const j = await r.json(); return String(j.errCode || 0); } catch (e) { return 'ERR'; } })()"
        return ($v -eq '0')
    } catch { return $false }
}

# 掉登录时直接把二维码摆到用户面前，而不是让他对着空白页发呆
function Show-LoginPage {
    $target = Get-WereadTarget
    if (-not $target) { return $false }
    try {
        if ($target.url -notmatch 'weread\.qq\.com/?$') {
            [void](Invoke-Cdp -WsUrl $target.webSocketDebuggerUrl -Method 'Page.navigate' -Params @{ url = 'https://weread.qq.com/' })
            Start-Sleep -Seconds 4
        }
        $target = Get-WereadTarget
        if (-not $target) { return $false }
        $clicked = Invoke-PageJs $target.webSocketDebuggerUrl "(() => { const all = [...document.querySelectorAll('button,a,div,span')]; const hit = all.find(e => { const t = (e.innerText || '').trim(); return t === '登录' || t === '立即登录'; }); if (hit) { hit.click(); return '1'; } return '0'; })()"
        Write-Log "login page shown (clicked=$clicked)"
        return $true
    } catch { Write-Log "Show-LoginPage failed: $($_.Exception.Message)"; return $false }
}

function Get-PsExe {
    return (Get-Process -Id $PID).Path
}

function Find-Edge {
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\Application\msedge.exe')
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    foreach ($key in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe'
    )) {
        try {
            $p = (Get-ItemProperty -Path $key -ErrorAction Stop).'(default)'
            if ($p -and (Test-Path $p)) { return $p }
        } catch { }
    }
    return ''
}

$script:lastError = ''

# ---- 窗口 -------------------------------------------------------------------

function Get-PanelPids {
    $want = ($ProfileDir -replace '\\', '\').TrimEnd('\')
    $out = @()
    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" -ErrorAction Stop
        foreach ($p in $procs) {
            $cmd = [string]$p.CommandLine
            if ($cmd -and $cmd.IndexOf($want, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $out += [int]$p.ProcessId
            }
        }
    } catch { }
    return $out
}

function Get-PanelWindow {
    foreach ($procId in @(Get-PanelPids)) {
        try {
            $proc = Get-Process -Id $procId -ErrorAction Stop
            $h = $proc.MainWindowHandle
            if ($h -ne [IntPtr]::Zero -and [WDock]::IsWindowVisible($h)) { return $h }
        } catch { }
    }
    return [IntPtr]::Zero
}

function Set-Docked([IntPtr]$hwnd) {
    if ($hwnd -eq [IntPtr]::Zero -or -not [WDock]::IsWindow($hwnd)) { return $false }
    $wa = New-Object WDock+RECT
    if (-not [WDock]::SystemParametersInfo($SPI_GETWORKAREA, 0, [ref]$wa, 0)) { return $false }
    # 右边留出一条给胶囊的通道，否则窗口会把胶囊整条盖住，用户就点不到开关了
    $x = $wa.Right - $Width - $Gutter
    $y = $wa.Top
    $h = $wa.Bottom - $wa.Top
    [void][WDock]::SetWindowPos($hwnd, $HWND_TOPMOST, $x, $y, $Width, $h, ($SWP_SHOWWINDOW -bor $SWP_NOACTIVATE))
    return $true
}

function Save-State([bool]$visible) {
    $st = @{ visible = $visible; width = $Width; profile = $ProfileDir; updated = (Get-Date).ToString('s') }
    try { Write-JsonFile $stateFile $st } catch { }
}

function Start-Panel {
    $edge = Find-Edge
    if (-not $edge) {
        $script:lastError = 'edge-missing'
        Write-Log 'edge missing'
        return $false
    }
    $hwnd = Get-PanelWindow
    if ($hwnd -ne [IntPtr]::Zero) {
        [void][WDock]::ShowWindow($hwnd, $SW_SHOW)
        [void](Set-Docked $hwnd)
        Save-State $true
        return $true
    }
    $wa = New-Object WDock+RECT
    [void][WDock]::SystemParametersInfo($SPI_GETWORKAREA, 0, [ref]$wa, 0)
    $argsLine = @(
        "--app=https://weread.qq.com/web/shelf",
        "--user-data-dir=`"$ProfileDir`"",
        "--remote-debugging-port=$DebugPort",
        "--remote-debugging-address=127.0.0.1",
        "--window-size=$Width,$($wa.Bottom - $wa.Top)",
        "--window-position=$($wa.Right - $Width),$($wa.Top)",
        '--no-first-run',
        '--no-default-browser-check'
    ) -join ' '
    Write-Log "launch: $edge $argsLine"
    try { Start-Process -FilePath $edge -ArgumentList $argsLine | Out-Null } catch {
        $script:lastError = 'launch-failed'
        Write-Log "launch failed: $_"
        return $false
    }
    for ($i = 0; $i -lt 50; $i++) {
        Start-Sleep -Milliseconds 300
        $hwnd = Get-PanelWindow
        if ($hwnd -ne [IntPtr]::Zero) {
            [void](Set-Docked $hwnd)
            Save-State $true
            Write-Log 'panel docked'
            Start-LoginCheck
            [void](Install-ReaderButton)
            return $true
        }
    }
    $script:lastError = 'window-missing'
    Write-Log 'window not found after launch'
    return $false
}

# 每次显示窗口后，后台等几秒确认是否还登录着；掉登录就把二维码摆出来
function Start-LoginCheck {
    try {
        $ps = Get-PsExe
        $line = '"{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -LoginCheck -ProfileDir "{2}" -DataHome "{3}" -ControlPort {4} -DebugPort {5}' -f $ps, $PSCommandPath, $ProfileDir, $DataHome, $ControlPort, $DebugPort
        Start-Process -FilePath $ps -ArgumentList $line -WindowStyle Hidden | Out-Null
    } catch { Write-Log "login check spawn failed: $($_.Exception.Message)" }
}

function Watch-ReaderBar {
    $deadline = (Get-Date).AddHours(6)
    while ((Get-Date) -lt $deadline) {
        try {
            [void](Install-ReaderButton)
        } catch { }
        Start-Sleep -Seconds 6
    }
}

function Start-ReaderWatch {
    try {
        $pidFile = Join-Path $DataHome 'watch.pid'
        if (Test-Path $pidFile) {
            $old = ([IO.File]::ReadAllText($pidFile)).Trim()
            if ($old -and (Get-Process -Id $old -ErrorAction SilentlyContinue)) { return }
        }
        $ps = Get-PsExe
        $line = '"{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -ReaderWatch -ProfileDir "{2}" -DataHome "{3}" -ControlPort {4} -DebugPort {5}' -f $ps, $PSCommandPath, $ProfileDir, $DataHome, $ControlPort, $DebugPort
        $p = Start-Process -FilePath $ps -ArgumentList $line -WindowStyle Hidden -PassThru
        [IO.File]::WriteAllText($pidFile, [string]$p.Id)
        Write-Log "reader watch started: $($p.Id)"
    } catch { Write-Log "reader watch failed: $($_.Exception.Message)" }
}

function Get-WereadTargets {
    try {
        $r = Invoke-WebRequest "http://127.0.0.1:$DebugPort/json/list" -UseBasicParsing -TimeoutSec 4
        $list = $r.Content | ConvertFrom-Json
        return @($list | Where-Object { $_.type -eq 'page' -and $_.url -like '*weread.qq.com*' })
    } catch {
        return @()
    }
}

function Install-ReaderButton {
    try {
        $targets = Get-WereadTargets
        if (-not $targets -or $targets.Count -eq 0) { return $false }
        $src = @'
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

'@
        $done = 0
        foreach ($t in $targets) {
            try {
                [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Page.addScriptToEvaluateOnNewDocument' -Params @{ source = $src } -TimeoutSec 8)
                [void](Invoke-Cdp -WsUrl $t.webSocketDebuggerUrl -Method 'Runtime.evaluate' -Params @{ expression = $src; awaitPromise = $false } -TimeoutSec 8)
                $done++
            } catch { }
        }
        if ($done -gt 0) { Write-Log "reader quickbar installed in $done page(s)"; return $true }
        return $false
    } catch {
        Write-Log "reader button failed: $($_.Exception.Message)"
        return $false
    }
}

function Hide-Panel {
    $hwnd = Get-PanelWindow
    if ($hwnd -eq [IntPtr]::Zero) { Save-State $false; return $false }
    [void][WDock]::ShowWindow($hwnd, $SW_HIDE)
    Save-State $false
    return $true
}

function Toggle-Panel {
    $hwnd = Get-PanelWindow
    if ($hwnd -ne [IntPtr]::Zero) {
        if ([WDock]::IsWindowVisible($hwnd)) {
            [void][WDock]::ShowWindow($hwnd, $SW_HIDE)
            Save-State $false
            return $false
        }
        [void][WDock]::ShowWindow($hwnd, $SW_SHOW)
        [void](Set-Docked $hwnd)
        Save-State $true
        Start-LoginCheck
        [void](Install-ReaderButton)
        return $true
    }
    return (Start-Panel)
}

function Navigate-ToShelf {
    try {
        $list = Invoke-RestMethod -Uri "http://127.0.0.1:$DebugPort/json/list" -TimeoutSec 3
        $page = $list | Where-Object { $_.type -eq 'page' -and $_.url -like '*weread.qq.com*' } | Select-Object -First 1
        if (-not $page) { return $false }
        $ws = New-Object System.Net.WebSockets.ClientWebSocket
        $ct = [Threading.CancellationToken]::None
        $ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl, $ct).Wait(4000) | Out-Null
        $payload = @{ id = 1; method = 'Page.navigate'; params = @{ url = 'https://weread.qq.com/web/shelf' } } | ConvertTo-Json -Compress -Depth 4
        $bytes = [Text.Encoding]::UTF8.GetBytes($payload)
        $seg = New-Object System.ArraySegment[byte] -ArgumentList @(,$bytes)
        $ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $ct).Wait(4000) | Out-Null
        $ws.Dispose()
        return $true
    } catch {
        Write-Log "navigate: $_"
        return $false
    }
}

# ---- 服务进程 ---------------------------------------------------------------

function Test-Port([int]$port) {
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $c.BeginConnect('127.0.0.1', $port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne(400)) { return $false }
        $c.EndConnect($iar)
        return $true
    } catch { return $false } finally { $c.Close() }
}

function Start-HotkeyServer {
    if (Test-Port 19223) { return }
    $ps = Get-PsExe
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"", '-Hotkey', '-DataHome', "`"$DataHome`"", '-ProfileDir', "`"$ProfileDir`"", '-ControlPort', "$ControlPort", '-Width', "$Width")
    Start-Process -FilePath $ps -ArgumentList ($a -join ' ') -WindowStyle Hidden | Out-Null
    Write-Log 'hotkey server spawned'
}

function Start-ControlServer {
    if (Test-Port $ControlPort) { return }
    $ps = Get-PsExe
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"", '-Server', '-DataHome', "`"$DataHome`"", '-ProfileDir', "`"$ProfileDir`"", '-ControlPort', "$ControlPort", '-DebugPort', "$DebugPort", '-Width', "$Width")
    Start-Process -FilePath $ps -ArgumentList ($a -join ' ') -WindowStyle Hidden | Out-Null
    Write-Log 'control server spawned'
}

function Start-SyncJob {
    $ps = Get-PsExe
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"", '-Sync', '-DataHome', "`"$DataHome`"", '-DebugPort', "$DebugPort")
    $p = Start-Process -FilePath $ps -ArgumentList ($a -join ' ') -WindowStyle Hidden -PassThru
    Set-Content -Path $syncPidFile -Value $p.Id -Encoding ASCII
    Write-JsonFile $syncStateFile @{ ok = $true; running = $true; startedAt = (Get-Date).ToString('s') }
    Write-Log "sync job started pid=$($p.Id)"
}

function Test-SyncRunning {
    if (-not (Test-Path $syncPidFile)) { return $false }
    $line = (Get-Content $syncPidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if (-not $line) { return $false }
    try { return [bool](Get-Process -Id ([int]$line) -ErrorAction Stop) } catch { return $false }
}

function Run-Sync {
    Write-JsonFile $syncStateFile @{ ok = $true; running = $true; startedAt = (Get-Date).ToString('s') }
    $message = ''
    try {
        $sync = Join-Path $runtimeDir 'weread-sync.ps1'
        $stats = Join-Path $runtimeDir 'weread-stats.ps1'
        if (-not (Test-Path $sync)) { throw 'missing weread-sync.ps1' }
        Write-Log 'sync: start'
        $out = & (Get-PsExe) -NoProfile -ExecutionPolicy Bypass -File $sync -DataHome $DataHome -Port $DebugPort 2>&1
        $out | Add-Content -Path $logFile -Encoding UTF8
        Write-Log 'sync: fetch done'
        if (Test-Path $stats) {
            & (Get-PsExe) -NoProfile -ExecutionPolicy Bypass -File $stats -DataHome $DataHome 2>&1 | Add-Content -Path $logFile -Encoding UTF8
        }
        Write-Log 'sync: stats done'
        $message = '同步完成'
    } catch {
        $message = "同步失败：$_"
        Write-Log "sync failed: $_"
    }
    Write-JsonFile $syncStateFile @{ ok = ($message -eq '同步完成'); running = $false; doneAt = (Get-Date).ToString('s'); message = $message }
    Remove-Item $syncPidFile -ErrorAction SilentlyContinue
}

# ---- 数据 -------------------------------------------------------------------

function Read-LibraryFile([string]$name, [string]$fallback) {
    $p = Join-Path $libDir $name
    if (-not (Test-Path $p)) { return $fallback }
    $t = Read-TextFile $p
    if (-not $t) { return $fallback }
    return $t
}

function Read-SyncState {
    if (Test-SyncRunning) { return '{"ok":true,"running":true}' }
    $t = Read-TextFile $syncStateFile
    if (-not $t) { return '{"ok":true,"running":false}' }
    return $t
}

function Get-HighlightSample([int]$Count) {
    $rawFile = Join-Path $libDir 'raw.json'
    if (-not (Test-Path $rawFile)) { return '{"ok":false,"error":"no data"}' }
    try {
        $raw = (Read-TextFile $rawFile) | ConvertFrom-Json
        $titles = @{}
        $bookList = if ($raw.books -is [System.Array]) { @($raw.books) } else { @($raw.books.PSObject.Properties | ForEach-Object { $_.Value }) }
        foreach ($b in $bookList) {
            if ($b -and $b.bookId) { $titles[[string]$b.bookId] = $b }
        }
        $all = New-Object System.Collections.ArrayList
        foreach ($p in @($raw.marks.PSObject.Properties)) {
            $b = $titles[[string]$p.Name]
            $bt = if ($b) { [string]$b.title } else { '' }
            $ba = if ($b) { [string]$b.author } else { '' }
            foreach ($m in @($p.Value)) {
                if (-not $m.text) { continue }
                [void]$all.Add([pscustomobject]@{
                    book    = $bt
                    author  = $ba
                    chapter = [string]$m.chapter
                    text    = [string]$m.text
                    time    = [long]$m.time
                })
            }
        }
        $total = $all.Count
        if ($total -eq 0) { return '{"ok":true,"total":0,"items":[]}' }
        $n = [Math]::Min($Count, $total)
        $rnd = New-Object System.Random
        $idx = New-Object 'System.Collections.Generic.HashSet[int]'
        $guard = 0
        while ($idx.Count -lt $n -and $guard -lt 5000) {
            [void]$idx.Add($rnd.Next(0, $total))
            $guard++
        }
        $items = @()
        foreach ($i in $idx) { $items += $all[$i] }
        return (@{ ok = $true; total = $total; items = $items } | ConvertTo-Json -Depth 4 -Compress)
    } catch {
        Write-Log "highlights: $_"
        return '{"ok":false,"error":"read failed"}'
    }
}

# ---- 热键 -------------------------------------------------------------------

function Run-HotkeyLoop {
    Set-Content -Path $hotkeyPid -Value $PID -Encoding ASCII
    Write-Log 'hotkey loop up'
    $wDown = $false
    $bDown = $false
    while ($true) {
        try {
            $ctrl = ([WDock]::GetAsyncKeyState(0x11) -band 0x8000) -ne 0
            $alt = ([WDock]::GetAsyncKeyState(0x12) -band 0x8000) -ne 0
            $w = ([WDock]::GetAsyncKeyState(0x57) -band 0x8000) -ne 0
            $b = ([WDock]::GetAsyncKeyState(0x42) -band 0x8000) -ne 0
            if ($ctrl -and $alt -and $w) {
                if (-not $wDown) { $wDown = $true; [void](Toggle-Panel) }
            } else { $wDown = $false }
            if ($ctrl -and $alt -and $b) {
                if (-not $bDown) { $bDown = $true; [void](Navigate-ToShelf) }
            } else { $bDown = $false }
        } catch { }
        Start-Sleep -Milliseconds 80
    }
}

# ---- 控制接口 ---------------------------------------------------------------

function Send-Response($stream, [int]$code, [string]$body) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($body)
    $text = [string]$code + ' ' + $(if ($code -eq 200) { 'OK' } elseif ($code -eq 204) { 'No Content' } else { 'Error' })
    $hdr = "HTTP/1.1 $text`r`nContent-Type: application/json; charset=utf-8`r`nAccess-Control-Allow-Origin: *`r`nAccess-Control-Allow-Methods: GET, POST, OPTIONS`r`nAccess-Control-Allow-Headers: *`r`nContent-Length: $($bytes.Length)`r`nCache-Control: no-store`r`nConnection: close`r`n`r`n"
    $hb = [Text.Encoding]::ASCII.GetBytes($hdr)
    $stream.Write($hb, 0, $hb.Length)
    if ($bytes.Length -gt 0) { $stream.Write($bytes, 0, $bytes.Length) }
    $stream.Flush()
}

function Run-ControlServer {
    Set-Content -Path $srvPidFile -Value $PID -Encoding ASCII
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $ControlPort)
    $listener.Start()
    Write-Log "control server listening on 127.0.0.1:$ControlPort (home=$DataHome)"
    Start-ReaderWatch

    while ($true) {
        $client = $null
        try {
            $client = $listener.AcceptTcpClient()
            $client.NoDelay = $true
            $stream = $client.GetStream()
            $stream.ReadTimeout = 600

            $sb = New-Object System.Text.StringBuilder
            $buf = New-Object byte[] 2048
            while ($true) {
                $n = 0
                try { $n = $stream.Read($buf, 0, $buf.Length) } catch { break }
                if ($n -le 0) { break }
                [void]$sb.Append([Text.Encoding]::ASCII.GetString($buf, 0, $n))
                if ($sb.ToString().Contains("`r`n`r`n")) { break }
                if ($sb.Length -gt 8192) { break }
            }
            $head = $sb.ToString().Split("`r`n")[0]
            $path = '/'
            if ($head -match '^[A-Z]+\s+(\S+)') { $path = $matches[1] }

            if ($head -match '^OPTIONS') {
                Send-Response $stream 204 ''
            }
            elseif ($path -match '^/health') {
                $edge = Find-Edge
                $body = (@{ ok = $true; home = $DataHome; edge = [bool]$edge; version = $Version } | ConvertTo-Json -Compress)
                Send-Response $stream 200 $body
            }
            elseif ($path -match '^/status') {
                $hwnd = Get-PanelWindow
                $vis = ($hwnd -ne [IntPtr]::Zero) -and [WDock]::IsWindowVisible($hwnd)
                $body = (@{ ok = $true; visible = [bool]$vis; syncing = (Test-SyncRunning); error = $script:lastError } | ConvertTo-Json -Compress)
                Send-Response $stream 200 $body
            }
            elseif ($path -match '^/toggle') {
                $vis = Toggle-Panel
                $body = (@{ ok = $true; visible = [bool]$vis; error = $script:lastError } | ConvertTo-Json -Compress)
                Send-Response $stream 200 $body
            }
            elseif ($path -match '^/shelf') {
                $ok = Navigate-ToShelf
                Send-Response $stream 200 (@{ ok = $ok } | ConvertTo-Json -Compress)
            }
            elseif ($path -match '^/stats') {
                Send-Response $stream 200 (Read-LibraryFile 'stats.json' '{"ok":false,"error":"no stats"}')
            }
            elseif ($path -match '^/insights') {
                Send-Response $stream 200 (Read-LibraryFile 'insights.json' '{"ok":false,"error":"no insights"}')
            }
            elseif ($path -match '^/readerbar') {
            $ok = Install-ReaderButton
            Send-Response $stream 200 (ConvertTo-Json @{ ok = $ok })
        }
        elseif ($path -match '^/highlights') {
                $cnt = 6
                if ($path -match 'count=(\d+)') { $cnt = [int]$matches[1] }
                if ($cnt -lt 1) { $cnt = 1 }
                if ($cnt -gt 30) { $cnt = 30 }
                Send-Response $stream 200 (Get-HighlightSample $cnt)
            }
            elseif ($path -match '^/login') {
                $shown = Show-LoginPage
                if ($shown) { Send-Response $stream 200 '{"ok":true,"shown":true}' }
                else { Send-Response $stream 200 '{"ok":false}' }
            }
            elseif ($path -match '^/syncstate') {
                Send-Response $stream 200 (Read-SyncState)
            }
            elseif ($path -match '^/sync') {
                if (Test-SyncRunning) { Send-Response $stream 200 '{"ok":true,"running":true}' }
                else {
                    Start-SyncJob
                    Send-Response $stream 200 '{"ok":true,"running":true,"started":true}'
                }
            }
            elseif ($path -match '^/refreshstats') {
                $stats = Join-Path $runtimeDir 'weread-stats.ps1'
                if (Test-Path $stats) {
                    & (Get-PsExe) -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $stats -DataHome $DataHome | Out-Null
                }
                Send-Response $stream 200 (Read-LibraryFile 'stats.json' '{"ok":false,"error":"refresh failed"}')
            }
            elseif ($path -match '^/quit') {
                Send-Response $stream 200 '{"ok":true,"stopping":true}'
                Stop-Sidecar
                break
            }
            else {
                Send-Response $stream 404 '{"ok":false,"error":"not found"}'
            }
        } catch {
            # 浏览器主动断开很常见，不当作错误
            $msg = [string]$_
            if ($msg -notmatch '中止了一个已建立的连接|established connection was aborted|已中止|closed') {
                Write-Log "srv: $msg"
            }
        } finally {
            if ($client) { try { $client.Close() } catch { } }
        }
    }
    $listener.Stop()
}

# ---- 停止 -------------------------------------------------------------------

function Stop-Sidecar {
    foreach ($f in @($hotkeyPid, $srvPidFile, $syncPidFile)) {
        $line = (Get-Content $f -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($line) {
            try {
                $p = Get-Process -Id ([int]$line) -ErrorAction Stop
                if ($p.Id -ne $PID) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
            } catch { }
        }
        Remove-Item $f -ErrorAction SilentlyContinue
    }
    Write-JsonFile $syncStateFile @{ ok = $true; running = $false; message = '已停止' }
    Write-Log 'sidecar stopped'
}

# ---- 主入口 -----------------------------------------------------------------

Write-Log "start: $($args -join ' ') dock=$Dock toggle=$Toggle auto=$Auto ensure=$Ensure sync=$Sync stop=$Stop hotkey=$Hotkey server=$Server"

if ($ReaderWatch) { Watch-ReaderBar; exit }

if ($LoginCheck) {
    Start-Sleep -Seconds 7
    $h = Get-PanelWindow
    if ($h -ne [IntPtr]::Zero -and [WDock]::IsWindowVisible($h)) {
        if (-not (Test-WereadLogin)) {
            Write-Log 'session expired; showing login page'
            [void](Show-LoginPage)
        } else { Write-Log 'session ok' }
    }
    exit
}
if ($Server) { Run-ControlServer; exit }
if ($Hotkey) { Run-HotkeyLoop; exit }
if ($Sync)   { Run-Sync; exit }
if ($Stop)   { Stop-Sidecar; exit }
if ($Auto) {
    Start-HotkeyServer
    Start-ControlServer
    Start-Sleep -Seconds 1
    [void](Start-Panel)
    exit
}
if ($Ensure) {
    Start-HotkeyServer
    Start-ControlServer
    exit
}
if ($Toggle) { [void](Toggle-Panel); exit }
if ($Dock)   { [void](Start-Panel); exit }

# 默认行为和 -Dock 一样
[void](Start-Panel)
