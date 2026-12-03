const fs = require('fs');
const P = 'D:/02.兴趣爱好/09.微信读书侧栏/runtime/weread-dock.ps1';
let t = fs.readFileSync(P, 'utf8');
if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
let s = t.replace(/\r\n/g, '\n');
const done = [];
function rep(a, b, label) {
  if (s.indexOf(a) < 0) { console.log('MISS: ' + label); return; }
  s = s.replace(a, b); done.push(label);
}

// 1) P/Invoke: EnumWindows + IsIconic + GetWindowTextLength is not needed
rep(`[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);`,
`[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);`, 'pinvoke');

// 2) robust window discovery: MainWindowHandle is 0 for these Edge app windows
rep(`function Get-PanelWindow([switch]$IncludeHidden) {
    foreach ($procId in @(Get-PanelPids)) {
        try {
            $proc = Get-Process -Id $procId -ErrorAction Stop
            $h = $proc.MainWindowHandle
            if ($h -eq [IntPtr]::Zero) { continue }
            # 找隐藏窗口时可以包含隐藏状态，否则“收起再打开”会误以为窗口没了而重开一个
            if ($IncludeHidden -or [WDock]::IsWindowVisible($h)) { return $h }
        } catch { }
    }
    return [IntPtr]::Zero
}`,
`function Get-PanelWindow([switch]$IncludeHidden) {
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
}`, 'enumwindows finder');

// 3) restore minimized windows instead of SW_SHOW
rep(`    $hwnd = Get-PanelWindow -IncludeHidden
    if ($hwnd -ne [IntPtr]::Zero) {
        [void][WDock]::ShowWindow($hwnd, $SW_SHOW)
        [void](Set-Docked $hwnd)
        Save-State $true
        Write-Log 'panel reused'
        return $true
    }`,
`    $hwnd = Get-PanelWindow -IncludeHidden
    if ($hwnd -ne [IntPtr]::Zero) {
        if ([WDock]::IsIconic($hwnd)) { [void][WDock]::ShowWindow($hwnd, $SW_RESTORE) }
        else { [void][WDock]::ShowWindow($hwnd, $SW_SHOW) }
        [void](Set-Docked $hwnd)
        Save-State $true
        Write-Log 'panel reused'
        Start-LoginCheck
        [void](Install-ReaderButton)
        return $true
    }`, 'restore minimized in Start-Panel');

rep(`        if ([WDock]::IsWindowVisible($hwnd)) {
            [void][WDock]::ShowWindow($hwnd, $SW_HIDE)
            Save-State $false
            return $false
        }
        [void][WDock]::ShowWindow($hwnd, $SW_SHOW)`,
`        if ([WDock]::IsWindowVisible($hwnd) -and -not [WDock]::IsIconic($hwnd)) {
            [void][WDock]::ShowWindow($hwnd, $SW_HIDE)
            Save-State $false
            return $false
        }
        if ([WDock]::IsIconic($hwnd)) { [void][WDock]::ShowWindow($hwnd, $SW_RESTORE) }
        else { [void][WDock]::ShowWindow($hwnd, $SW_SHOW) }`, 'toggle restore');

fs.writeFileSync(P, '\uFEFF' + s.replace(/\n/g, '\r\n'), 'utf8');
console.log('applied: ' + done.join(', '));
