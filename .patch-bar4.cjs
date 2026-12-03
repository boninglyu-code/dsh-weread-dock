const fs = require('fs');
const P = 'D:/02.兴趣爱好/09.微信读书侧栏/runtime/weread-dock.ps1';
const J = 'D:/02.兴趣爱好/09.微信读书侧栏/.reader-bar4.js';
let t = fs.readFileSync(P, 'utf8');
if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
let s = t.replace(/\r\n/g, '\n');
const js = fs.readFileSync(J, 'utf8').replace(/\r\n/g, '\n').trim();

const start = s.indexOf("        $src = @'");
if (start < 0) { console.log('MISS start'); process.exit(1); }
const afterStart = s.indexOf('\n', start) + 1;
const endMarker = s.indexOf("\n'@", afterStart);
if (endMarker < 0) { console.log('MISS end'); process.exit(1); }

const body = js.split('\n').map(l => '        ' + l + '\n').join('');
s = s.slice(0, afterStart) + body + s.slice(endMarker + 1);

// 变量名同步
s = s.split('__wrBar3').join('__wrBar4');
fs.writeFileSync(P, '\uFEFF' + s.replace(/\n/g, '\r\n'), 'utf8');
console.log('js replaced, len=' + js.length);
