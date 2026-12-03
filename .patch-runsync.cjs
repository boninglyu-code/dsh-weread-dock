const fs = require('fs');
const P = 'D:/02.兴趣爱好/09.微信读书侧栏/runtime/weread-dock.ps1';
let t = fs.readFileSync(P, 'utf8');
if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
let s = t.replace(/\r\n/g, '\n');

const a = `        $out = & (Get-PsExe) -NoProfile -ExecutionPolicy Bypass -File $sync -DataHome $DataHome -Port $DebugPort 2>&1
        $out | Add-Content -Path $logFile -Encoding UTF8
        Write-Log 'sync: fetch done'
        if (Test-Path $stats) {
            & (Get-PsExe) -NoProfile -ExecutionPolicy Bypass -File $stats -DataHome $DataHome 2>&1 | Add-Content -Path $logFile -Encoding UTF8
        }
        Write-Log 'sync: stats done'
        $message = '同步完成'`;
const b = `        $out = & (Get-PsExe) -NoProfile -ExecutionPolicy Bypass -File $sync -DataHome $DataHome -Port $DebugPort 2>&1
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
        $message = '同步完成'`;

if (s.indexOf(a) < 0) { console.log('MISS main block'); process.exit(1); }
s = s.replace(a, b);
fs.writeFileSync(P, '\uFEFF' + s.replace(/\n/g, '\r\n'), 'utf8');
console.log('ok');
