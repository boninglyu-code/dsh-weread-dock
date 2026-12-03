const fs = require('fs');
const P = 'D:/02.兴趣爱好/09.微信读书侧栏/runtime/weread-dock.ps1';
let t = fs.readFileSync(P, 'utf8');
if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
let s = t.replace(/\r\n/g, '\n');
const re = /(if \(window\.__wrBar4\) \{ return 'already'; \}\n\s*window\.__wrBar4 = true;\n)/;
const m = s.match(re);
if (!m) { console.log('MISS'); process.exit(1); }
const pad = m[0].match(/\n(\s*)/)[1];
const insert = [
  pad + '// 老版本的半成品工具条：先拆掉再按新版重建（否则改版后永远停在旧 DOM）',
  pad + 'try {',
  pad + '  var _ob = document.getElementById(\'wr-bar\');',
  pad + '  if (_ob && !_ob.querySelector(\'[data-a="cat"]\')) {',
  pad + '    [\'wr-bar\', \'wr-scrim\', \'wr-cat\', \'wr-toast\'].forEach(function (id) {',
  pad + '      var n = document.getElementById(id);',
  pad + '      if (n && n.parentNode) { n.parentNode.removeChild(n); }',
  pad + '    });',
  pad + '    window.__wrBar4 = false;',
  pad + '  }',
  pad + '} catch (e) { }',
  ''
].join('\n');
s = s.replace(re, m[1] + insert + m[2] + m[3] + "window.__wrBar4 = true;\n");
fs.writeFileSync(P, '\uFEFF' + s.replace(/\n/g, '\r\n'), 'utf8');
console.log('ok');
