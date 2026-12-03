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
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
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

function Get-PanelWindow([switch]$IncludeHidden) {
    $pids = @(Get-PanelPids)
    if ($pids.Count -eq 0) { return [IntPtr]::Zero }
    $script:wrPids = $pids
    $script:wrHits = New-Object System.Collections.ArrayList
    $cb = [WDock+EnumWindowsProc]{
        param([IntPtr]$h, [IntPtr]$l)
        try {
            $owner = 0
            [void][WDock]::GetWindowThreadProcessId($h, [ref]$owner)
            if ($script:wrPids -notcontains $owner) { return $true }
            $r = New-Object WDock+RECT
            if (-not [WDock]::GetWindowRect($h, [ref]$r)) { return $true }
            $w = $r.Right - $r.Left
            $hh = $r.Bottom - $r.Top
            # 只看像“应用窗口”的那种：足够大，排除 0×0 的隐形窗口
            if ($w -lt 300 -or $hh -lt 300) { return $true }
            if (-not $IncludeHidden -and -not [WDock]::IsWindowVisible($h)) { return $true }
            [void]$script:wrHits.Add([pscustomobject]@{ hwnd = $h; area = ($w * $hh); visible = [WDock]::IsWindowVisible($h) })
        } catch { }
        return $true
    }
    [void][WDock]::EnumWindows($cb, [IntPtr]::Zero)
    if ($script:wrHits.Count -eq 0) { return [IntPtr]::Zero }
    # 优先可见的、面积最大的那个
    $best = $script:wrHits | Sort-Object -Property @{ Expression = 'visible'; Descending = $true }, @{ Expression = 'area'; Descending = $true } | Select-Object -First 1
    return [IntPtr]$best.hwnd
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
    $hwnd = Get-PanelWindow -IncludeHidden
    if ($hwnd -ne [IntPtr]::Zero) {
        if ([WDock]::IsIconic($hwnd)) { [void][WDock]::ShowWindow($hwnd, $SW_RESTORE) }
        else { [void][WDock]::ShowWindow($hwnd, $SW_SHOW) }
        [void](Set-Docked $hwnd)
        Save-State $true
        Write-Log 'panel reused'
        Start-LoginCheck
        # 注入交给后台巡检，控制接口不等它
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
            # 注入交给后台巡检，控制接口不等它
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
            # 注入交给后台巡检，控制接口不等它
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
          if (window.__wrBar4) { return 'already'; }
          window.__wrBar4 = true;
          // 老版本的半成品工具条：先拆掉再按新版重建（否则改版后永远停在旧 DOM）
          try {
            var _ob = document.getElementById('wr-bar');
            if (_ob && !_ob.querySelector('[data-a="cat"]')) {
              ['wr-bar', 'wr-scrim', 'wr-cat', 'wr-toast'].forEach(function (id) {
                var n = document.getElementById(id);
                if (n && n.parentNode) { n.parentNode.removeChild(n); }
              });
              window.__wrBar4 = false;
            }
          } catch (e) { }
undefinedundefinedwindow.__wrBar4 = true;
        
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
            // 老版本只注入了一个「书架」按钮，这里就地升级成新版
            var oldBar = document.getElementById('wr-bar');
            if (oldBar && !oldBar.querySelector('[data-a="cat"]')) {
              ['wr-bar', 'wr-scrim', 'wr-cat', 'wr-toast'].forEach(function (id) {
                var n = document.getElementById(id);
                if (n && n.parentNode) { n.parentNode.removeChild(n); }
              });
            }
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
    $hwnd = Get-PanelWindow -IncludeHidden
    if ($hwnd -eq [IntPtr]::Zero) { Save-State $false; return $false }
    [void][WDock]::ShowWindow($hwnd, $SW_HIDE)
    Save-State $false
    return $true
}

function Toggle-Panel {
    $hwnd = Get-PanelWindow -IncludeHidden
    if ($hwnd -ne [IntPtr]::Zero) {
        if ([WDock]::IsWindowVisible($hwnd) -and -not [WDock]::IsIconic($hwnd)) {
            [void][WDock]::ShowWindow($hwnd, $SW_HIDE)
            Save-State $false
            return $false
        }
        if ([WDock]::IsIconic($hwnd)) { [void][WDock]::ShowWindow($hwnd, $SW_RESTORE) }
        else { [void][WDock]::ShowWindow($hwnd, $SW_SHOW) }
        [void](Set-Docked $hwnd)
        Save-State $true
        Start-LoginCheck
        # 注入交给后台巡检，控制接口不等它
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
    # 单例靠进程扫描：19223 上没有监听时 Test-Port 永远是 false，会越起越多份监听循环
    $want = $DataHome
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop)) {
            if ($p.ProcessId -eq $PID) { continue }
            $cmd = [string]$p.CommandLine
            if (-not $cmd) { continue }
            if ($cmd.IndexOf('-Hotkey', [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            if ($cmd.IndexOf('weread-dock.ps1', [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            if ($cmd.IndexOf($want, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return }
        }
    } catch { }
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
        $code = $LASTEXITCODE
        $out | Add-Content -Path $logFile -Encoding UTF8
        if ($code -ne 0) {
            # 同步脚本自己保证失败不动旧数据，这里只需要如实报告，不要谎报“同步完成”
            $reason = switch ($code) {
                3 { '没抓到书架（可能登录过期了），旧数据没动' }
                4 { '这次抓取不完整，旧数据没动' }
                default { "同步脚本退出码 $code" }
            }
            throw $reason
        }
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
    # 先把阅读窗口关掉，否则「完全退出」之后窗口还浮在最上层，用户以为没退出
    foreach ($procId in @(Get-PanelPids)) {
        try {
            $p = Get-Process -Id $procId -ErrorAction Stop
            $h = $p.MainWindowHandle
            if ($h -ne [IntPtr]::Zero) {
                [void][WDock]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
            }
        } catch { }
    }
    Start-Sleep -Milliseconds 600
    $watchPid = Join-Path $DataHome 'watch.pid'
    foreach ($f in @($hotkeyPid, $srvPidFile, $syncPidFile, $watchPid)) {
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
