# weread-sync.ps1 -- sync WeChat Reading shelf, progress and highlights to Markdown
# Requires the dock panel (or any Edge on the agent profile) running with the debug port.
param(
    [int]$BatchSize = 20,
    [int]$ThrottleMs = 120,
    [int]$Port = 9222,
    [string]$DataHome = '',
    [switch]$OnlyStarted
)

$ErrorActionPreference = 'Continue'
$here     = $PSScriptRoot
if (-not $here) { $here = Split-Path -Parent $MyInvocation.MyCommand.Path }
if ($DataHome) { $dataHome = [IO.Path]::GetFullPath($DataHome) }
elseif ($env:WEREAD_DOCK_HOME) { $dataHome = [IO.Path]::GetFullPath($env:WEREAD_DOCK_HOME) }
elseif (Test-Path (Join-Path $here 'library')) { $dataHome = $here }
elseif (Test-Path (Join-Path $env:LOCALAPPDATA 'weread-dock\profile')) { $dataHome = Join-Path $env:LOCALAPPDATA 'weread-dock' }
else { $dataHome = Join-Path $env:LOCALAPPDATA 'dsh-weread' }
$root     = $dataHome
$libDir   = Join-Path $dataHome 'library'
$noteDir  = Join-Path $libDir 'notes'
$rawFile  = Join-Path $libDir 'raw.json'
$logFile  = Join-Path $dataHome 'weread-sync.log'
$dockScript = Join-Path $here 'weread-dock.ps1'
New-Item -ItemType Directory -Force -Path $libDir, $noteDir | Out-Null

function Write-Log([string]$m) {
    $line = "{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m
    Write-Host $line
    try { Add-Content -Path $logFile -Value $line -Encoding utf8 } catch {}
}

# ---------- CDP helpers ----------
try { Add-Type -AssemblyName System.Net.WebSockets -ErrorAction Stop } catch { }

function Invoke-Cdp {
    param([string]$WsUrl, [string]$Method, [hashtable]$Params = @{}, [int]$TimeoutSec = 120)
    $ws = [System.Net.WebSockets.ClientWebSocket]::new()
    $cts = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($TimeoutSec))
    $null = $ws.ConnectAsync([Uri]$WsUrl, $cts.Token).GetAwaiter().GetResult()
    $payload = @{ id = 1; method = $Method; params = $Params } | ConvertTo-Json -Depth 20 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
    $null = $ws.SendAsync([ArraySegment[byte]]::new($bytes), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $cts.Token).GetAwaiter().GetResult()
    $buf = New-Object byte[] 33554432
    $sb = [System.Text.StringBuilder]::new()
    while ($true) {
        $r = $ws.ReceiveAsync([ArraySegment[byte]]::new($buf), $cts.Token).GetAwaiter().GetResult()
        if ($r.Count -gt 0) { [void]$sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $r.Count)) }
        if ($r.EndOfMessage) { break }
    }
    $ws.Dispose()
    $sb.ToString() | ConvertFrom-Json
}

function Get-WereadTarget {
    $list = (Invoke-WebRequest "http://127.0.0.1:$Port/json/list" -UseBasicParsing -TimeoutSec 5).Content | ConvertFrom-Json
    $list | Where-Object { $_.url -like '*weread.qq.com*' -and $_.type -eq 'page' } | Select-Object -First 1
}

function Invoke-PageJs([string]$ws, [string]$js, [int]$timeout = 120) {
    $r = Invoke-Cdp -WsUrl $ws -Method 'Runtime.evaluate' -Params @{ expression = $js; awaitPromise = $true; returnByValue = $true } -TimeoutSec $timeout
    if ($r.result.exceptionDetails) { throw "JS error: $($r.result.exceptionDetails.text)" }
    return $r.result.result.value
}

# ---------- start ----------
$target = Get-WereadTarget
if (-not $target) {
    Write-Log "no weread tab found; starting panel"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dockScript -Dock -DataHome $dataHome
    Start-Sleep -Seconds 6
    $target = Get-WereadTarget
}
if (-not $target) { Write-Log "ERROR: cannot find a weread.qq.com page on port $Port"; exit 1 }
$ws = $target.webSocketDebuggerUrl
Write-Log "target: $($target.title)"
# make sure we are on a weread page (any page on the origin shares cookies)
$jsShelf = @'
(async () => {
  const r = await fetch('/web/shelf/sync?synckey=0&teenmode=0&album=1', {credentials:'include'});
  const j = await r.json();
  return JSON.stringify({
    errCode: j.errCode || 0,
    books: (j.books||[]).map(b => ({bookId:b.bookId, title:b.title, author:b.author, cover:b.cover, category:b.category,
      finishReading:b.finishReading, readUpdateTime:b.readUpdateTime, updateTime:b.updateTime, paid:b.paid, price:b.price})),
    progress: (j.bookProgress||[]).map(p => ({bookId:p.bookId, progress:p.progress, readingTime:p.readingTime, updateTime:p.updateTime, chapterUid:p.chapterUid, chapterIdx:p.chapterIdx}))
  });
})()
'@
$shelfRaw = Invoke-PageJs -ws $ws -js $jsShelf
$shelf = $shelfRaw | ConvertFrom-Json
if ($shelf.errCode -and $shelf.errCode -ne 0) {
    Write-Log "shelf failed: errCode=$($shelf.errCode) (登录过期或接口拒绝); 保留旧数据不动"
    exit 3
}
if (-not $shelf.books -or $shelf.books.Count -eq 0) {
    Write-Log 'shelf returned 0 books; 保留旧数据不动'
    exit 3
}
Write-Log "shelf: $($shelf.books.Count) books, $($shelf.progress.Count) progress records"

$progMap = @{}
foreach ($p in $shelf.progress) { $progMap[[string]$p.bookId] = $p }

$books = $shelf.books
if ($OnlyStarted) { $books = $books | Where-Object { $_.readUpdateTime -gt 0 } }
$books = @($books | Sort-Object -Property readUpdateTime -Descending)
Write-Log "fetching highlights for $($books.Count) books"

$allMarks = @{}
$failedBatches = 0
$erroredBooks = 0
$done = 0
$withMarks = 0

for ($i = 0; $i -lt $books.Count; $i += $BatchSize) {
    $chunk = $books[$i..([Math]::Min($i + $BatchSize - 1, $books.Count - 1))]
    $ids = ($chunk | ForEach-Object { $_.bookId }) -join ','
    $js = @"
(async () => {
  const ids = '$ids'.split(',');
  const out = [];
  for (const id of ids) {
    try {
      const r = await fetch('/web/book/bookmarklist?bookId=' + id + '&syncKey=0', {credentials:'include', referrer:'https://weread.qq.com/web/reader/'});
      if (r.status === 200) {
        const j = await r.json();
        if (j.errCode) { out.push({id: id, marks: [], err: j.errCode}); continue; }
        const ch = {};
        for (const c of (j.chapters || [])) { ch[c.chapterUid] = c.title; }
        out.push({id: id, marks: (j.updated||[]).map(u => ({
          text: u.markText || u.content || '',
          chapter: ch[u.chapterUid] || u.chapterName || '',
          chapterIdx: u.chapterIdx || 0,
          type: u.type || 0,
          time: u.createTime || 0,
          range: u.range || ''
        })).filter(m => m.text)});
      } else { out.push({id:id, marks: [], err: r.status}); }
    } catch(e) { out.push({id:id, marks:[], err:String(e)}); }
    await new Promise(res => setTimeout(res, $ThrottleMs));
  }
  return JSON.stringify(out);
})()
"@
    try {
        $res = Invoke-PageJs -ws $ws -js $js -timeout 180
        foreach ($item in ($res | ConvertFrom-Json)) {
            $allMarks[[string]$item.id] = @($item.marks)
            if ($item.err) { $erroredBooks++ }
            if ($item.marks.Count -gt 0) { $withMarks++ }
        }
    } catch {
        $failedBatches++
        Write-Log "batch $i failed: $_"
    }
    $done += $chunk.Count
    Write-Log "progress $done/$($books.Count) books with marks=$withMarks"
}

# ---------- 安全守卫：失败就不覆盖旧数据 ----------
if ($failedBatches -gt 0 -or $erroredBooks -gt 0) {
    Write-Log "abort: $failedBatches 批失败 / $erroredBooks 本读书划线失败；保留旧 raw.json"
    exit 4
}
$newTotal = 0
foreach ($k in $allMarks.Keys) { $newTotal += @($allMarks[$k]).Count }
$oldTotal = 0
try {
    if (Test-Path $rawFile) {
        $oldRaw = [IO.File]::ReadAllText($rawFile, [Text.Encoding]::UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
        if ($oldRaw.marks) {
            foreach ($p in $oldRaw.marks.PSObject.Properties) { $oldTotal += @($p.Value).Count }
        }
    }
} catch { }
Write-Log "marks: new=$newTotal old=$oldTotal"
if ($oldTotal -gt 100 -and $newTotal -lt [int]($oldTotal * 0.6)) {
    Write-Log "abort: 划线从 $oldTotal 掉到 $newTotal，疑似接口异常；保留旧 raw.json"
    exit 4
}

# ---------- write markdown ----------
function ConvertTo-SafeName([string]$name) {
    $s = $name -replace '[\\/:*?"<>|\r\n\t]', '_'
    $s = $s.Trim()
    if ($s.Length -gt 80) { $s = $s.Substring(0, 80) }
    if (-not $s) { $s = 'untitled' }
    return $s
}

function Format-Duration([int]$sec) {
    if (-not $sec -or $sec -le 0) { return '-' }
    $h = [math]::Floor($sec / 3600); $m = [math]::Floor(($sec % 3600) / 60)
    if ($h -gt 0) { return "$h 小时 $m 分" } else { return "$m 分钟" }
}

$now = Get-Date
$statsRows = @()
$indexRows = @()
$totalMarks = 0

foreach ($b in $books) {
    $id = [string]$b.bookId
    $marks = @($allMarks[$id])
    $prog = $progMap[$id]
    $pct = if ($prog) { $prog.progress } else { 0 }
    $rt  = if ($prog) { $prog.readingTime } else { 0 }

    $statsRows += [pscustomobject]@{
        Title = $b.title; Author = $b.author; Progress = $pct; ReadingTime = $rt
        Marks = $marks.Count; Finished = ($b.finishReading -eq 1)
        LastRead = if ($b.readUpdateTime -gt 0) { [DateTimeOffset]::FromUnixTimeSeconds($b.readUpdateTime).LocalDateTime.ToString('yyyy-MM-dd') } else { '-' }
    }

    if ($marks.Count -eq 0) { continue }
    $totalMarks += $marks.Count

    $file = (ConvertTo-SafeName $b.title) + '.md'
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# $($b.title)")
    $lines.Add('')
    $lines.Add("- 作者：$($b.author)")
    $lines.Add("- 进度：$pct%$(if ($b.finishReading -eq 1) { '（已读完）' })")
    $lines.Add("- 阅读时长：$(Format-Duration $rt)")
    $lines.Add("- 划线/想法：$($marks.Count) 条")
    $lines.Add("- 同步时间：$($now.ToString('yyyy-MM-dd HH:mm'))")
    $lines.Add('')

    $byChapter = $marks | Group-Object -Property chapter | Sort-Object { ($_.Group | Measure-Object -Property chapterIdx -Minimum).Minimum }
    foreach ($g in $byChapter) {
        $chName = if ($g.Name) { $g.Name } else { '（未分章）' }
        $lines.Add("## $chName")
        $lines.Add('')
        foreach ($m in ($g.Group | Sort-Object -Property time)) {
            $t = $m.text -replace "`r", ''
            if ($m.type -eq 2) { $lines.Add("- 💭 $t") } else { $lines.Add("> $t") ; $lines.Add('') }
        }
        if ($g.Group[0].type -ne 2) { }
        $lines.Add('')
    }
    Set-Content -Path (Join-Path $noteDir $file) -Value $lines -Encoding utf8

    $indexRows += [pscustomobject]@{
        Title = $b.title; Author = $b.author; Marks = $marks.Count; File = "notes/$file"
        Progress = $pct; ReadingTime = $rt
    }
}

# shelf index
$idx = New-Object System.Collections.Generic.List[string]
$idx.Add('# 微信读书书架')
$idx.Add('')
$idx.Add("> 同步时间：$($now.ToString('yyyy-MM-dd HH:mm'))　共 $($books.Count) 本，其中 $($indexRows.Count) 本有划线笔记，共 $totalMarks 条")
$idx.Add('')
$idx.Add('| 书名 | 作者 | 进度 | 阅读时长 | 笔记 | 最近阅读 |')
$idx.Add('|---|---|---|---|---|---|')
foreach ($r in ($statsRows | Sort-Object -Property ReadingTime -Descending)) {
    $markCell = if ($r.Marks -gt 0) { "[[$(ConvertTo-SafeName $r.Title)]] $($r.Marks) 条" } else { '' }
    $idx.Add("| $($r.Title) | $($r.Author) | $($r.Progress)% | $(Format-Duration $r.ReadingTime) | $markCell | $($r.LastRead) |")
}
Set-Content -Path (Join-Path $libDir 'shelf.md') -Value $idx -Encoding utf8

# stats
$totalRt = ($statsRows | Measure-Object -Property ReadingTime -Sum).Sum
$finished = @($statsRows | Where-Object { $_.Finished }).Count
$top10 = $statsRows | Sort-Object -Property ReadingTime -Descending | Select-Object -First 10
$st = New-Object System.Collections.Generic.List[string]
$st.Add('# 阅读统计')
$st.Add('')
$st.Add("- 统计时间：$($now.ToString('yyyy-MM-dd HH:mm'))")
$st.Add("- 书架藏书：$($books.Count) 本")
$st.Add("- 已读完：$finished 本")
$st.Add("- 累计阅读时长：$([math]::Round($totalRt/3600,1)) 小时")
$st.Add("- 划线笔记：$totalMarks 条（$($indexRows.Count) 本书）")
$st.Add('')
$st.Add('## 阅读时长 Top 10')
$st.Add('')
$st.Add('| 书名 | 阅读时长 | 进度 |')
$st.Add('|---|---|---|')
foreach ($r in $top10) { $st.Add("| $($r.Title) | $(Format-Duration $r.ReadingTime) | $($r.Progress)% |") }
Set-Content -Path (Join-Path $libDir 'stats.md') -Value $st -Encoding utf8

# raw json
$rawJson = @{ syncedAt = $now.ToString('o'); books = $books; progress = $shelf.progress; marks = $allMarks } |
    ConvertTo-Json -Depth 8 -Compress
$tmpFile = "$rawFile.tmp"
[IO.File]::WriteAllText($tmpFile, $rawJson, (New-Object Text.UTF8Encoding($false)))
try { if (Test-Path $rawFile) { Copy-Item $rawFile "$rawFile.bak" -Force } } catch { }
Move-Item -Path $tmpFile -Destination $rawFile -Force

Write-Log "done: $($indexRows.Count) books with notes, $totalMarks marks -> $libDir"
exit 0
