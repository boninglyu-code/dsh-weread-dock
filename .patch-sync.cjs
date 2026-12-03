const fs = require('fs');
const P = 'D:/02.兴趣爱好/09.微信读书侧栏/runtime/weread-sync.ps1';
let t = fs.readFileSync(P, 'utf8');
const hadBom = t.charCodeAt(0) === 0xFEFF;
if (hadBom) t = t.slice(1);
const crlf = t.includes('\r\n');
let s = t.replace(/\r\n/g, '\n');

function rep(a, b, label) {
  if (s.indexOf(a) < 0) { console.log('MISS: ' + label); return false; }
  s = s.split(a).join(b);
  console.log('ok: ' + label);
  return true;
}

// 1) shelf JS 带上 errCode
rep(`    books: (j.books||[]).map(b => ({bookId:b.bookId,`, `    errCode: j.errCode || 0,
    books: (j.books||[]).map(b => ({bookId:b.bookId,`, 'shelf errCode field');

// 2) shelf 失败/为空时不动旧数据
rep(`$shelfRaw = Invoke-PageJs -ws $ws -js $jsShelf
$shelf = $shelfRaw | ConvertFrom-Json
Write-Log "shelf: $($shelf.books.Count) books, $($shelf.progress.Count) progress records"`,
`$shelfRaw = Invoke-PageJs -ws $ws -js $jsShelf
$shelf = $shelfRaw | ConvertFrom-Json
if ($shelf.errCode -and $shelf.errCode -ne 0) {
    Write-Log "shelf failed: errCode=$($shelf.errCode) (登录过期或接口拒绝); 保留旧数据不动"
    exit 3
}
if (-not $shelf.books -or $shelf.books.Count -eq 0) {
    Write-Log 'shelf returned 0 books; 保留旧数据不动'
    exit 3
}
Write-Log "shelf: $($shelf.books.Count) books, $($shelf.progress.Count) progress records"`, 'shelf guard');

// 3) bookmarklist 检查 errCode
rep(`        const j = await r.json();
        const ch = {};`, `        const j = await r.json();
        if (j.errCode) { out.push({id: id, marks: [], err: j.errCode}); continue; }
        const ch = {};`, 'bookmark errCode');

// 4) 批失败计数
rep(`    } catch {
        Write-Log "batch $i failed: $_"
    }`, `    } catch {
        $failedBatches++
        Write-Log "batch $i failed: $_"
    }`, 'batch failure counter');
rep(`$allMarks = @{}
$done = 0`, `$allMarks = @{}
$failedBatches = 0
$erroredBooks = 0
$done = 0`, 'init counters');
rep(`            $allMarks[[string]$item.id] = @($item.marks)
            if ($item.marks.Count -gt 0) { $withMarks++ }`,
`            $allMarks[[string]$item.id] = @($item.marks)
            if ($item.err) { $erroredBooks++ }
            if ($item.marks.Count -gt 0) { $withMarks++ }`, 'count errored books');

// 5) 写盘前守卫：任何失败批次、或划线数量断崖式下跌，都不落盘
rep(`# ---------- write markdown ----------`,
`# ---------- 安全守卫：失败就不覆盖旧数据 ----------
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

# ---------- write markdown ----------`, 'write guard');

// 6) 原子写入 raw + 保留上一份
rep(`$rawJson = @{ syncedAt = $now.ToString('o'); books = $books; progress = $shelf.progress; marks = $allMarks } |
    ConvertTo-Json -Depth 8 -Compress
[IO.File]::WriteAllText($rawFile, $rawJson, (New-Object Text.UTF8Encoding($false)))`,
`$rawJson = @{ syncedAt = $now.ToString('o'); books = $books; progress = $shelf.progress; marks = $allMarks } |
    ConvertTo-Json -Depth 8 -Compress
$tmpFile = "$rawFile.tmp"
[IO.File]::WriteAllText($tmpFile, $rawJson, (New-Object Text.UTF8Encoding($false)))
try { if (Test-Path $rawFile) { Copy-Item $rawFile "$rawFile.bak" -Force } } catch { }
Move-Item -Path $tmpFile -Destination $rawFile -Force`, 'atomic raw write');

// 7) stats.json 记录数据时间
rep(`Write-Log "done: $($indexRows.Count) books with notes, $totalMarks marks -> $libDir"`,
`Write-Log "done: $($indexRows.Count) books with notes, $totalMarks marks -> $libDir"
exit 0`, 'done exit code');

if (crlf) s = s.replace(/\n/g, '\r\n');
fs.writeFileSync(P, '\uFEFF' + s, 'utf8');
console.log('written, crlf=' + crlf);
