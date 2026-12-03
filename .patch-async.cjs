const fs = require('fs');
const P = 'D:/02.兴趣爱好/09.微信读书侧栏/runtime/weread-dock.ps1';
let t = fs.readFileSync(P, 'utf8');
if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
let s = t.replace(/\r\n/g, '\n');
const before = (s.match(/\[void\]\(Install-ReaderButton\)/g) || []).length;
// 同步注入会卡住控制接口（单线程 accept），交给 6 秒巡检后台做
s = s.split('[void](Install-ReaderButton)').join('# 注入交给后台巡检，控制接口不等它');
fs.writeFileSync(P, '\uFEFF' + s.replace(/\n/g, '\r\n'), 'utf8');
console.log('replaced ' + before + ' synchronous injection calls');
