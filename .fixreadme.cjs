const fs = require('fs');
let r = fs.readFileSync('README.md', 'utf8');
const lines = r.split('\n');
let n = 0;
for (let i = 0; i < lines.length; i++) {
  if (lines[i].includes('09.微信读书侧栏')) {
    lines[i] = lines[i].split('D:\\02.兴趣爱好\\09.微信读书侧栏').join('<这个目录的完整路径>');
    n++;
  }
}
fs.writeFileSync('README.md', lines.join('\n'), 'utf8');
console.log('path lines fixed: ' + n);
console.log(lines.filter(l => l.includes('完整路径')).join('\n'));
