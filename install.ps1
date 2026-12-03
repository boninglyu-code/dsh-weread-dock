# install.ps1 -- 一键安装：桌面快捷方式 + 开机自启 + 拉起侧栏服务
#
# 用法（在仓库根目录跑）：
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -DataHome D:\me\weread
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall
#
# 为什么必须带 -ExecutionPolicy Bypass：
#   Windows 默认禁止运行未签名脚本（Restricted），双击 .ps1 会直接报
#   "cannot be loaded because running scripts is disabled"。
#
# 装了 DSH 插件的话其实不需要本脚本（插件启动时会自己拉起侧栏服务），
# 本脚本是给「只想单独跑侧栏、不装插件」的人用的。
param(
    [int]$Width = 440,
    [int]$ControlPort = 19222,
    [string]$DataHome = '',
    [switch]$NoAutostart,
    [switch]$NoStart,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSCommandPath
$dock = Join-Path $root 'runtime\weread-dock.ps1'
if (-not (Test-Path $dock)) { throw "找不到 $dock，请在仓库根目录运行本脚本" }

$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path $ps)) { $ps = 'powershell.exe' }

$startup = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
$desktop = [Environment]::GetFolderPath('Desktop')
$lnkName = '微信读书侧栏.lnk'
$desktopLnk = Join-Path $desktop $lnkName
$startupLnk = Join-Path $startup $lnkName

$homeArg = if ($DataHome) { " -DataHome `"$DataHome`"" } else { '' }
$effectiveHome = if ($DataHome) { $DataHome } elseif ($env:WEREAD_DOCK_HOME) { $env:WEREAD_DOCK_HOME } else { Join-Path $env:LOCALAPPDATA 'dsh-weread' }

function New-Lnk([string]$path, [string]$arguments) {
    $ws = New-Object -ComObject WScript.Shell
    $s = $ws.CreateShortcut($path)
    $s.TargetPath = $ps
    $s.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$dock"" $arguments"
    $s.WorkingDirectory = $root
    $s.IconLocation = "$ps,0"
    $s.Description = '微信读书侧栏：打开/收起右侧的微信读书窗口'
    $s.Save()
    Write-Host "  已创建 $path"
}

if ($Uninstall) {
    Write-Host '[1/2] 删除快捷方式'
    foreach ($p in @($desktopLnk, $startupLnk)) {
        if (Test-Path $p) { Remove-Item $p -Force; Write-Host "  已删除 $p" }
    }
    Write-Host '[2/2] 停止侧栏服务与阅读窗口'
    & $ps -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $dock -Stop -DataHome $effectiveHome
    Write-Host ''
    Write-Host "已卸载快捷方式和后台服务。数据仍保留在：$effectiveHome"
    Write-Host '（要彻底删除，手动删掉这个目录即可；插件本身请在 DSH 里移除。）'
    exit 0
}

Write-Host '[1/3] 环境检查'
$edge = @(
    (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
    (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
    (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\Application\msedge.exe')
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $edge) {
    Write-Host '  [!] 没有找到 Microsoft Edge。侧栏需要它来显示微信读书网页。'
    Write-Host '      装好 Edge 之后再跑一次本脚本。'
} else {
    Write-Host "  Edge: $edge"
}
$policy = Get-ExecutionPolicy
Write-Host "  执行策略：$policy"

Write-Host '[2/3] 创建快捷方式'
if (-not $NoAutostart) {
    New-Lnk $startupLnk "-Auto -Width $Width -ControlPort $ControlPort$homeArg"
} else {
    Write-Host '  已跳过开机自启 (-NoAutostart)'
}
New-Lnk $desktopLnk "-Toggle -Width $Width -ControlPort $ControlPort$homeArg"

Write-Host '[3/3] 启动侧栏服务'
if ($NoStart) {
    Write-Host '  已跳过启动 (-NoStart)'
} else {
    & $ps -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $dock -Auto -Width $Width -ControlPort $ControlPort -DataHome $effectiveHome
    Start-Sleep -Seconds 3
    $ok = $false
    try {
        $h = Invoke-RestMethod -Uri "http://127.0.0.1:$ControlPort/health" -TimeoutSec 5
        if ($h.ok) { $ok = $true; Write-Host "  服务已就绪（数据目录 $($h.home)），阅读窗口已停靠在屏幕右侧。" }
    } catch { }
    if (-not $ok) {
        Write-Host ''
        Write-Host '  [x] 侧栏服务没起来。先看日志：'
        Write-Host "      $effectiveHome\weread-dock.log"
        Write-Host '      常见原因：Edge 没装、执行策略禁止脚本、端口被人占用。'
        exit 1
    }
}

Write-Host ''
Write-Host '完成。'
Write-Host '  桌面「微信读书侧栏」双击 = 打开/收起右侧阅读窗口'
Write-Host '  Ctrl+Alt+W = 打开/收起，Ctrl+Alt+B = 回到书架'
Write-Host '  想彻底关掉：双击后点面板里的「完全退出」，或运行本脚本加 -Uninstall'
Write-Host "  数据目录：$effectiveHome （统计与登录态都在这里）"
