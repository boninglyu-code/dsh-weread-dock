const fs = require('fs');
const file = 'runtime/weread-dock.ps1';
let t = fs.readFileSync(file, 'utf8');
const before = t;
const EOL = '\r\n';

const fn = [
  'function Start-ReaderWatch {',
  '    try {',
  "        $pidFile = Join-Path $DataHome 'watch.pid'",
  '        if (Test-Path $pidFile) {',
  '            $old = ([IO.File]::ReadAllText($pidFile)).Trim()',
  '            if ($old -and (Get-Process -Id $old -ErrorAction SilentlyContinue)) { return }',
  '        }',
  '        $ps = Get-PsExe',
  "        $line = '\"{0}\" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"{1}\" -ReaderWatch -ProfileDir \"{2}\" -DataHome \"{3}\" -ControlPort {4} -DebugPort {5}' -f $ps, $PSCommandPath, $ProfileDir, $DataHome, $ControlPort, $DebugPort",
  '        $p = Start-Process -FilePath $ps -ArgumentList $line -WindowStyle Hidden -PassThru',
  '        [IO.File]::WriteAllText($pidFile, [string]$p.Id)',
  '        Write-Log "reader watch started: $($p.Id)"',
  '    } catch { Write-Log "reader watch failed: $($_.Exception.Message)" }',
  '}',
  '',
  ''
].join(EOL);

if (!t.includes('function Start-ReaderWatch {')) {
  t = t.replace('function Install-ReaderButton {', fn + 'function Install-ReaderButton {');
  console.log('fn added');
}

const anchor = "        Write-Log \"control server listening on 127.0.0.1:$ControlPort (home=$DataHome)\"";
if (t.includes(anchor) && !t.includes('Start-ReaderWatch\r\n        ')) {
  t = t.replace(anchor, anchor + EOL + '        Start-ReaderWatch');
  console.log('call added');
}

if (t !== before) {
  fs.writeFileSync(file, '\ufeff' + t.replace(/^\ufeff/, ''), 'utf8');
  console.log('written');
}
