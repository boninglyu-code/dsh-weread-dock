# publish.ps1 -- 用 GitHub API 直接把本目录发布成一个仓库（不需要装 git）
#
# 用法：
#   1) 先注册 GitHub 账号：https://github.com/signup
#   2) 生成一个 token（Classic，勾选 repo 权限）：https://github.com/settings/tokens/new
#   3) 运行：
#        powershell -NoProfile -ExecutionPolicy Bypass -File .\publish.ps1 `
#            -Owner 你的用户名 -Repo dsh-weread -Token ghp_xxxxxxxx
#   4) 发布后到仓库 Settings 里确认可见性（本脚本默认创建 public 仓库）
#
# 只看会上传哪些文件（不联网、不需要 token）：
#        powershell -NoProfile -ExecutionPolicy Bypass -File .\publish.ps1 -DryRun
param(
    [string]$Owner = '',
    [string]$Repo = 'dsh-weread-dock',
    [string]$Token = '',
    [string]$Description = '微信读书贴边侧栏 for DeepSeek Harness：真实 Edge 窗口贴边阅读 + 右侧胶囊显示书架统计、划线摘录、荐书与外观设置',
    [switch]$Private,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSCommandPath

$skipDirs = @('library', '.git', '.market', '.shots', 'profile', 'node_modules', 'Default', 'GrApps', 'Edge', 'Blob_storage', 'Cache', 'Code Cache', 'GPUCache')
$skipExt = @('.log', '.pid', '.zip', '.7z')
$files = Get-ChildItem -Path $root -Recurse -File | Where-Object {
    $rel = $_.FullName.Substring($root.Length + 1)
    $parts = $rel -split '\\'
    ($parts | Where-Object { $skipDirs -contains $_ }).Count -eq 0 -and
    ($skipExt -notcontains $_.Extension) -and
    $_.Name -ne 'dock-state.json'
} | Sort-Object FullName

if ($DryRun) {
    Write-Host "将会上传 $($files.Count) 个文件："
    foreach ($f in $files) { Write-Host ('  ' + $f.FullName.Substring($root.Length + 1).Replace('\', '/')) }
    Write-Host ''
    Write-Host '（-DryRun 已结束，没有联网、没有上传任何东西）'
    return
}

if (-not $Owner -or -not $Token) { throw '需要 -Owner 与 -Token（想先预览请用 -DryRun）' }

$h = @{
    Authorization = "token $Token"
    'User-Agent'  = 'weread-dock-publish'
    Accept        = 'application/vnd.github+json'
}
$api = 'https://api.github.com'

Write-Host "[1/3] 校验 token"
try {
    $me = Invoke-RestMethod -Uri "$api/user" -Headers $h -TimeoutSec 30
    Write-Host "  登录为 $($me.login)"
    if ($Owner -ne $me.login) { Write-Host "  注意：Owner 与 token 用户不一致（$Owner vs $($me.login)）" }
} catch {
    throw "token 无效或无权限：$($_.Exception.Message)"
}

Write-Host "[2/3] 创建仓库 $Owner/$Repo"
$body = @{
    name        = $Repo
    description = $Description
    private     = [bool]$Private
    has_issues  = $true
    has_wiki    = $false
} | ConvertTo-Json
try {
    $repoObj = Invoke-RestMethod -Uri "$api/user/repos" -Method Post -Headers $h -Body $body -ContentType 'application/json' -TimeoutSec 30
    Write-Host "  已创建：$($repoObj.html_url)"
} catch {
    if ($_.Exception.Response.StatusCode.value__ -eq 422) {
        Write-Host '  仓库已存在，直接往里面传文件'
        $repoObj = Invoke-RestMethod -Uri "$api/repos/$Owner/$Repo" -Headers $h -TimeoutSec 30
    } else { throw }
}

Write-Host "[3/3] 上传 $($files.Count) 个文件"
$count = 0
foreach ($f in $files) {
    $rel = $f.FullName.Substring($root.Length + 1).Replace('\', '/')
    $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($f.FullName))
    $sha = $null
    try {
        $existing = Invoke-RestMethod -Uri "$api/repos/$Owner/$Repo/contents/$rel" -Headers $h -TimeoutSec 30 -ErrorAction Stop
        if ($existing.sha) { $sha = $existing.sha }
    } catch { }
    $payload = @{ message = "add $rel"; content = $b64 }
    if ($sha) { $payload.sha = $sha }
    try {
        Invoke-RestMethod -Uri "$api/repos/$Owner/$Repo/contents/$rel" -Method Put -Headers $h `
            -Body ($payload | ConvertTo-Json) -ContentType 'application/json' -TimeoutSec 60 | Out-Null
        $count++
        Write-Host "  + $rel"
    } catch {
        Write-Host "  ! $rel -> $($_.Exception.Message)"
    }
}

Write-Host ''
Write-Host "完成：$count 个文件已上传"
Write-Host "仓库地址：https://github.com/$Owner/$Repo"

Write-Host '[4/4] 设置 topics（插件市场要求 dsh-plugin）'
try {
    $topics = @{ names = @('dsh-plugin', 'deepseek-harness', 'weread', 'wechat-reading', 'reading-stats', 'sidebar', 'powershell') } | ConvertTo-Json
    Invoke-RestMethod -Uri "$api/repos/$Owner/$Repo/topics" -Method Put -Headers $h -Body $topics -ContentType 'application/json' -TimeoutSec 30 | Out-Null
    Write-Host '  topics 已设置：dsh-plugin, deepseek-harness, weread, ...'
} catch {
    Write-Host "  topics 设置失败（可手动在仓库 About 里加 dsh-plugin）：$($_.Exception.Message)"
}
