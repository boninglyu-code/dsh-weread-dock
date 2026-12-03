const fs = require('fs');
const P = 'D:/02.兴趣爱好/09.微信读书侧栏/runtime/weread-stats.ps1';
let t = fs.readFileSync(P, 'utf8');
if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
let s = t.replace(/\r\n/g, '\n');
const a = `$out = [ordered]@{
    generatedAt   = (Get-Date).ToString('yyyy-MM-dd HH:mm')`;
const b = `$syncedAt = ''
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
    dataAgeMinutes = $ageMinutes`;
if (s.indexOf(a) < 0) { console.log('MISS'); process.exit(1); }
s = s.replace(a, b);
fs.writeFileSync(P, '\uFEFF' + s.replace(/\n/g, '\r\n'), 'utf8');
console.log('ok');
