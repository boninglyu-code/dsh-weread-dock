# weread-stats.ps1 -- 从 library\raw.json 生成 library\stats.json
# 供 DSH 插件（右边框胶囊）读取：阅读时长统计 + 分类分布 + 最近在读。
# 只读本地文件，不联网、不碰微信读书接口。
param(
    [string]$Library = '',
    [string]$DataHome = ''
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
if (-not $here) { $here = Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $Library) {
    if ($DataHome) { $Library = Join-Path $DataHome 'library' }
    elseif ($env:WEREAD_DOCK_HOME) { $Library = Join-Path $env:WEREAD_DOCK_HOME 'library' }
    elseif (Test-Path (Join-Path $here 'library')) { $Library = Join-Path $here 'library' }
    elseif (Test-Path (Join-Path $env:LOCALAPPDATA 'weread-dock\profile')) { $Library = Join-Path $env:LOCALAPPDATA 'weread-dock\library' }
    else { $Library = Join-Path $env:LOCALAPPDATA 'dsh-weread\library' }
}
$rawPath = Join-Path $Library 'raw.json'
if (-not (Test-Path $rawPath)) { throw "找不到 $rawPath，请先运行 weread-sync.ps1" }
$raw = Get-Content $rawPath -Raw -Encoding UTF8 | ConvertFrom-Json

$books  = @{}
foreach ($b in $raw.books) { $books[[string]$b.bookId] = $b }
$prog   = @{}
foreach ($p in $raw.progress) { $prog[[string]$p.bookId] = $p }

# marks 是 书 id -> 划线数组 的字典
$marksTotal = 0
$marksBooks = 0
if ($raw.marks) {
    foreach ($prop in $raw.marks.PSObject.Properties) {
        $arr = @($prop.Value)
        if ($arr.Count -gt 0) { $marksTotal += $arr.Count; $marksBooks++ }
    }
}

function Get-Title([string]$id) { if ($books.ContainsKey($id)) { $books[$id].title } else { $id } }
function Get-Cat([string]$id)   { if ($books.ContainsKey($id)) { $books[$id].category } else { '' } }
function Get-Min([string]$id)   { if ($prog.ContainsKey($id)) { [int]$prog[$id].readingTime / 60 } else { 0 } }
function Get-Prog([string]$id)  { if ($prog.ContainsKey($id)) { [int]$prog[$id].progress } else { 0 } }

$rows = foreach ($id in $prog.Keys) {
    [pscustomobject]@{
        bookId   = $id
        title    = Get-Title $id
        category = Get-Cat $id
        minutes  = [math]::Round((Get-Min $id), 0)
        progress = Get-Prog $id
        updated  = if ($books.ContainsKey($id)) { [int64]$books[$id].readUpdateTime } else { 0 }
    }
}
$rows = @($rows)

$totalMinutes = ($rows | Measure-Object minutes -Sum).Sum
$started      = @($rows | Where-Object { $_.minutes -gt 0 -or $_.progress -gt 0 }).Count
$finished     = @($raw.books | Where-Object { [int]$_.finishReading -eq 1 }).Count
$unread       = @($raw.books | Where-Object {
    $id = [string]$_.bookId
    -not ($prog.ContainsKey($id)) -or ((Get-Min $id) -le 0 -and (Get-Prog $id) -eq 0)
}).Count

$top = @($rows | Sort-Object minutes -Descending | Select-Object -First 10 | ForEach-Object {
    [ordered]@{ title = $_.title; minutes = $_.minutes; progress = $_.progress; category = $_.category }
})

$recent = @($rows | Where-Object { $_.updated -gt 0 } | Sort-Object updated -Descending | Select-Object -First 8 | ForEach-Object {
    [ordered]@{ title = $_.title; minutes = $_.minutes; progress = $_.progress; updated = $_.updated }
})

$catAgg = @{}
foreach ($b in $raw.books) {
    $c = [string]$b.category
    if (-not $c) { $c = '未分类' }
    if (-not $catAgg.ContainsKey($c)) { $catAgg[$c] = @{ count = 0; minutes = 0; finished = 0 } }
    $catAgg[$c].count++
    $id = [string]$b.bookId
    $catAgg[$c].minutes += (Get-Min $id)
    if ([int]$b.finishReading -eq 1) { $catAgg[$c].finished++ }
}
$cats = @($catAgg.GetEnumerator() | Sort-Object { $_.Value.count } -Descending | Select-Object -First 14 | ForEach-Object {
    [ordered]@{
        name     = $_.Key
        count    = $_.Value.count
        minutes  = [math]::Round($_.Value.minutes, 0)
        finished = $_.Value.finished
    }
})

$syncedAt = ''
try { if ($raw.syncedAt) { $syncedAt = [string]$raw.syncedAt } } catch { }
$ageMinutes = -1
try {
    if ($syncedAt) {
        $ageMinutes = [int]((Get-Date) - ([DateTimeOffset]::Parse($syncedAt).LocalDateTime)).TotalMinutes
    }
} catch { }

$out = [ordered]@{
    generatedAt   = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    # generatedAt 是“这次重算的时间”，sourceSyncedAt 才是“数据是什么时候抓的”
    sourceSyncedAt = $syncedAt
    dataAgeMinutes = $ageMinutes
    totals = [ordered]@{
        books        = @($raw.books).Count
        started      = $started
        finished     = $finished
        unread       = $unread
        minutes      = [math]::Round($totalMinutes, 0)
        hours        = [math]::Round($totalMinutes / 60, 1)
        marks        = $marksTotal
        marksBooks   = $marksBooks
        avgMinutes   = if ($started -gt 0) { [math]::Round($totalMinutes / $started, 0) } else { 0 }
        finishRate   = if (@($raw.books).Count -gt 0) { [math]::Round($finished * 100.0 / @($raw.books).Count, 1) } else { 0 }
    }
    top    = $top
    recent = $recent
    categories = $cats
}

$jsonPath = Join-Path $Library 'stats.json'
[IO.File]::WriteAllText($jsonPath, ($out | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
"stats.json -> $jsonPath"
"books=$($out.totals.books) started=$started finished=$finished hours=$($out.totals.hours) marks=$marksTotal"
