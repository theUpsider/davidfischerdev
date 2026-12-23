#requires -Version 5.1
# Runs the published one-liner for the PowerShell onboarding scripts against the LIVE URL
# under the current Windows PowerShell (5.1) or PowerShell 7 host, without any enrollment:
# --help must exit 0, a wrong option must exit non-zero with the script's own error text.
$ErrorActionPreference = 'Continue'
$failed = 0
$isDesktop = ($PSVersionTable.PSEdition -eq 'Desktop')
$exe = if ($isDesktop) { 'powershell' } else { 'pwsh' }
$scripts = @(
  @{ Name = 'augustus'; Url = 'https://davidfischer.dev/augustus.ps1' },
  @{ Name = 'rupert';   Url = 'https://davidfischer.dev/rupert.ps1' }
)

function Invoke-LiveOneLiner {
  param([string]$Url, [string]$ArgsPart, [int]$ExpectRc, [string]$ExpectText, [string]$Label)
  $line = "$exe -NoProfile -ExecutionPolicy Bypass -Command ""& ([scriptblock]::Create((irm -UseBasicParsing '$Url'))) $ArgsPart"""
  $out = ''
  $rc = 0
  try {
    $out = (& cmd.exe /c $line 2>&1 | Out-String)
    $rc = $LASTEXITCODE
  } catch {
    $out = [string]$_.Exception.Message
    $rc = 99
  }
  $ok = ($rc -eq $ExpectRc)
  if ($ok -and $ExpectText -ne '') { $ok = ($out -match [regex]::Escape($ExpectText)) }
  if ($ok) {
    Write-Host ("PASS {0} ({1}, rc={2})" -f $Label, $exe, $rc)
  } else {
    Write-Host ("FAIL {0} ({1}, rc={2}, expected {3})" -f $Label, $exe, $rc, $ExpectRc)
    Write-Host ($out -replace "`r", '')
    $script:failed++
  }
}

foreach ($s in $scripts) {
  try {
    $probe = Invoke-WebRequest -UseBasicParsing -Uri $s.Url -TimeoutSec 30
    Write-Host ("live {0}: HTTP {1}, {2} bytes" -f $s.Url, [int]$probe.StatusCode, ($probe.Content -as [string]).Length)
    if ([int]$probe.StatusCode -eq 404) { Write-Host ("SKIP {0}: not live yet" -f $s.Url); continue }
    if ([int]$probe.StatusCode -ne 200) { $script:failed++; continue }
  } catch {
    $status = 0
    try { if ($null -ne $_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode } } catch { }
    if ($status -eq 404) { Write-Host ("SKIP {0}: not live yet (HTTP 404)" -f $s.Url); continue }
    Write-Host ("FAIL live fetch {0}: {1}" -f $s.Url, $_.Exception.Message)
    $script:failed++
    continue
  }
  Invoke-LiveOneLiner -Url $s.Url -ArgsPart '--help' -ExpectRc 0 -ExpectText 'Usage:' -Label ("{0} --help" -f $s.Name)
  Invoke-LiveOneLiner -Url $s.Url -ArgsPart '--bogus' -ExpectRc 1 -ExpectText 'Unbekannte Option' -Label ("{0} --bogus" -f $s.Name)
}

if ($failed -gt 0) {
  Write-Host ("FAILED: {0}" -f $failed)
  exit 1
}
Write-Host 'ALL LIVE ONE-LINER CHECKS PASSED'
exit 0
