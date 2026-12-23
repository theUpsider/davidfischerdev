#requires -Version 5.1
# Checks the PowerShell onboarding scripts in public/ without any enrollment:
# syntax (parser), --help, argument-validation negatives and a fail-closed run.
# Works under Windows PowerShell 5.1 (powershell.exe) and PowerShell 7 (pwsh).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$files = @(Get-ChildItem -LiteralPath (Join-Path $root 'public') -Filter '*.ps1')
if ($files.Count -eq 0) { Write-Host 'no public/*.ps1 found'; exit 1 }
$hostExe = (Get-Process -Id $PID).Path
$failed = 0

foreach ($f in $files) {
  $tokens = $null
  $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
  if ($errors -and $errors.Count -gt 0) {
    Write-Host ("SYNTAX FAIL {0}" -f $f.Name)
    $errors | ForEach-Object { Write-Host ("  line {0}: {1}" -f $_.Extent.StartLineNumber, $_.Message) }
    $failed++
  } else {
    Write-Host ("SYNTAX OK   {0}" -f $f.Name)
  }
}

function Invoke-Ps1Case {
  param([string]$Name, [string]$ScriptPath, [string[]]$Arguments, [int]$ExpectRc, [string]$ExpectText)
  $text = ''
  $rc = 0
  $oldEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $text = (& $hostExe -NoProfile -File $ScriptPath @Arguments 2>&1 | Out-String)
    $rc = $LASTEXITCODE
  } catch {
    $text = [string]$_.Exception.Message
    $rc = 99
  } finally {
    $ErrorActionPreference = $oldEap
  }
  $ok = ($rc -eq $ExpectRc)
  if ($ok -and $ExpectText -ne '') { $ok = ($text -match [regex]::Escape($ExpectText)) }
  if ($ok) {
    Write-Host ("PASS {0}: {1} (rc={2})" -f $Name, $ScriptPath, $rc)
  } else {
    Write-Host ("FAIL {0}: {1} (rc={2}, expected {3})" -f $Name, $ScriptPath, $rc, $ExpectRc)
    Write-Host ($text -replace "`r", '')
    $script:failed++
  }
}

foreach ($f in $files) {
  $sp = $f.FullName
  Invoke-Ps1Case -Name 'help' -ScriptPath $sp -Arguments @('--help') -ExpectRc 0 -ExpectText 'Usage:'
  Invoke-Ps1Case -Name 'unknown-option' -ScriptPath $sp -Arguments @('--bogus') -ExpectRc 1 -ExpectText 'Unbekannte Option'
  Invoke-Ps1Case -Name 'mode-value' -ScriptPath $sp -Arguments @('--mode=bogus') -ExpectRc 1 -ExpectText 'join oder token'
  Invoke-Ps1Case -Name 'tailscale-wait' -ScriptPath $sp -Arguments @('--tailscale-wait', 'abc') -ExpectRc 1 -ExpectText 'Sekundenzahl'
  Invoke-Ps1Case -Name 'all-vs-commands' -ScriptPath $sp -Arguments @('--all-commands', '--commands', 'openclaw.sessions.list.v1') -ExpectRc 1 -ExpectText 'schliessen sich aus'
  Invoke-Ps1Case -Name 'token-session-host' -ScriptPath $sp -Arguments @('--mode', 'token', '--session-host') -ExpectRc 1 -ExpectText 'Token-Modus'
  Invoke-Ps1Case -Name 'missing-option-value' -ScriptPath $sp -Arguments @('--gateway-url') -ExpectRc 1 -ExpectText 'braucht einen Wert'
  $nope = Join-Path $env:TEMP 'enroll-secret-does-not-exist.txt'
  Invoke-Ps1Case -Name 'failclosed-no-enroll' -ScriptPath $sp -Arguments @('--enroll-only', '--no-reachability-check', '--skip-tailscale', '--yes', '--gateway-url', 'https://example.invalid', '--secret-file', $nope) -ExpectRc 1 -ExpectText 'FEHLER'
}

if ($failed -gt 0) {
  Write-Host ("FAILED: {0}" -f $failed)
  exit 1
}
Write-Host 'ALL PS1 CHECKS PASSED'
exit 0
