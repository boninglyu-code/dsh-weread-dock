const fs = require('fs');
const file = 'runtime/weread-dock.ps1';
let t = fs.readFileSync(file, 'utf8');
const EOL = '\r\n';
const js = fs.readFileSync('.reader-bar.js', 'utf8').replace(/\r?\n/g, EOL);

const startMark = "        $src = @'" + EOL;
const endMark = EOL + "'@" + EOL;
const i = t.indexOf(startMark);
if (i < 0) { console.log('MISS start'); process.exit(1); }
const j = t.indexOf(endMark, i + startMark.length);
if (j < 0) { console.log('MISS end'); process.exit(1); }
const before = t.slice(i, j + endMark.length);
t = t.slice(0, i) + startMark + js + endMark + t.slice(j + endMark.length);
fs.writeFileSync(file, '\ufeff' + t.replace(/^\ufeff/, ''), 'utf8');
console.log('js block replaced, old length ' + before.length + ', new ' + (startMark.length + js.length + endMark.length));
