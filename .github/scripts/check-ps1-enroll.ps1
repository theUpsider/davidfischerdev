#requires -Version 5.1
# End-to-end enrollment run of public/augustus.ps1 and public/rupert.ps1 against a FAKE openclaw
# that is shaped like an npm global install (openclaw.ps1 + openclaw.cmd in front of node) and
# writes to stderr like the real CLI. No gateway, no real join code, nothing is installed.
# Needs an elevated Windows host (the scripts require it); windows-latest runners are.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$hostExe = (Get-Process -Id $PID).Path
$work = Join-Path $env:TEMP ('ps1-enroll-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$shim = Join-Path $work 'bin'
New-Item -ItemType Directory -Path $shim -Force | Out-Null

$code = 'FAKEjoinCODE9x7'
$joinUrl = "https://example.invalid/j/$code"
$fakeToken = 'tok-FAKE-123'
$opaque = 'Zm9vYmFyYmF6cXV4MDEyMzQ1Njc4OWFiY2RlZg'

Set-Content -LiteralPath (Join-Path $shim 'fake-openclaw.js') -Encoding ASCII -Value @'
const fs = require('fs');
const path = require('path');
const args = process.argv.slice(2);
const dir = process.env.FAKE_OC_DIR;
const scenario = process.env.FAKE_OC_SCENARIO;
fs.appendFileSync(path.join(dir, 'calls.log'), args.join(' ') + '\n');
const out = (s) => fs.writeSync(1, s + '\n');
const err = (s) => fs.writeSync(2, s + '\n');
const cmd = args.slice(0, 2).join(' ');
const connected = path.join(dir, 'connected');
// 'fresh-identity-noise' behaves like the real CLI on a fresh box: only identity uses stderr.
if (scenario !== 'fresh-identity-noise') err('[openclaw] fake notice on stderr: ' + cmd);
if (cmd === 'node identity') {
  if (scenario === 'present') { out(JSON.stringify({ ok: true, deviceId: 'fake-device' })); process.exit(0); }
  if (scenario === 'broken-identity') { err('identity store exploded'); out('not json'); process.exit(1); }
  err('no node device identity found (start the node host once)');
  out(JSON.stringify({ ok: false, error: { type: 'cli_error', message: 'no node device identity found' } }, null, 2));
  process.exit(1);
}
if (cmd === 'node status') {
  if (!args.includes('--json')) { out('Service: fake'); process.exit(0); }
  const up = fs.existsSync(connected);
  let status = up ? 'running' : 'stopped';
  const host = scenario === 'wrong-host' ? 'other.invalid' : 'example.invalid';
  if (up) {
    const counter = path.join(dir, 'status-reads');
    fs.appendFileSync(counter, 'x');
    const reads = fs.readFileSync(counter, 'utf8').length;
    if (scenario === 'slow' && reads <= 3) status = 'unknown';
    if (scenario === 'never' || scenario === 'wrong-host') status = 'stopped';
    if (scenario === 'unreadable') { err('status exploded'); process.exit(1); }
  }
  const port = scenario === 'wrong-port' ? '8443' : '443';
  const tls = scenario === 'wrong-tls' ? '--no-tls' : '--tls';
  const programArguments = scenario === 'partial-args'
    ? ['node', 'run', '--port', port, tls]
    : ['node', 'run', '--host', host, '--port', port, tls];
  out(JSON.stringify({ service: {
    loaded: up,
    command: up ? { programArguments } : null,
    runtime: { status: status, missingUnit: !up },
  } }, null, 2));
  process.exit(0);
}
if (cmd === 'node install') { fs.writeFileSync(connected, '1'); process.exit(0); }
if (args[0] === 'connect') {
  const target = fs.readFileSync(args[args.indexOf('--target-file') + 1], 'utf8');
  if (scenario === 'connect-fail') {
    out('Connecting to ' + target);
    err('join failed for code ' + target.split('/j/')[1].toUpperCase());
    err('retry with token=' + process.env.FAKE_OC_TOKEN + ' session ' + process.env.FAKE_OC_OPAQUE);
    out('alternative oc-pair://' + process.env.FAKE_OC_OPAQUE);
    err('Reason: join code expired (fake)');
    process.exit(3);
  }
  err('npm warn style line during connect');
  err('second stderr line during connect');
  out('gateway connected: wss://example.invalid:443');
  err('node-host: advertised commands: codex.exec-server.stdio.v1, anthropic.claude.terminal.start.v1');
  fs.writeFileSync(connected, '1');
  process.exit(0);
}
if (cmd === 'plugins list') { out(JSON.stringify({ plugins: [{ id: 'codex', enabled: true }] })); process.exit(0); }
if (cmd === 'config get') process.exit(1);
process.exit(0);
'@

# Same shape as the npm cmd-shim: PowerShell resolves openclaw.ps1 before openclaw.cmd.
Set-Content -LiteralPath (Join-Path $shim 'openclaw.ps1') -Encoding ASCII -Value @'
$basedir = Split-Path $MyInvocation.MyCommand.Definition -Parent
if ($MyInvocation.ExpectingInput) {
  $input | & "node.exe" "$basedir/fake-openclaw.js" $args
} else {
  & "node.exe" "$basedir/fake-openclaw.js" $args
}
exit $LASTEXITCODE
'@
Set-Content -LiteralPath (Join-Path $shim 'openclaw.cmd') -Encoding ASCII -Value '@node "%~dp0fake-openclaw.js" %*'

$script:failed = 0

function Invoke-Case {
  param(
    [string]$ScriptName, [string]$Name, [string]$Scenario, [string[]]$Extra = @(),
    [int]$ExpectRc, [string[]]$Expect = @(), [bool]$ExpectConnect,
    [bool]$ExpectUninstall = $false, [string]$Secret = $joinUrl, [string]$ServiceWait = ''
  )
  $dir = Join-Path $work ("{0}-{1}" -f $ScriptName, $Name)
  $tmp = Join-Path $dir 'tmp'
  New-Item -ItemType Directory -Path $tmp -Force | Out-Null
  $secretFile = Join-Path $dir 'secret'
  [System.IO.File]::WriteAllText($secretFile, $Secret)
  $argv = @('--enroll-only', '--no-reachability-check', '--skip-tailscale', '--yes',
    '--gateway-url', 'https://example.invalid', '--secret-file', $secretFile) + $Extra

  $saved = @{ PATH = $env:PATH; TEMP = $env:TEMP; TMP = $env:TMP }
  $env:PATH = "$shim;$($env:PATH)"
  $env:TEMP = $tmp
  $env:TMP = $tmp
  $env:FAKE_OC_DIR = $dir
  $env:FAKE_OC_SCENARIO = $Scenario
  $env:FAKE_OC_TOKEN = $fakeToken
  $env:FAKE_OC_OPAQUE = $opaque
  $env:ENROLL_SERVICE_WAIT = $ServiceWait
  $oldEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $text = (& $hostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root "public\$ScriptName.ps1") @argv 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $rc = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $oldEap
    $env:PATH = $saved.PATH
    $env:TEMP = $saved.TEMP
    $env:TMP = $saved.TMP
    $env:ENROLL_SERVICE_WAIT = ''
  }

  $problems = @()
  if ($rc -ne $ExpectRc) { $problems += "rc=$rc, expected $ExpectRc" }
  foreach ($e in $Expect) { if (-not $text.Contains($e)) { $problems += "missing text '$e'" } }
  $calls = ''
  $log = Join-Path $dir 'calls.log'
  if (Test-Path -LiteralPath $log) { $calls = [System.IO.File]::ReadAllText($log) }
  $didConnect = $calls -match '(?m)^connect '
  if ($didConnect -ne $ExpectConnect) { $problems += "connect called=$didConnect, expected $ExpectConnect" }
  $didUninstall = $calls -match '(?m)^node uninstall'
  if ($didUninstall -ne $ExpectUninstall) { $problems += "uninstall called=$didUninstall, expected $ExpectUninstall" }
  # Secret boundary, every case: nothing secret in the output or in argv.
  foreach ($s in @($joinUrl, $code, $fakeToken, $opaque, $Secret)) {
    if ($text.ToLower().Contains($s.ToLower())) { $problems += 'SECRET in output' }
    if ($calls.ToLower().Contains($s.ToLower())) { $problems += 'SECRET in argv' }
  }
  if (@(Get-ChildItem -LiteralPath $tmp -Filter 'enroll.*' -Force).Count -gt 0) { $problems += 'private temp dir left behind' }

  if ($problems.Count -eq 0) {
    Write-Host ("PASS {0} {1} (rc={2})" -f $ScriptName, $Name, $rc)
  } else {
    Write-Host ("FAIL {0} {1}: {2}" -f $ScriptName, $Name, (($problems | Select-Object -Unique) -join '; '))
    # Only fake values exist here, so the child output may be printed.
    Write-Host ($text -replace "`r", '')
    $script:failed++
  }
}

# The native-call helper itself, against the REAL npm shim and real exit codes, under 'Stop'.
foreach ($s in @('augustus', 'rupert')) {
  $tokens = $null
  $errors = $null
  $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root "public\$s.ps1"), [ref]$tokens, [ref]$errors)
  foreach ($fn in @('Resolve-Native', 'Invoke-Native')) {
    $def = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $true)
    . ([scriptblock]::Create($def.Extent.Text))
  }
  $npm = Invoke-Native 'npm' @('--version')
  $exit = Invoke-Native 'node' @('-e', 'process.stderr.write(String.fromCharCode(120)); process.exit(7)')
  $none = Invoke-Native 'no-such-command-enroll' @()
  if ($npm.Rc -eq 0 -and "$($npm.Out)" -match '^\d+\.\d+\.\d+' -and $exit.Rc -eq 7 -and $exit.Out.Count -eq 0 -and "$($exit.All)".Contains('x') -and $none.Rc -ne 0) {
    Write-Host ("PASS {0} native-helper (npm {1})" -f $s, "$($npm.Out)")
  } else {
    Write-Host ("FAIL {0} native-helper: npm rc={1} out='{2}' all='{3}'; node rc={4}; missing rc={5}" -f $s, $npm.Rc, "$($npm.Out)", "$($npm.All)", $exit.Rc, $none.Rc)
    $script:failed++
  }
}

try {
  foreach ($s in @('augustus', 'rupert')) {
    Invoke-Case -ScriptName $s -Name 'fresh-identity-noise' -Scenario 'fresh-identity-noise' -ExpectRc 0 -ExpectConnect $true -Expect @('Kein bestehender Node gefunden', 'Fertig.')
    Invoke-Case -ScriptName $s -Name 'fresh-all-stderr' -Scenario 'fresh' -ExpectRc 0 -ExpectConnect $true -Expect @('Kein bestehender Node gefunden', 'Dienst-ProgramArguments verifiziert', 'codex.exec-server=yes', 'Fertig.')
    Invoke-Case -ScriptName $s -Name 'foreground' -Scenario 'fresh' -Extra @('--no-service') -ExpectRc 0 -ExpectConnect $true -Expect @('Vordergrund verbunden', 'Fertig.')
    Invoke-Case -ScriptName $s -Name 'connect-fail-service' -Scenario 'connect-fail' -ExpectRc 1 -ExpectConnect $true -Expect @('rc=3', 'Reason: join code expired (fake)')
    Invoke-Case -ScriptName $s -Name 'connect-fail-foreground' -Scenario 'connect-fail' -Extra @('--no-service') -ExpectRc 1 -ExpectConnect $true -Expect @('rc=3', 'Reason: join code expired (fake)')
    # After a successful connect: only a real endpoint contradiction may remove the node.
    Invoke-Case -ScriptName $s -Name 'service-slow' -Scenario 'slow' -ExpectRc 0 -ExpectConnect $true -Expect @('Warte auf den Node-Dienst', 'Dienst-ProgramArguments verifiziert', 'Fertig.')
    Invoke-Case -ScriptName $s -Name 'service-never-running' -Scenario 'never' -ServiceWait '8' -ExpectRc 1 -ExpectConnect $true -Expect @('von 8s', 'Es wurde nichts entfernt', "'openclaw node start'", 'service-not-running')
    Invoke-Case -ScriptName $s -Name 'service-status-unreadable' -Scenario 'unreadable' -ServiceWait '8' -ExpectRc 1 -ExpectConnect $true -Expect @('Es wurde nichts entfernt', 'status-unreadable')
    Invoke-Case -ScriptName $s -Name 'service-wrong-host' -Scenario 'wrong-host' -ExpectRc 1 -ExpectConnect $true -ExpectUninstall $true -Expect @('Node wieder entfernt')
    foreach ($wrong in @('wrong-port', 'wrong-tls')) {
      Invoke-Case -ScriptName $s -Name "service-$wrong" -Scenario $wrong -ExpectRc 1 -ExpectConnect $true -ExpectUninstall $true -Expect @('Node wieder entfernt')
    }
    Invoke-Case -ScriptName $s -Name 'service-partial-args' -Scenario 'partial-args' -ServiceWait '8' -ExpectRc 1 -ExpectConnect $true -Expect @('Es wurde nichts entfernt', 'endpoint-unreadable')
    $tokenArgs = @('--mode', 'token')
    Invoke-Case -ScriptName $s -Name 'token-slow' -Scenario 'slow' -Extra $tokenArgs -Secret $fakeToken -ExpectRc 0 -ExpectConnect $false -Expect @('Warte auf den Node-Dienst', 'Fertig.')
    Invoke-Case -ScriptName $s -Name 'token-never-running' -Scenario 'never' -Extra $tokenArgs -Secret $fakeToken -ServiceWait '8' -ExpectRc 1 -ExpectConnect $false -Expect @('Es wurde nichts entfernt')
    Invoke-Case -ScriptName $s -Name 'token-wrong-host' -Scenario 'wrong-host' -Extra $tokenArgs -Secret $fakeToken -ExpectRc 1 -ExpectConnect $false -ExpectUninstall $true -Expect @('Node wieder entfernt')
    Invoke-Case -ScriptName $s -Name 'existing-node' -Scenario 'present' -ExpectRc 1 -ExpectConnect $false -Expect @('"decision":"reconfigure"', '"idState":"present"')
    Invoke-Case -ScriptName $s -Name 'identity-unreadable' -Scenario 'broken-identity' -ExpectRc 1 -ExpectConnect $false -Expect @('"idState":"unknown"')
  }
} finally {
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:failed -gt 0) {
  Write-Host ("FAILED: {0}" -f $script:failed)
  exit 1
}
Write-Host 'ALL PS1 ENROLL CHECKS PASSED'
exit 0
