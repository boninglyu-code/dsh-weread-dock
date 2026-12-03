const fs = require('fs');
const P = 'D:/02.兴趣爱好/09.微信读书侧栏/runtime/weread-dock.ps1';
let t = fs.readFileSync(P, 'utf8');
if (t.charCodeAt(0) === 0xFEFF) t = t.slice(1);
let s = t.replace(/\r\n/g, '\n');
const re = /(function ensure\(\) \{\n(\s*)if \(!document\.body\) \{ return; \}\n\s*ensureStyle\(\);\n)(\s*)(if \(!document\.getElementById\('wr-bar'\)\) \{)/;
const m = s.match(re);
if (!m) { console.log('MISS'); process.exit(1); }
const pad = m[2];
const upgrade = [
  pad + '// 老版本只注入了一个「书架」按钮，这里就地升级成新版',
  pad + 'var oldBar = document.getElementById(\'wr-bar\');',
  pad + 'if (oldBar && !oldBar.querySelector(\'[data-a="cat"]\')) {',
  pad + '  [\'wr-bar\', \'wr-scrim\', \'wr-cat\', \'wr-toast\'].forEach(function (id) {',
  pad + '    var n = document.getElementById(id);',
  pad + '    if (n && n.parentNode) { n.parentNode.removeChild(n); }',
  pad + '  });',
  pad + '}',
  ''
].join('\n');
s = s.replace(re, m[1] + upgrade + m[3] + m[4]);
fs.writeFileSync(P, '\uFEFF' + s.replace(/\n/g, '\r\n'), 'utf8');
console.log('ok, pad=' + JSON.stringify(pad));
