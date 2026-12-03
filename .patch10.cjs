const fs = require('fs');
const file = 'runtime/weread-dock.ps1';
let t = fs.readFileSync(file, 'utf8');
const before = t;
const EOL = '\r\n';

// 工具条样式微调：更明显、位置避开底部翻页栏
const pairs = [
  ["bar.style.cssText = 'position:fixed;right:8px;bottom:86px;z-index:2147483646;display:flex;flex-direction:column;gap:6px;' +",
   "bar.style.cssText = 'position:fixed;right:10px;bottom:118px;z-index:2147483646;display:flex;flex-direction:column;gap:8px;' +"],
  ["'color:#fff;background:rgba(47,107,240,.86);box-shadow:0 4px 14px rgba(0,0,0,.18);cursor:pointer;' +",
   "'color:#fff;background:rgba(47,107,240,.92);box-shadow:0 6px 18px rgba(0,0,0,.24);cursor:pointer;border:1px solid rgba(255,255,255,.28);' +"],
  ["'opacity:.78;transition:opacity .2s ease;';",
   "'opacity:.86;transition:opacity .2s ease, transform .2s ease;font-weight:500;';"],
  ["b.style.cssText = 'all:unset;box-sizing:border-box;width:46px;text-align:center;padding:5px 0;border-radius:12px;' +",
   "b.style.cssText = 'all:unset;box-sizing:border-box;width:50px;text-align:center;padding:6px 0;border-radius:13px;' +"]
];
for (const [a, b] of pairs) {
  if (t.includes(a)) { t = t.replace(a, b); } else { console.log('MISS: ' + a.slice(0, 40)); }
}
if (t !== before) {
  fs.writeFileSync(file, '\ufeff' + t.replace(/^\ufeff/, ''), 'utf8');
  console.log('styles updated');
} else console.log('unchanged');
