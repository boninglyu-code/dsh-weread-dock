const fs = require('fs');
const file = 'runtime/weread-dock.ps1';
let t = fs.readFileSync(file, 'utf8');
const EOL = '\r\n';
const before = t;

// 1) watch 循环不再判断可见性，始终巡检（新开的标签页也能补上）
const oldWatch = [
  '            $h = Get-PanelWindow',
  '            if ($h -ne [IntPtr]::Zero -and [WDock]::IsWindowVisible($h)) { [void](Install-ReaderButton) }'
].join(EOL);
const newWatch = '            [void](Install-ReaderButton)';
if (t.includes(oldWatch)) { t = t.replace(oldWatch, newWatch); console.log('watch loosened'); }

// 2) 新增 /readerbar 路由，方便手动补一次
const anchor = "        elseif ($path -match '^/highlights') {";
const route = [
  "        elseif ($path -match '^/readerbar') {",
  '            $ok = Install-ReaderButton',
  '            Send-Response $stream "HTTP/1.1 200 OK`r`n$cors`r`nContent-Type: application/json`r`nConnection: close`r`n`r`n" (ConvertTo-Json @{ ok = $ok })',
  '        }'
].join(EOL) + EOL;
if (t.includes(anchor) && !t.includes("'^/readerbar'")) {
  t = t.replace(anchor, route + anchor);
  console.log('route added');
}

if (t !== before) {
  fs.writeFileSync(file, '\ufeff' + t.replace(/^\ufeff/, ''), 'utf8');
  console.log('written');
} else { console.log('NO CHANGE'); }
