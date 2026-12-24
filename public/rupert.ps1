#requires -Version 5.1
<#
node-enroll.ps1 (served as rupert.ps1) -- enrol a fresh Windows device as an OpenClaw node of
the 'Rupert' gateway (Simons server on the Wyse 5070) and install the standard toolset in one step. PowerShell counterpart of
rupert.sh (node-enroll.sh): same options, same defaults, same secret boundary.

SECRET BOUNDARY (honest -- there is NO "never on disk / never visible" promise):
 * Tracing is never enabled by this script (Set-PSDebug -Trace is not used).
 * Inherited credential variables (ENROLL_SECRET, OPENCLAW_GATEWAY_TOKEN, SECRET) are refused
   BY PRESENCE before any subprocess starts.
 * The enrollment secret is read hidden (Read-Host -AsSecureString) or from a private file
   (--secret-file). --secret-file is READ BUT NOT DELETED (the file is retained).
 * Join path (default): ONLY an HTTPS join URL of the exact form
   https://<EP_HOST>[:<EP_PORT>]/j/<code> is accepted; its origin is checked STRICTLY against
   the confirmed gateway endpoint BEFORE redemption. Setup codes, oc-pair:// and
   openclaw-node:// links are REJECTED: their target gateway cannot be bound before
   redemption. The secret is handed to 'openclaw connect --target-file <private file>'; it is
   not placed in argv and it sits briefly on local disk (ACL: current user only) before the
   CLI removes that copy. A cleanup (finally + Ctrl+C handler) removes the private directory
   on every path.
 * Token path (--mode token): the shared gateway token is passed ONLY to the one
   'openclaw node ...' invocation via its process environment. With --service the CLI persists
   it in its own private service environment file; removing the node later does NOT rotate
   the token.
 * Windows command history: the interactive PowerShell keeps a PSReadLine history file. The
   script reads the secret through Read-Host -AsSecureString or a file and never as a command
   argument, so the secret does not enter that history. Never paste the secret on a command
   line yourself.
 * Same-user processes and administrators can still observe a secret in a process
   environment or memory.

WINDOWS DIFFERENCES (forced by Windows -- honest list versus rupert.sh):
 * No apt/systemd/nvm: packages via winget (Git.Git, Tailscale.Tailscale, Node via
   OpenJS.NodeJS.LTS or OpenJS.NodeJS), curl.exe from Windows 10+. nvm is not used on Windows.
 * --service: OpenClaw installs its own Windows service (Task Scheduler entry named
   "OpenClaw Node ...", created by 'openclaw connect ... --service' / 'openclaw node install').
 * There is no login-linger concept on Windows (the scheduled task runs when the user logs on).
 * No /usr/local/bin symlinks: codex/claude visibility is checked in the user/machine PATH.
 * Run this script in an elevated PowerShell (Administrator): winget, global npm and the
   scheduled-task service need that.
 * Without an interactive console and without --secret-file the script fails closed with
   guidance (no /dev/tty equivalent is used).
 * The script never closes your terminal window: --help and every error leave the prompt
   usable. Use -ExecutionPolicy Bypass on the command line; the execution policy is not
   changed persistently.

One authoritative gateway endpoint (--gateway-url, default
https://wyse-5070-thin-client.tail83a750.ts.net). The reachability probe and the actual
connection use the SAME scheme/host/port/TLS. LAN alternative: --lan (http://192.168.178.55:18789;
Ruperts Gateway bindet derzeit nur an loopback, --lan wirkt erst nach Umstellung). A mismatch
or a failed probe aborts.

Paths: join (recommended) = admin-minted join URL -- it approves the device AND its first
command surface. token = shared gateway token (explicit --mode token) -- needs a gateway
device approval AND a separate surface approval.

Usage (copyable one-liners, Windows PowerShell 5.1 or PowerShell 7):
  powershell -NoProfile -ExecutionPolicy Bypass -File .\rupert.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File .\rupert.ps1 --display-name "MyPC" --yes
  powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm -UseBasicParsing 'https://davidfischer.dev/rupert.ps1')))"
  powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm -UseBasicParsing 'https://davidfischer.dev/rupert.ps1'))) --display-name 'MyPC'"
#>

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:Prog = if ($PSCommandPath) { Split-Path -Leaf $PSCommandPath } else { 'rupert.ps1' }

# ---- Pins / Defaults (override via env) ----
$DEFAULT_OPENCLAW_VERSION = '2026.12.14'
$NODE_ENGINE_RANGE_DEFAULT = '>=24.16.0 <25 || >=26.1.0'
$DEFAULT_GATEWAY_URL = 'https://wyse-5070-thin-client.tail83a750.ts.net'
$LAN_GATEWAY_URL = 'http://192.168.178.55:18789'

function EnvOr([string]$name, [string]$fallback) {
  $v = [Environment]::GetEnvironmentVariable($name)
  if ($null -ne $v -and $v -ne '') { return $v }
  return $fallback
}

$S = @{}
$S.Mode = 'join'
$S.GatewayUrl = $DEFAULT_GATEWAY_URL
$S.SecretFile = ''
$S.DisplayName = EnvOr 'ENROLL_DISPLAY_NAME' ([Environment]::MachineName)
$S.Service = 'auto'
$S.ServiceResolved = ''
$S.Reconfigure = 'no'
$S.SessionHost = 'yes'
$S.SessionHostExplicit = 'no'
$S.DoTools = 'yes'
$S.DoEnroll = 'yes'
$S.WithExtraTools = 'yes'
$S.AssumeYes = 'no'
$S.OpenClawVersion = EnvOr 'ENROLL_OPENCLAW_VERSION' $DEFAULT_OPENCLAW_VERSION
$S.ToolForce = EnvOr 'ENROLL_TOOL_FORCE' '0'
$S.SkipTailscale = 'no'
$S.TailscaleWait = EnvOr 'ENROLL_TAILSCALE_WAIT' '600'
$S.AllCommands = 'yes'
$S.AllCommandsExplicit = 'no'
$S.SurfacePrepChanged = 'no'
$S.FgLog = ''
$S.SurfaceT0 = ''
$S.CheckReach = 'yes'
$S.CheckReachReason = ''
$S.NeedsTailnet = 'no'
$S.NodeEngineRange = ''
$S.ExpectService = ''
$S.ExpectSurface = ''
$S.ExpectCommands = ''
$S.ExpectAuthMode = ''
$S.Commands = New-Object System.Collections.Generic.List[string]
$S.Secret = ''
$script:StopAfterParse = $false
$S.EpScheme = ''
$S.EpHost = ''
$S.EpPort = ''
$S.EpTls = ''
$S.EpOrigin = ''
$S.JoinDir = ''
$S.JoinScheme = ''
$S.JoinHost = ''
$S.JoinPort = ''

# Ctrl+C / termination: remove the private join directory and drop the secret (rupert.sh INT/TERM/HUP).
$global:__EnrollJoinDir = ''
try {
  $script:CancelHandler = [ConsoleCancelEventHandler]{
    param($sender, $e)
    try {
      if ($global:__EnrollJoinDir -ne '' -and (Test-Path -LiteralPath $global:__EnrollJoinDir)) {
        Remove-Item -LiteralPath $global:__EnrollJoinDir -Recurse -Force -ErrorAction SilentlyContinue
      }
    } catch { }
    $global:__EnrollJoinDir = ''
  }
  [Console]::add_CancelKeyPress($script:CancelHandler)
} catch { }

function Log([string]$m) { [Console]::Error.WriteLine("[enroll] $m") }
function Warn([string]$m) { [Console]::Error.WriteLine("[enroll] WARN: $m") }
function Die([string]$m) {
  [Console]::Error.WriteLine("[enroll] FEHLER: $m")
  throw 'ENROLL_DIE'
}

function Usage {
  $t = @'
node-enroll.ps1 -- enrol this Windows device as an OpenClaw node of the 'Rupert' gateway
(Simons server on the Wyse 5070)
(PowerShell counterpart of rupert.sh; same options and defaults).

Usage: rupert.ps1 [options]

DEFAULT = FULL CONTROL. Enrolling without opt-out flags installs the extra
CLIs (codex/claude/opencode/oh-my-opencode), advertises the FULL command
surface (--all-commands) and hosts worker sessions (--session-host). That
default surface allows shell execution (system.run), file access and
Codex/Claude sessions on this device -- it is intended for SIMON'S devices.
Hinweis: Die Default-Surface erlaubt Shell (system.run), Dateizugriff und
Codex-/Claude-Sessions -- gedacht fuer Simons eigene Geraete.
For a locked-down device, pass: --no-extra-tools --safe-commands --no-session-host

  --mode join|token        Enrollment path (default: join).
                           join  = admin-minted join URL (recommended; approves
                                   device + first surface). ONLY the form
                                   https://<gateway-host>/j/<code> is accepted.
                           token = SHARED gateway token (explicit opt-in; needs a
                                   gateway device approval AND a separate surface
                                   approval; token is persisted for the service).
  --secret-file PATH       Read the secret from a private file instead of prompting
                           (the file is READ BUT NOT DELETED -- it is retained).
  --display-name NAME      Node name (default: computer name)
  --service                Install as a background user service (Windows task)
  --no-service             Run in the foreground (explicit opt-in; no service)
  --reconfigure            Explicitly reinstall when a node already exists
  --session-host           (DEFAULT) Consent to host worker sessions (join path only)
  --no-session-host        Opt out of worker-session hosting
  --gateway-url URL        Authoritative gateway endpoint (default
                           https://wyse-5070-thin-client.tail83a750.ts.net)
  --lan                    Use the LAN endpoint http://192.168.178.55:18789
                           (Hinweis: Ruperts Gateway bindet derzeit nur an loopback)
  --no-reachability-check  Skip the transport reachability probe (explicit opt-out)
  --openclaw-version V     openclaw CLI version to install (default: Rupert's version)
  --with-extra-tools       (DEFAULT) Install codex/claude/opencode/oh-my-opencode
                           and prepare the node-side codex plugin + CLI PATH
  --no-extra-tools         Skip those CLIs and the node-side codex/PATH
                           preparation (smaller supply-chain surface; the Codex
                           node surface is then NOT advertised)
  --tools-only             Install tools, do not enrol
  --enroll-only            Enrol, do not install tools
  --commands IDS           Exact node command allowlist, comma-separated
                           (repeatable); narrows the surface from the default
  --all-commands           (DEFAULT) Advertise the full default command surface
  --safe-commands          Opt out: advertise only the base surface. Narrower,
                           but Codex/Claude node commands and other plugin
                           commands are then absent
  --skip-tailscale         Do not install or connect Tailscale (needed only for *.ts.net)
  --tailscale-wait SECONDS Wait up to SECONDS for the Tailnet (default 600)
  --yes                    Do not ask for confirmation
  -h | --help              This help

Env overrides: ENROLL_OPENCLAW_VERSION, ENROLL_DISPLAY_NAME, ENROLL_TOOL_FORCE,
ENROLL_TAILSCALE_WAIT, ENROLL_SERVICE_WAIT (Sekunden auf den Node-Dienst, Default 90).

Windows PowerShell notes: run in an elevated PowerShell (Administrator). Use
  powershell -NoProfile -ExecutionPolicy Bypass -File .\rupert.ps1 [options]
or call the hosted script one-liner (see the script header). -ExecutionPolicy Bypass applies
to this process only; the machine execution policy is unchanged.
Non-interactive: pass --yes and --secret-file <path>.

The confirmed gateway endpoint is the DEFAULT_GATEWAY_URL (or --gateway-url). The
join URL is bound to exactly that origin before redemption; anything else aborts.
'@
  [Console]::Out.WriteLine($t)
}

# ---- Argument parsing (bash-style: --opt value, --opt=value, -y, -h) ----
function Need2([string]$name) { Die "Option $name braucht einen Wert." }

function Invoke-ArgParse {
param([string[]]$Argv)
# Refuse inherited credential variables BY PRESENCE, before any subprocess (rupert.sh:65-68).
$envAll = [Environment]::GetEnvironmentVariables()
foreach ($vn in @('ENROLL_SECRET', 'OPENCLAW_GATEWAY_TOKEN', 'SECRET')) {
  if ($envAll.Contains($vn)) {
    Die "Credential-Umgebungsvariablen sind gesetzt (ENROLL_SECRET/OPENCLAW_GATEWAY_TOKEN/SECRET). Vor dem Start entfernen; das Skript nutzt verdeckte Eingabe oder --secret-file."
  }
}
$script:Argv = @($Argv)
$i = 0
while ($i -lt $script:Argv.Count) {
  $raw = [string]$script:Argv[$i]
  $key = $raw
  $val = $null
  if ($raw.StartsWith('--')) {
    $eq = $raw.IndexOf('=')
    if ($eq -gt 0) { $key = $raw.Substring(0, $eq); $val = $raw.Substring($eq + 1) }
  }
  switch ($key) {
    '--mode' {
      if ($null -eq $val) { if ($i + 1 -ge $script:Argv.Count) { Die "Option $key braucht einen Wert." }; $i++; $val = [string]$script:Argv[$i] }
      $S.Mode = $val; $i++
    }
    '--secret-file' {
      if ($null -eq $val) { if ($i + 1 -ge $script:Argv.Count) { Die "Option $key braucht einen Wert." }; $i++; $val = [string]$script:Argv[$i] }
      $S.SecretFile = $val; $i++
    }
    '--display-name' {
      if ($null -eq $val) { if ($i + 1 -ge $script:Argv.Count) { Die "Option $key braucht einen Wert." }; $i++; $val = [string]$script:Argv[$i] }
      $S.DisplayName = $val; $i++
    }
    '--service' { $S.Service = 'yes'; $i++ }
    '--no-service' { $S.Service = 'no'; $i++ }
    '--reconfigure' { $S.Reconfigure = 'yes'; $i++ }
    '--session-host' { $S.SessionHost = 'yes'; $S.SessionHostExplicit = 'yes'; $i++ }
    '--no-session-host' { $S.SessionHost = 'no'; $i++ }
    '--gateway-url' {
      if ($null -eq $val) { if ($i + 1 -ge $script:Argv.Count) { Die "Option $key braucht einen Wert." }; $i++; $val = [string]$script:Argv[$i] }
      $S.GatewayUrl = $val; $i++
    }
    '--lan' { $S.GatewayUrl = $LAN_GATEWAY_URL; $i++ }
    '--no-reachability-check' { $S.CheckReach = 'no'; $S.CheckReachReason = 'explizit per --no-reachability-check'; $i++ }
    '--openclaw-version' {
      if ($null -eq $val) { if ($i + 1 -ge $script:Argv.Count) { Die "Option $key braucht einen Wert." }; $i++; $val = [string]$script:Argv[$i] }
      $S.OpenClawVersion = $val; $i++
    }
    '--with-extra-tools' { $S.WithExtraTools = 'yes'; $i++ }
    '--no-extra-tools' { $S.WithExtraTools = 'no'; $i++ }
    '--tools-only' { $S.DoEnroll = 'no'; $i++ }
    '--enroll-only' { $S.DoTools = 'no'; $i++ }
    '--commands' {
      if ($null -eq $val) { if ($i + 1 -ge $script:Argv.Count) { Die "Option $key braucht einen Wert." }; $i++; $val = [string]$script:Argv[$i] }
      [void]$S.Commands.Add($val); $S.AllCommands = 'no'; $i++
    }
    '--all-commands' { $S.AllCommands = 'yes'; $S.AllCommandsExplicit = 'yes'; $i++ }
    '--safe-commands' { $S.AllCommands = 'no'; $S.AllCommandsExplicit = 'no'; $i++ }
    '--skip-tailscale' { $S.SkipTailscale = 'yes'; $i++ }
    '--tailscale-wait' {
      if ($null -eq $val) { if ($i + 1 -ge $script:Argv.Count) { Die "Option $key braucht einen Wert." }; $i++; $val = [string]$script:Argv[$i] }
      $S.TailscaleWait = $val; $i++
    }
    '--yes' { $S.AssumeYes = 'yes'; $i++ }
    '-y' { $S.AssumeYes = 'yes'; $i++ }
    '-h' { Usage; $script:StopAfterParse = $true; return }
    '--help' { Usage; $script:StopAfterParse = $true; return }
    default { Die "Unbekannte Option: $raw (siehe --help)" }
  }
}

if ($null -eq $S.GatewayUrl -or $S.GatewayUrl -eq '') { $S.GatewayUrl = $DEFAULT_GATEWAY_URL }

# ---- Early hard rejections (same order and meaning as rupert.sh) ----
if ($env:OS -ne 'Windows_NT') {
  Die "Nur Windows wird unterstuetzt (gefunden: $([System.Environment]::OSVersion.VersionString)). Fuer Linux: rupert.sh."
}
$principalOk = $false
try {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($identity)
  $principalOk = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch { $principalOk = $false }
if (-not $principalOk) {
  Die "Nicht als Administrator gestartet. Bitte PowerShell als Administrator oeffnen (Rechtsklick -> 'Als Administrator ausfuehren')."
}
if (@('join','token') -notcontains $S.Mode) { Die "--mode muss join oder token sein (erhalten: $($S.Mode))." }
if ($S.DisplayName -eq '') { Die "--display-name darf nicht leer sein." }
if ($S.TailscaleWait -notmatch '^[0-9]+$') { Die "--tailscale-wait muss eine Sekundenzahl sein." }
if ($S.AllCommandsExplicit -eq 'yes' -and $S.Commands.Count -gt 0) { Die "--all-commands und --commands schliessen sich aus." }
if ($S.Mode -eq 'token' -and $S.SessionHost -eq 'yes') {
  if ($S.SessionHostExplicit -eq 'yes') {
    Die "--session-host ist im Token-Modus nicht unterstuetzt (bewusst: kein stilles Ignorieren)."
  }
  Warn "Token-Modus: Session-Hosting wird nicht unterstuetzt -- SESSION_HOST=no (der Default 'yes' gilt fuer den Join-Pfad)."
  $S.SessionHost = 'no'
}

# ---- Endpoint (one authoritative host/port/TLS) ----
function Parse-GatewayUrl([string]$url) {
  $m = [regex]::Match($url, '^(https?|wss?)://(.+)$')
  if (-not $m.Success) { Die "Ungueltige --gateway-url '$url' (erwartet http(s)://...)." }
  $scheme = $m.Groups[1].Value
  if ($scheme -eq 'https' -or $scheme -eq 'wss') { $S.EpScheme = 'https'; $S.EpTls = 'yes' } else { $S.EpScheme = 'http'; $S.EpTls = 'no' }
  $rest = $m.Groups[2].Value
  $slash = $rest.IndexOf('/')
  if ($slash -ge 0) { $rest = $rest.Substring(0, $slash) }
  if ($rest -eq '') { Die "Kein Host in --gateway-url '$url'." }
  if ($rest.Contains(':')) {
    $idx = $rest.LastIndexOf(':')
    $hostPart = $rest.Substring(0, $idx)
    $portPart = $rest.Substring($idx + 1)
  } else {
    $hostPart = $rest
    if ($S.EpTls -eq 'yes') { $portPart = '443' } else { $portPart = '80' }
  }
  if ($hostPart -eq '') { Die "Kein Host in --gateway-url '$url'." }
  if ($portPart -notmatch '^[0-9]+$') { Die "Ungueltiger Port in --gateway-url '$url'." }
  $S.EpHost = $hostPart
  $S.EpPort = $portPart
  $S.EpOrigin = "$($S.EpScheme)://$($S.EpHost):$($S.EpPort)"
}
Parse-GatewayUrl $S.GatewayUrl
if ($S.EpHost -match '\.ts\.net$') { $S.NeedsTailnet = 'yes' } else { $S.NeedsTailnet = 'no' }
Log "Endpoint: $($S.EpOrigin) (TLS=$($S.EpTls), Port=$($S.EpPort), Tailnet=$($S.NeedsTailnet))."
}

# ---- Small helpers ----
function Test-Cmd([string]$name) { return [bool](Get-Command -Name $name -ErrorAction SilentlyContinue) }

# ---- Native commands (ONE place) ----
# Windows PowerShell 5.1 turns a redirected stderr line of a native command into a terminating
# NativeCommandError while $ErrorActionPreference is 'Stop'. Every native call goes through these
# two functions; the preference is relaxed only inside them.
function Resolve-Native([string]$file) {
  # npm.ps1 (npm >= 11) re-reads the caller's source line, which breaks with splatting.
  if ($file -eq 'npm') { return 'npm.cmd' }
  return $file
}

# Captured call: .Out = stdout lines, .All = stdout+stderr lines, .Rc = exit code (-1 = never ran).
# -LogPath appends every line as plain text; -Echo streams each line, secrets removed.
function Invoke-Native {
  param([string]$File, [string[]]$Arguments = @(), [string]$LogPath = '', [switch]$Echo)
  $ErrorActionPreference = 'Continue'
  $global:LASTEXITCODE = -1
  $out = New-Object System.Collections.Generic.List[string]
  $all = New-Object System.Collections.Generic.List[string]
  try {
    & (Resolve-Native $File) @Arguments 2>&1 | ForEach-Object {
      $line = "$_"
      if ($_ -isnot [System.Management.Automation.ErrorRecord]) { $out.Add($line) }
      $all.Add($line)
      if ($LogPath -ne '') { Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8 }
      if ($Echo) { [Console]::Out.WriteLine((Hide-Secrets $line)) }
    }
  } catch {
    $all.Add([string]$_.Exception.Message)
  }
  return New-Object psobject -Property @{ Rc = $global:LASTEXITCODE; Out = $out.ToArray(); All = $all.ToArray() }
}

# Uncaptured call for long-running / progress output; the caller reads $LASTEXITCODE.
function Invoke-NativeConsole {
  param([string]$File, [string[]]$Arguments = @())
  $ErrorActionPreference = 'Continue'
  $global:LASTEXITCODE = -1
  & (Resolve-Native $File) @Arguments | Out-Host
}

# CLI output may repeat the join URL, the code or a token: never show those.
function Hide-Secrets([string]$line) {
  $t = $line
  $secret = [string]$S.Secret
  if ($secret -ne '') {
    $code = $secret.Substring($secret.LastIndexOf('/') + 1)
    foreach ($v in @($secret, $code)) {
      if ($v -ne '') { $t = $t -replace [regex]::Escape($v), '<redacted>' }
    }
  }
  $t = $t -replace '(oc-pair|openclaw-node):\S+', '<redacted>'
  $t = $t -replace '[a-z][a-z0-9+.-]*://\S*(/j/|[?#@])\S*', '<redacted-url>'
  $t = $t -replace '((token|secret|password|bootstrap|setup[ _-]?code|join[ _-]?code|authorization)[a-z_-]*["'']?\s*[:=]\s*["'']?)[^\s"'',;}]+', '$1<redacted>'
  $t = $t -replace '(bearer\s+)\S+', '$1<redacted>'
  $t = $t -replace '[A-Za-z0-9_+=-]{24,}', '<redacted>'
  return $t
}

function Show-ConnectFailure([string[]]$lines) {
  $tail = @($lines | Where-Object { $_.Trim() -ne '' } | Select-Object -Last 20)
  if ($tail.Count -eq 0) { Warn "openclaw connect hat nichts ausgegeben."; return }
  Warn "Letzte Ausgabe von openclaw connect (Geheimnisse entfernt):"
  foreach ($l in $tail) { [Console]::Error.WriteLine("    $(Hide-Secrets $l)") }
}

function Get-JsonProp($obj, [string]$name) {
  if ($null -eq $obj) { return $null }
  $p = $obj.PSObject.Properties[$name]
  if ($null -eq $p) { return $null }
  return $p.Value
}

function Update-SessionPath {
  try {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($machine) { $parts += $machine }
    if ($user) { $parts += $user }
    if ($parts.Count -gt 0) { $env:Path = ($parts -join ';') }
  } catch { }
}

# ---- Tailscale ----
function Get-TsExe {
  $c = Get-Command -Name 'tailscale' -ErrorAction SilentlyContinue
  if ($c) { return $c.Source }
  $p = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
  if (Test-Path -LiteralPath $p) { return $p }
  return ''
}
function Test-TsPresent { return ((Get-TsExe) -ne '') }
function Get-TsState {
  $exe = Get-TsExe
  if (-not $exe) { return '' }
  try {
    $raw = (Invoke-Native $exe @('status', '--json')).Out -join "`n"
    if (-not $raw) { return '' }
    $j = $raw | ConvertFrom-Json
    $v = Get-JsonProp $j 'BackendState'
    if ($null -eq $v) { return '' }
    return [string]$v
  } catch { return '' }
}
function Get-TsIp {
  $exe = Get-TsExe
  if (-not $exe) { return '' }
  try {
    $o = (Invoke-Native $exe @('ip')).Out | Select-Object -First 1
    if ($null -eq $o) { return '' }
    return ([string]$o).Trim()
  } catch { return '' }
}
function Test-TsConnected {
  if (-not (Test-TsPresent)) { return $false }
  if ((Get-TsState) -ne 'Running') { return $false }
  return ((Get-TsIp) -ne '')
}

# Transport probe ONLY (distinct from authenticated gateway connectivity).
function Get-ReachableCode([int]$seconds = 8) {
  if (-not (Test-Cmd 'curl.exe')) { return $null }
  try {
    $out = (Invoke-Native 'curl.exe' @('-sS', '-m', "$seconds", '-o', 'NUL', '-w', '%{http_code}', $S.EpOrigin)).Out
    $code = ($out -join '').Trim()
    if ($code -eq '' -or $code -eq '000') { return $null }
    return $code
  } catch { return $null }
}

# ---- Node engine resolution ----
function Compare-Semver([int[]]$a, [int[]]$b) {
  for ($k = 0; $k -lt 3; $k++) {
    if ($a[$k] -ne $b[$k]) { if ($a[$k] -lt $b[$k]) { return -1 } else { return 1 } }
  }
  return 0
}

function Test-NodeOk {
  if (-not (Test-Cmd 'node')) { return $false }
  $vraw = ''
  try { $vraw = (Invoke-Native 'node' @('-v')).Out | Select-Object -First 1 } catch { return $false }
  if ($null -eq $vraw) { return $false }
  $v = ([string]$vraw).Trim().TrimStart('v')
  $range = $S.NodeEngineRange
  if (-not $range) { $range = $NODE_ENGINE_RANGE_DEFAULT }
  $parts = $v -split '\.'
  if ($parts.Count -lt 3) { return $false }
  $V = @([int]$parts[0], [int]$parts[1], [int]$parts[2])
  foreach ($alt in ($range -split '\|\|')) {
    $ok = $true
    foreach ($tok in ($alt.Trim() -split '\s+')) {
      if ($tok -eq '') { continue }
      $m = [regex]::Match($tok, '^(>=|<=|>|<|=)?([0-9]+)(\.([0-9]+))?(\.([0-9]+))?$')
      if (-not $m.Success) { $ok = $false; break }
      $op = $m.Groups[1].Value
      if ($op -eq '') { $op = '=' }
      $t1 = [int]$m.Groups[2].Value
      $t2 = 0
      if ($m.Groups[4].Success) { $t2 = [int]$m.Groups[4].Value }
      $t3 = 0
      if ($m.Groups[6].Success) { $t3 = [int]$m.Groups[6].Value }
      $c = Compare-Semver $V @($t1, $t2, $t3)
      if ($op -eq '>=' -and $c -lt 0) { $ok = $false }
      if ($op -eq '<=' -and $c -gt 0) { $ok = $false }
      if ($op -eq '>' -and $c -le 0) { $ok = $false }
      if ($op -eq '<' -and $c -ge 0) { $ok = $false }
      if ($op -eq '=' -and $c -ne 0) { $ok = $false }
      if (-not $ok) { break }
    }
    if ($ok) { return $true }
  }
  return $false
}

function Resolve-EngineRange {
  $r = ''
  if (Test-Cmd 'npm') {
    try {
      $r = ((Invoke-Native 'npm' @('view', "openclaw@$($S.OpenClawVersion)", 'engines.node')).Out -join "`n").Trim()
      $r = $r.Trim('"')
    } catch { $r = '' }
  }
  if ($r -ne '') {
    $S.NodeEngineRange = $r
    Log "Engine-Range von openclaw@$($S.OpenClawVersion): $r"
  } else {
    $S.NodeEngineRange = $NODE_ENGINE_RANGE_DEFAULT
    Warn "Engine-Range von openclaw@$($S.OpenClawVersion) nicht abrufbar -- nutze Default '$NODE_ENGINE_RANGE_DEFAULT'."
  }
}

function Invoke-Winget([string[]]$wingetArgs) {
  if (-not (Test-Cmd 'winget')) { Die "winget ist nicht verfuegbar -- Pakete bitte manuell installieren." }
  Invoke-NativeConsole 'winget' (@('install', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') + $wingetArgs)
  $rc = $LASTEXITCODE
  if ($rc -ne 0) { Warn "winget exit $rc (Paket evtl. schon vorhanden) -- pruefe die Installation." }
}

function Install-SystemDeps {
  $want = @()
  if (-not (Test-Cmd 'git')) { $want += 'Git.Git' }
  if (-not (Test-Cmd 'gh')) { $want += 'GitHub.cli' }
  if (-not (Test-Cmd 'curl.exe')) { $want += 'cURL.cURL' }
  if ($want.Count -eq 0) { Log "git/gh/curl vorhanden."; return }
  Log "Installiere Systempakete (winget): $($want -join ' ')"
  foreach ($w in $want) {
    Invoke-Winget @('--id', $w, '--exact', '--silent')
  }
  Update-SessionPath
}

function Install-Node {
  if (Test-NodeOk) { Log "Node.js $((Invoke-Native 'node' @('-v')).Out) erfuellt '$($S.NodeEngineRange)'."; return }
  Log "Node.js fehlt/passt nicht -- installiere via winget (OpenJS.NodeJS.LTS)."
  Invoke-Winget @('--id', 'OpenJS.NodeJS.LTS', '--exact', '--silent')
  Update-SessionPath
  if (-not (Test-NodeOk)) {
    Warn "LTS-Node passt nicht zu '$($S.NodeEngineRange)' -- versuche OpenJS.NodeJS (Current)."
    Invoke-Winget @('--id', 'OpenJS.NodeJS', '--exact', '--silent')
    Update-SessionPath
  }
  if (-not (Test-NodeOk)) { Die "Keine Node-Version erfuellt '$($S.NodeEngineRange)'." }
  Log "Node.js $((Invoke-Native 'node' @('-v')).Out) installiert (Engine-Range erfuellt)."
}

function Get-OpenClawVersion {
  try {
    $v = (Invoke-Native 'openclaw' @('--version')).Out | Select-Object -First 1
    if ($null -eq $v) { return '' }
    $parts = ([string]$v).Trim() -split '\s+'
    if ($parts.Count -ge 2) { return $parts[1] }
    return ''
  } catch { return '' }
}

function Get-PkgBin([string]$pkg) {
  if ($pkg.StartsWith('openclaw@')) { return 'openclaw' }
  if ($pkg -eq '@openai/codex') { return 'codex' }
  if ($pkg -eq '@anthropic-ai/claude-code') { return 'claude' }
  if ($pkg -eq 'opencode-ai') { return 'opencode' }
  if ($pkg -eq 'oh-my-opencode') { return 'oh-my-opencode' }
  return ''
}

function Test-NpmToolPresent([string]$pkg) {
  $bin = Get-PkgBin $pkg
  if ($bin -eq '') { return $false }
  if (-not (Test-Cmd $bin)) { return $false }
  if ($pkg.StartsWith('openclaw@')) {
    $want = $pkg.Substring('openclaw@'.Length)
    $have = Get-OpenClawVersion
    if ($have -ne $want) { return $false }
  }
  return $true
}

function Install-NpmTools {
  $pkgs = @("openclaw@$($S.OpenClawVersion)")
  if ($S.WithExtraTools -eq 'yes') {
    $pkgs += '@openai/codex', '@anthropic-ai/claude-code', 'opencode-ai', 'oh-my-opencode'
  }
  $failed = @()
  foreach ($p in $pkgs) {
    if ($S.ToolForce -ne '1' -and (Test-NpmToolPresent $p)) { Log "vorhanden: $p"; continue }
    Log "installiere: $p"
    Invoke-NativeConsole 'npm' @('install', '-g', '--no-fund', '--no-audit', $p)
    if ($LASTEXITCODE -ne 0) { $failed += $p }
  }
  if ($failed.Count -gt 0) { Die "npm-Installation fehlgeschlagen: $($failed -join ' ')" }
}

function Get-ToolVersionLine([string]$b) {
  try {
    $o = (Invoke-Native $b @('--version')).Out | Select-Object -First 1
    if ($null -eq $o) { return '' }
    return ([string]$o).Trim()
  } catch { return '' }
}

function Install-Tools {
  Log "--- Tools installieren ---"
  Install-SystemDeps
  Resolve-EngineRange
  Install-Node
  Update-SessionPath
  if (-not (Test-Cmd 'npm')) { Die "npm nicht gefunden." }
  Install-NpmTools
  Update-SessionPath
  $missing = @()
  foreach ($b in @('node', 'npm', 'git', 'gh', 'openclaw')) {
    if (-not (Test-Cmd $b)) { $missing += $b }
  }
  if ($S.WithExtraTools -eq 'yes') {
    foreach ($b in @('codex', 'claude', 'opencode', 'oh-my-opencode')) {
      if (-not (Test-Cmd $b)) { $missing += $b }
    }
  }
  if ($missing.Count -gt 0) { Die "Pflicht-Tools fehlen nach der Installation: $($missing -join ' ')" }
  $ov = Get-OpenClawVersion
  if ($ov -ne $S.OpenClawVersion) { Die "openclaw-Version '$ov' != gewuenscht '$($S.OpenClawVersion)'." }
  Log "--- Tool-Uebersicht (exakte Versionen) ---"
  foreach ($b in @('node', 'npm', 'git', 'gh', 'openclaw')) {
    [Console]::Error.WriteLine("[enroll]  OK    $b -> $(Get-ToolVersionLine $b)")
  }
  if ($S.WithExtraTools -eq 'yes') {
    foreach ($b in @('codex', 'claude', 'opencode', 'oh-my-opencode')) {
      [Console]::Error.WriteLine("[enroll]  OK    $b -> $(Get-ToolVersionLine $b)")
    }
  } else {
    Log "Zusatz-Tools (codex/claude/opencode/oh-my-opencode) nicht installiert (nur mit --with-extra-tools)."
  }
  if (Test-TsPresent) {
    $tv = ''
    try { $tv = (Invoke-Native (Get-TsExe) @('version')).Out | Select-Object -First 1 } catch { }
    [Console]::Error.WriteLine("[enroll]  OK    tailscale -> $(([string]$tv).Trim())")
  } else {
    [Console]::Error.WriteLine("[enroll]  FEHLT tailscale")
  }
}

function Install-Tailscale {
  if (Test-TsPresent) { Log "Tailscale vorhanden."; return }
  Log "Installiere Tailscale via winget (Tailscale.Tailscale) ..."
  Invoke-Winget @('--id', 'Tailscale.Tailscale', '--exact', '--silent')
  Update-SessionPath
  if (-not (Test-TsPresent)) { Die "Tailscale nach Installation nicht gefunden." }
  Log "Tailscale installiert."
}

function Invoke-TailscaleStage {
  Log "--- Tailscale ---"
  if ($S.SkipTailscale -eq 'yes') { Warn "Tailscale-Stufe uebersprungen (--skip-tailscale)."; return }
  if ($S.NeedsTailnet -ne 'yes') { Log "Kein Tailnet-Host ($($S.EpHost)) -- Tailscale-Stufe nicht erforderlich."; return }
  Install-Tailscale
  if (Test-TsConnected) { Log "Tailscale verbunden: $(Get-TsIp)"; return }
  Log "Tailscale ist nicht eingeloggt/verbunden."
  Log "Bitte in einem ZWEITEN Terminal dieses Geraets ausfuehren (blockiert dieses Skript nicht):"
  Log "    tailscale up"
  Log "und die Browser-Anmeldung abschliessen. Harte Deadline: $($S.TailscaleWait)s ..."
  $wait = [int]$S.TailscaleWait
  $deadline = [DateTime]::UtcNow.AddSeconds($wait)
  while ($true) {
    if (Test-TsConnected) { Log "Tailscale verbunden: $(Get-TsIp)"; return }
    $left = [int][Math]::Ceiling(($deadline - [DateTime]::UtcNow).TotalSeconds)
    if ($left -le 0) { break }
    if ($left -gt 5) { $left = 5 }
    Start-Sleep -Seconds $left
  }
  Die "Timeout: Tailscale nach $($S.TailscaleWait)s nicht verbunden. Abbruch. LAN-Betrieb: --lan; oder --skip-tailscale --no-reachability-check."
}

function Invoke-ReachabilityStage {
  if ($S.CheckReach -ne 'yes') { Warn "Erreichbarkeitsprobe uebersprungen ($($S.CheckReachReason))."; return }
  if ($S.NeedsTailnet -eq 'yes') {
    if (-not (Test-TsConnected)) { Die "Tailnet nicht verbunden -- $($S.EpOrigin) nicht pruefbar. Erst 'tailscale up', oder --lan / --no-reachability-check." }
  }
  $code = Get-ReachableCode 8
  if ($null -ne $code) {
    Log "Transport erreichbar: $($S.EpOrigin) (HTTP $code)."
    Log "Hinweis: das belegt nur die Transportstrecke, NICHT die authentifizierte Gateway-Konnektivitaet."
  } else {
    Die "Transport NICHT erreichbar: $($S.EpOrigin). Kein stiller Weiterlauf. LAN: --lan; oder --no-reachability-check."
  }
}

# ---- Existing node: structured, fail-closed, exact comparison ----
function Get-ArgValue($arr, [string]$name) {
  for ($k = 0; $k -lt $arr.Count; $k++) {
    if ([string]$arr[$k] -eq $name -and ($k + 1) -lt $arr.Count) { return [string]$arr[$k + 1] }
  }
  return $null
}
function Test-ArgHas($arr, [string]$name) {
  foreach ($a in $arr) { if ([string]$a -eq $name) { return $true } }
  return $false
}

function Get-CurrentSid {
  try { return [Security.Principal.WindowsIdentity]::GetCurrent().User.Value } catch { return '' }
}

function Set-OwnerOnlyAcl([string]$path) {
  $sid = Get-CurrentSid
  if ($sid -eq '') { Die "Besitzer-SID nicht ermittelbar -- private Rechte nicht setzbar." }
  $r0 = Invoke-Native 'icacls' @($path, '/inheritance:r', '/grant:r', "*$($sid):F")
  if ($r0.Rc -ne 0) { Die "Private Rechte fuer '$path' nicht setzbar (icacls exit $($r0.Rc))." }
  # Without inheritable parent entries a new file or folder gets explicit ones from the creator's
  # token (SYSTEM, Administrators). /inheritance:r keeps those, so remove them by SID.
  foreach ($r in (Get-Acl -LiteralPath $path).Access) {
    $rid = ''
    try { $rid = $r.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { $rid = '' }
    if ($rid -ne '' -and $rid -ne $sid) { [void](Invoke-Native 'icacls' @($path, '/remove', "*$rid")) }
  }
  $acl = Get-Acl -LiteralPath $path
  foreach ($r in $acl.Access) {
    $rid = ''
    try { $rid = $r.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { $rid = '' }
    if ($rid -ne $sid) { Die "Private Rechte fuer '$path' nicht durchgesetzt (fremder Eintrag: $($r.IdentityReference))." }
  }
}

function New-PrivateTempDir {
  $base = [System.IO.Path]::GetTempPath()
  $d = Join-Path $base ('enroll.' + [guid]::NewGuid().ToString('N').Substring(0, 12))
  New-Item -ItemType Directory -Path $d -Force | Out-Null
  Set-OwnerOnlyAcl $d
  return $d
}

function Invoke-Cleanup {
  if ($S.JoinDir -ne '' -and (Test-Path -LiteralPath $S.JoinDir)) {
    try { Remove-Item -LiteralPath $S.JoinDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
  }
  if ($global:__EnrollJoinDir -ne '' -and (Test-Path -LiteralPath $global:__EnrollJoinDir)) {
    try { Remove-Item -LiteralPath $global:__EnrollJoinDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
  }
  $global:__EnrollJoinDir = ''
  $S.Secret = ''
}

function Get-ExistingNodeDecision {
  $d = New-PrivateTempDir
  try {
    $sr = Invoke-Native 'openclaw' @('node', 'status', '--json')
    $sRc = $sr.Rc
    $statusJson = $sr.Out -join "`n"
    $ir = Invoke-Native 'openclaw' @('node', 'identity', '--json')
    $iRc = $ir.Rc
    $idJson = $ir.Out -join "`n"

    $status = $null
    if ($sRc -eq 0 -and $statusJson.Trim() -ne '') { try { $status = $statusJson | ConvertFrom-Json } catch { $status = $null } }
    $ident = $null
    if ($idJson.Trim() -ne '') { try { $ident = $idJson | ConvertFrom-Json } catch { $ident = $null } }

    $idState = 'unknown'
    if ($iRc -eq 0) {
      if ($null -ne $ident -and ((Get-JsonProp $ident 'ok') -eq $true) -and (Get-JsonProp $ident 'deviceId')) { $idState = 'present' } else { $idState = 'unknown' }
    } else {
      $errObj = Get-JsonProp $ident 'error'
      if ($null -ne $ident -and ((Get-JsonProp $ident 'ok') -eq $false) -and $null -ne $errObj -and ((Get-JsonProp $errObj 'type') -eq 'cli_error')) { $idState = 'absent' } else { $idState = 'unknown' }
    }

    $svc = Get-JsonProp $status 'service'
    if ($sRc -ne 0 -or $null -eq $status -or $null -eq $svc) {
      return @{ decision = 'unknown'; idState = $idState; reason = 'status-unreadable' }
    }
    $loaded = ((Get-JsonProp $svc 'loaded') -eq $true)
    $cmd = Get-JsonProp $svc 'command'
    $pa = Get-JsonProp $cmd 'programArguments'
    $argsArr = @()
    if ($null -ne $pa) { $argsArr = @($pa) }
    $rt = Get-JsonProp $svc 'runtime'
    $rtStatus = [string](Get-JsonProp $rt 'status')
    $missingUnit = (Get-JsonProp $rt 'missingUnit')
    $running = ($rtStatus -eq 'running') -and ($missingUnit -ne $true)

    if ($idState -eq 'absent' -and -not $running) {
      return @{ decision = 'none'; idState = $idState; reason = 'no-identity-service-not-running' }
    }
    if (-not $loaded) {
      $dec = 'reconfigure'
      if ($idState -eq 'absent') { $dec = 'none' }
      return @{ decision = $dec; idState = $idState; reason = 'service-not-loaded' }
    }

    $hostVal = ''
    $hv = Get-ArgValue $argsArr '--host'
    if ($null -ne $hv) { $hostVal = $hv.ToLower() }
    $portVal = ''
    $pv = Get-ArgValue $argsArr '--port'
    if ($null -ne $pv) { $portVal = $pv }
    $tlsVal = $null
    if (Test-ArgHas $argsArr '--no-tls') { $tlsVal = $false }
    elseif ((Test-ArgHas $argsArr '--tls') -or (Test-ArgHas $argsArr '--tls-fingerprint')) { $tlsVal = $true }
    $dispVal = ''
    $dv = Get-ArgValue $argsArr '--display-name'
    if ($null -ne $dv) { $dispVal = $dv }
    $surfaceVal = 'none'
    if (Test-ArgHas $argsArr '--all-commands') { $surfaceVal = 'all' }
    elseif (Test-ArgHas $argsArr '--commands') { $surfaceVal = 'list' }
    $cmdsVal = @()
    if (Test-ArgHas $argsArr '--commands') {
      $cv = Get-ArgValue $argsArr '--commands'
      if ($null -ne $cv) { $cmdsVal = @($cv -split ',' | Where-Object { $_ -ne '' } | Sort-Object) }
    }
    $authVal = 'device'
    if (Test-ArgHas $argsArr '--auth-from-env') { $authVal = 'env' }

    $eHost = $S.EpHost.ToLower()
    $ePort = $S.EpPort
    $eTls = ($S.EpTls -eq 'yes')
    $expCommands = @()
    if ($S.ExpectCommands -ne '') { $expCommands = @($S.ExpectCommands -split ',' | Where-Object { $_ -ne '' } | Sort-Object) }

    $problems = @()
    if ($S.ExpectService -ne 'yes') { $problems += 'service-mode' }
    if ($hostVal -ne $eHost) { $problems += 'host' }
    if ($portVal -ne $ePort) { $problems += 'port' }
    $tlsOk = ($tlsVal -is [bool]) -and ($tlsVal -eq $eTls)
    if (-not $tlsOk) { $problems += 'tls' }
    if ($dispVal -ne '' -and $dispVal -ne $S.DisplayName) { $problems += 'display-name' }
    if ($surfaceVal -ne $S.ExpectSurface) { $problems += 'surface' }
    elseif ($surfaceVal -eq 'list' -and (($cmdsVal -join ',') -ne ($expCommands -join ','))) { $problems += 'commands' }
    if ($authVal -ne $S.ExpectAuthMode) { $problems += 'auth-mode' }

    if ($problems.Count -gt 0) { return @{ decision = 'mismatch'; idState = $idState; problems = $problems } }
    if (-not $running) { return @{ decision = 'unhealthy'; idState = $idState; rtStatus = $rtStatus } }
    return @{ decision = 'skip'; idState = $idState }
  } finally {
    try { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue } catch { }
  }
}

# ---- Interactive input (fail closed without console) ----
function Read-Confirm([string]$prompt) {
  if ([Console]::IsInputRedirected) {
    Die "Keine interaktive Eingabe: stdin ist umgeleitet. Fuer einen nicht-interaktiven Lauf: --yes und --secret-file <pfad>."
  }
  [Console]::Error.Write($prompt)
  $line = [Console]::ReadLine()
  if ($null -eq $line) { $line = '' }
  return $line.Trim()
}

function Read-SecretValue {
  if ($S.SecretFile -ne '') {
    $p = $S.SecretFile
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Die "--secret-file '$p' ist keine regulaere Datei." }
    try { $txt = [System.IO.File]::ReadAllText($p) } catch { Die "--secret-file '$p' ist nicht lesbar." }
    try {
      $acl = Get-Acl -LiteralPath $p
      $mySid = Get-CurrentSid
      $broad = $false
      foreach ($r in $acl.Access) {
        $rid = ''
        try { $rid = $r.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { $rid = '' }
        if ($rid -ne $mySid) { $broad = $true }
      }
      if ($broad) { Warn "--secret-file ist fuer Gruppe/Andere zugaenglich (ACL erteilt Rechte an andere Konten)." }
    } catch { }
    $S.Secret = ($txt -replace "`r", '') -replace "`n", ''
    Log "Geheimnis aus --secret-file gelesen (Datei bleibt erhalten)."
  } else {
    if ([Console]::IsInputRedirected) {
      Die "Keine interaktive Eingabe: stdin ist umgeleitet und kein --secret-file gegeben. Nicht-interaktiv: --secret-file <pfad> und --yes."
    }
    [Console]::Error.WriteLine("[enroll] Geheimnis einfuegen (Join-URL; geteilter Token nur mit --mode token).")
    [Console]::Error.WriteLine("[enroll] Eingabe ist verborgen und landet nicht in History/Datei.")
    $ss = Read-Host -AsSecureString -Prompt "[enroll] Geheimnis"
    if ($null -ne $ss) {
      $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
      try { $S.Secret = [Runtime.InteropServices.Marshal]::PtrToStringUni($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
      $ss.Dispose()
    }
  }
  if ([string]::IsNullOrEmpty($S.Secret)) { Die "Leeres Geheimnis." }
}

# ---- Join URL: strict, origin-bound ----
function Parse-JoinUrl([string]$url) {
  $S.JoinScheme = ''
  $S.JoinHost = ''
  $S.JoinPort = ''
  if ($url.Contains('@') -or $url.Contains('?') -or $url.Contains('#')) { return $false }
  if ($url -match '\s') { return $false }
  if ($url.StartsWith('https://')) { $S.JoinScheme = 'https' }
  elseif ($url.StartsWith('http://')) { $S.JoinScheme = 'http' }
  else { return $false }
  $rest = $url.Substring($url.IndexOf('://') + 3)
  $slash = $rest.IndexOf('/')
  if ($slash -ge 0) { $authority = $rest.Substring(0, $slash); $path = $rest.Substring($slash) }
  else { $authority = $rest; $path = '/' }
  if ($authority -eq '') { return $false }
  if ($authority.Contains(':')) {
    $idx = $authority.LastIndexOf(':')
    $S.JoinHost = $authority.Substring(0, $idx)
    $S.JoinPort = $authority.Substring($idx + 1)
  } else {
    $S.JoinHost = $authority
    if ($S.JoinScheme -eq 'https') { $S.JoinPort = '443' } else { $S.JoinPort = '80' }
  }
  if ($S.JoinHost -eq '') { return $false }
  if ($S.JoinPort -notmatch '^[0-9]+$') { return $false }
  if (-not $path.StartsWith('/j/')) { return $false }
  $code = $path.Substring(3)
  if ($code -eq '') { return $false }
  if ($code.Contains('/')) { return $false }
  if ($code -notmatch '^[A-Za-z0-9_-]+$') { return $false }
  return $true
}

# One status read. state: ok | mismatch (a PRESENT host/port/TLS value differs) | pending.
function Get-ServiceEndpointState {
  $sr = Invoke-Native 'openclaw' @('node', 'status', '--json')
  $st = $null
  if ($sr.Rc -eq 0) { try { $st = ($sr.Out -join "`n") | ConvertFrom-Json } catch { $st = $null } }
  $svc = Get-JsonProp $st 'service'
  if ($null -eq $svc) { return @{ state = 'pending'; detail = 'status-unreadable' } }
  $cmd = Get-JsonProp $svc 'command'
  $pa = Get-JsonProp $cmd 'programArguments'
  $argsArr = @()
  if ($null -ne $pa) { $argsArr = @($pa) }
  $hv = Get-ArgValue $argsArr '--host'
  $pv = Get-ArgValue $argsArr '--port'
  $tlsVal = $null
  if (Test-ArgHas $argsArr '--no-tls') { $tlsVal = $false }
  elseif ((Test-ArgHas $argsArr '--tls') -or (Test-ArgHas $argsArr '--tls-fingerprint')) { $tlsVal = $true }
  if (($null -ne $hv -and $hv.ToLower() -ne $S.EpHost.ToLower()) -or
      ($null -ne $pv -and $pv -ne $S.EpPort) -or
      ($null -ne $tlsVal -and $tlsVal -ne ($S.EpTls -eq 'yes'))) {
    return @{ state = 'mismatch'; detail = 'endpoint-mismatch' }
  }
  if ($null -eq $hv -or $null -eq $pv -or $null -eq $tlsVal) { return @{ state = 'pending'; detail = 'endpoint-unreadable' } }
  if ((Get-JsonProp $svc 'loaded') -ne $true) { return @{ state = 'pending'; detail = 'not-loaded' } }
  $rt = Get-JsonProp $svc 'runtime'
  $running = ([string](Get-JsonProp $rt 'status') -eq 'running') -and ((Get-JsonProp $rt 'missingUnit') -ne $true)
  if (-not $running) { return @{ state = 'pending'; detail = 'service-not-running' } }
  return @{ state = 'ok'; detail = 'running' }
}

# Wait for the freshly installed service. The join code is used up and the device is paired at
# this point, so ONLY a real endpoint contradiction removes the node. A slow or unreadable
# service stays installed and the script ends with an error and the next step.
function Confirm-NodeService {
  $wait = 90
  $cfg = EnvOr 'ENROLL_SERVICE_WAIT' ''
  if ($cfg -match '^[0-9]{1,4}$') { $wait = [int]$cfg }
  $start = [DateTime]::UtcNow
  while ($true) {
    $r = Get-ServiceEndpointState
    if ($r.state -eq 'ok') { Log "Verbundener Endpoint = $($S.EpOrigin) (Dienst-ProgramArguments verifiziert)."; return }
    if ($r.state -eq 'mismatch') {
      if ((Invoke-Native 'openclaw' @('node', 'uninstall')).Rc -ne 0) {
        Die "Der Node-Dienst zeigt nicht auf $($S.EpOrigin), und 'openclaw node uninstall' ist fehlgeschlagen -- bitte manuell ausfuehren."
      }
      Die "Der Node-Dienst zeigt nicht auf $($S.EpOrigin) -- Node wieder entfernt. Gateway-Eintrag ggf. mit 'openclaw nodes remove' bereinigen."
    }
    $elapsed = [int][Math]::Floor(([DateTime]::UtcNow - $start).TotalSeconds)
    if ($elapsed -ge $wait) { break }
    Log "Warte auf den Node-Dienst ($($r.detail), ${elapsed}s von ${wait}s) ..."
    Start-Sleep -Seconds 3
  }
  Warn "Der Node-Dienst bleibt installiert; es wurde nichts entfernt. Das Geraet nicht neu anbinden."
  Warn "Naechster Schritt: 'openclaw node status' pruefen, bei Bedarf 'openclaw node start'."
  Warn "Danach auf dem Gateway pruefen: openclaw nodes status"
  Die "Node-Dienst nach ${wait}s nicht als laufend auf $($S.EpOrigin) bestaetigt ($($r.detail))."
}

function Test-ForegroundEndpoint([string]$logf) {
  if (-not (Test-Path -LiteralPath $logf)) { Warn "Kein 'gateway connected'-Beleg im Vordergrund-Log gefunden."; return $false }
  $line = ''
  try {
    $m = Select-String -LiteralPath $logf -Pattern 'gateway connected: [a-z]+://[^\s]+' -AllMatches -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($null -ne $m) { $line = $m.Matches[0].Value }
  } catch { }
  if ($line -eq '') { Warn "Kein 'gateway connected'-Beleg im Vordergrund-Log gefunden."; return $false }
  if ($line.Contains($S.EpHost)) { Log "Vordergrund verbunden: $line"; return $true }
  Warn "Vordergrund verbunden mit '$line' -- erwartet $($S.EpOrigin)."
  return $false
}

# ---- Enrollment ----
function Invoke-EnrollJoin {
  Log "Join-Pfad: Join-URL (admin-gemintet -> erste Surface automatisch freigegeben)."
  if (-not (Parse-JoinUrl $S.Secret)) {
    Die "Join-Ziel hat nicht die erwartete Form https://$($S.EpHost):$($S.EpPort)/j/<code> (exaktes Schema/Host/Port/Pfad, keine userinfo/query/fragment). Setup-Codes/oc-pair/openclaw-node-Links werden abgelehnt (keine Origin-Bindung vor Einloesung moeglich)."
  }
  if (($S.JoinHost.ToLower()) -ne ($S.EpHost.ToLower()) -or $S.JoinPort -ne $S.EpPort -or $S.JoinScheme -ne $S.EpScheme) {
    Die "Join-Ziel zeigt auf $($S.JoinScheme)://$($S.JoinHost):$($S.JoinPort), erwartet wird $($S.EpOrigin). Abbruch VOR Einloesung."
  }
  Log "Join-Ziel gegen $($S.EpOrigin) gebunden. Trage Geheimnis in private Zieldatei ein ..."
  $dir = New-PrivateTempDir
  $S.JoinDir = $dir
  $global:__EnrollJoinDir = $dir
  $target = Join-Path $dir 'target'
  try { [System.IO.File]::WriteAllText($target, $S.Secret) } catch { Die "Private Zieldatei nicht schreibbar." }
  Set-OwnerOnlyAcl $target
  $connectArgs = @('connect', '--target-file', $target, '--display-name', $S.DisplayName)
  if ($S.SessionHost -eq 'yes') { $connectArgs += '--session-host' }
  if ($S.AllCommands -eq 'yes') { $connectArgs += '--all-commands' }
  elseif ($S.Commands.Count -gt 0) { foreach ($c in $S.Commands) { $connectArgs += '--commands'; $connectArgs += $c } }
  if ($S.ServiceResolved -eq 'yes') { $connectArgs += '--service' }
  $logf = Join-Path $dir 'connect.log'
  $S.FgLog = $logf
  Log "Starte openclaw connect ..."
  if ($S.ServiceResolved -eq 'yes') {
    $res = Invoke-Native 'openclaw' $connectArgs -LogPath $logf
    if ($res.Rc -ne 0) {
      Show-ConnectFailure $res.All
      $S.Secret = ''
      Die "openclaw connect fehlgeschlagen (rc=$($res.Rc))."
    }
    $S.Secret = ''
    [void](Invoke-Native 'openclaw' @('node', 'start'))
    Confirm-NodeService
  } else {
    $res = Invoke-Native 'openclaw' $connectArgs -LogPath $logf -Echo
    $S.Secret = ''
    if ($res.Rc -ne 0) { Die "openclaw connect fehlgeschlagen (rc=$($res.Rc))." }
    if (-not (Test-ForegroundEndpoint $logf)) { Die "Vordergrund: verbundener Endpoint nicht als $($S.EpOrigin) bestaetigt." }
  }
}

function Invoke-EnrollToken {
  Warn "Token-Pfad: das geteilte Gateway-Geheimnis liegt danach auf diesem Geraet."
  Warn "Mit --service legt die CLI es in ihrer privaten Dienst-Datei ab; Entfernen des Nodes rotiert es NICHT."
  Warn "Die Gateway-Seite muss Geraet + Command-Surface noch manuell freigeben."
  $tlsflag = '--no-tls'
  if ($S.EpTls -eq 'yes') { $tlsflag = '--tls' }
  $args2 = @('--host', $S.EpHost, '--port', $S.EpPort, $tlsflag, '--display-name', $S.DisplayName, '--auth-from-env')
  if ($S.AllCommands -eq 'yes') { $args2 += '--all-commands' }
  elseif ($S.Commands.Count -gt 0) { foreach ($c in $S.Commands) { $args2 += '--commands'; $args2 += $c } }
  if ($S.ServiceResolved -eq 'yes') {
    if ($S.Reconfigure -eq 'yes') { $args2 += '--force' }
    Log "Installiere Node-Dienst ..."
    $old = $env:OPENCLAW_GATEWAY_TOKEN
    $env:OPENCLAW_GATEWAY_TOKEN = $S.Secret
    try { Invoke-NativeConsole 'openclaw' (@('node', 'install') + $args2) } finally { $env:OPENCLAW_GATEWAY_TOKEN = $old }
    if ($LASTEXITCODE -ne 0) { Die "openclaw node install fehlgeschlagen." }
    $S.Secret = ''
    Invoke-NativeConsole 'openclaw' @('node', 'start')
    if ($LASTEXITCODE -ne 0) { Warn "openclaw node start meldet einen Fehler -- pruefe den Dienststatus." }
    Confirm-NodeService
  } else {
    Log "Kein Dienst -> Vordergrund (laeuft bis Strg+C)."
    $old = $env:OPENCLAW_GATEWAY_TOKEN
    $env:OPENCLAW_GATEWAY_TOKEN = $S.Secret
    try { Invoke-NativeConsole 'openclaw' (@('node', 'run') + $args2) } finally { $env:OPENCLAW_GATEWAY_TOKEN = $old }
    $S.Secret = ''
  }
}

function Print-StatusSummary {
  $st = ''
  try { $st = ((Invoke-Native 'openclaw' @('node', 'status')).Out -join ' ').Trim() -replace '\s+', ' ' } catch { }
  Log "Dienst (lokal): $st"
  Log "Gateway-Freigabe: nicht lokal pruefbar -- auf dem Gateway: openclaw nodes status / openclaw nodes describe --node <name>."
  if ($S.Mode -eq 'join') {
    Log "Konnektivitaet: durch 'openclaw connect' ausgeloest (erster Hello); auf dem Gateway gegenpruefen."
  } else {
    Log "Konnektivitaet: Freigabe steht aus (Geraet + Surface auf dem Gateway bestaetigen)."
  }
}

function Print-NextSteps {
  [Console]::Error.WriteLine("")
  [Console]::Error.WriteLine("[enroll] ---------------------------------------------------------------")
  [Console]::Error.WriteLine("[enroll] Geraet '$($S.DisplayName)' Enrollment (Pfad: $($S.Mode), Endpoint: $($S.EpOrigin)).")
  if ($S.Mode -eq 'join') {
    [Console]::Error.WriteLine("[enroll] Keine Gateway-Freigabe noetig (Join-URL = Admin-Bootstrap).")
    [Console]::Error.WriteLine("[enroll] Auf dem Gateway pruefen:  openclaw nodes status")
    [Console]::Error.WriteLine("[enroll] Entfernen:               openclaw nodes remove --node <id|name|ip>")
  } else {
    [Console]::Error.WriteLine("[enroll] Naechste Schritte auf dem GATEWAY (pro Geraet manuell):")
    [Console]::Error.WriteLine("[enroll]   openclaw devices list")
    [Console]::Error.WriteLine("[enroll]   openclaw devices approve <deviceRequestId>")
    [Console]::Error.WriteLine("[enroll]   openclaw nodes pending")
    [Console]::Error.WriteLine("[enroll]   openclaw nodes approve <nodeRequestId>")
    [Console]::Error.WriteLine("[enroll]   openclaw nodes status")
    if ($S.ServiceResolved -eq 'yes') {
      [Console]::Error.WriteLine("[enroll] Hinweis: der geteilte Token liegt jetzt in der privaten Dienst-Datei;")
      [Console]::Error.WriteLine("[enroll] das Entfernen des Nodes rotiert ihn NICHT.")
    }
  }
  [Console]::Error.WriteLine("[enroll] Logins pro Geraet (nicht automatisiert): codex login, claude /login, opencode auth login.")
  [Console]::Error.WriteLine("[enroll] ---------------------------------------------------------------")
}

# ---- Node surface: codex plugin, CLI PATH, verification ----
function Get-CodexPluginState {
  try {
    $raw = (Invoke-Native 'openclaw' @('plugins', 'list', '--json')).Out -join "`n"
    if ($raw.Trim() -eq '') { return 'absent' }
    $j = $raw | ConvertFrom-Json
  } catch { return 'absent' }
  $plugins = Get-JsonProp $j 'plugins'
  if ($null -eq $plugins) { return 'absent' }
  foreach ($p in @($plugins)) {
    if ($null -ne $p -and ((Get-JsonProp $p 'id') -eq 'codex')) {
      if ((Get-JsonProp $p 'enabled') -eq $false) { return 'disabled' }
      return 'enabled'
    }
  }
  return 'absent'
}

function Ensure-CodexInAllow {
  $raw = ''
  $r0 = Invoke-Native 'openclaw' @('config', 'get', 'plugins.allow', '--json')
  if ($r0.Rc -ne 0) { return }
  $raw = ($r0.Out -join "`n").Trim()
  if ($raw -eq '') { return }
  $cur = $null
  try { $cur = $raw | ConvertFrom-Json } catch { return }
  if ($null -eq $cur) { return }
  $names = @($cur | ForEach-Object { [string]$_ })
  if ($names.Count -eq 0) { return }
  $has = $false
  foreach ($n in $names) { if ($n.ToLower() -eq 'codex') { $has = $true } }
  if ($has) { return }
  $add = @()
  foreach ($n in $names) { $add += $n }
  $add += 'codex'
  $uniq = @()
  foreach ($n in $add) { if ($uniq -notcontains $n) { $uniq += $n } }
  $json = '["' + ($uniq -join '","') + '"]'
  Warn "plugins.allow ist restriktiv und enthaelt 'codex' nicht -- ergaenze es."
  if ((Invoke-Native 'openclaw' @('config', 'set', 'plugins.allow', $json, '--strict-json')).Rc -ne 0) { Warn "plugins.allow konnte nicht ergaenzt werden -- 'codex' bitte manuell aufnehmen." }
}

function Ensure-CodexPlugin {
  if (-not (Test-Cmd 'openclaw')) { return $false }
  $st = Get-CodexPluginState
  if ($st -eq 'enabled') { Log "codex-Plugin ist auf dem Node aktiv."; return $true }
  if ($st -eq 'disabled') {
    Log "Aktiviere codex-Plugin auf dem Node (openclaw plugins enable codex) ..."
    if ((Invoke-Native 'openclaw' @('plugins', 'enable', 'codex')).Rc -ne 0) { Warn "openclaw plugins enable codex fehlgeschlagen." }
  } else {
    Log "codex-Plugin ist in diesem openclaw-Build nicht enthalten -- installiere das offizielle Plugin @openclaw/codex ..."
    if ((Invoke-Native 'openclaw' @('plugins', 'install', '@openclaw/codex')).Rc -ne 0) { Warn "Installation von @openclaw/codex fehlgeschlagen (Registry/Netz?)." }
  }
  Ensure-CodexInAllow
  $st = Get-CodexPluginState
  if ($st -eq 'enabled') {
    $S.SurfacePrepChanged = 'yes'
    Log "codex-Plugin aktiv -- codex.exec-server.stdio.v1 kann deklariert werden."
    return $true
  }
  if ($st -eq 'disabled') { Warn "codex-Plugin weiterhin deaktiviert (plugins.allow?) -- 'codex.exec-server.stdio.v1' wird fehlen."; return $false }
  Warn "codex-Plugin nicht verfuegbar -- 'codex.exec-server.stdio.v1' wird fehlen. Abhilfe: 'openclaw plugins install @openclaw/codex' auf dem Node."
  return $false
}

function Test-StandardPathVisible([string]$bin) {
  $c = Get-Command -Name $bin -ErrorAction SilentlyContinue
  if (-not $c) { return $false }
  $dir = Split-Path -Parent $c.Source
  $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  $user = [Environment]::GetEnvironmentVariable('Path', 'User')
  $all = @()
  if ($machine) { $all += ($machine -split ';') }
  if ($user) { $all += ($user -split ';') }
  foreach ($p in $all) {
    if ($p -and ($p.TrimEnd('\').ToLower() -eq $dir.TrimEnd('\').ToLower())) { return $true }
  }
  return $false
}

function Ensure-NodeCliPath([string]$bin) {
  if (-not (Test-Cmd $bin)) { Warn "'$bin' ist nicht installiert -- im Dienst-Kontext nicht aufloesbar."; return $false }
  if (Test-StandardPathVisible $bin) { Log "'$bin' ist bereits auf dem Standard-PATH sichtbar."; return $true }
  Warn "'$bin' liegt nicht im System-/Benutzer-PATH -- im Dienst-Kontext evtl. nicht aufloesbar. Bitte das npm-global-Verzeichnis in den PATH aufnehmen."
  return $false
}

function Invoke-NodePrepSurface {
  if ($S.WithExtraTools -ne 'yes') {
    Warn "Zusatz-Tools deaktiviert (--no-extra-tools): codex-Plugin und CLI-PATH werden NICHT vorbereitet;"
    Warn "die Codex-/Claude-Node-Surface bleibt unvollstaendig (kein codex.exec-server.stdio.v1)."
    return
  }
  if (-not (Test-Cmd 'openclaw')) { Warn "openclaw fehlt -- Node-Surface-Vorbereitung uebersprungen."; return }
  Log "--- Node-Surface vorbereiten (codex-Plugin + CLI-PATH) ---"
  [void](Ensure-CodexPlugin)
  [void](Ensure-NodeCliPath 'codex')
  [void](Ensure-NodeCliPath 'claude')
}

function Get-AdvertisedSurface {
  if ($S.FgLog -ne '' -and (Test-Path -LiteralPath $S.FgLog)) {
    try {
      $m = Select-String -LiteralPath $S.FgLog -Pattern 'node-host: advertised commands: (.*)$' -AllMatches -ErrorAction SilentlyContinue | Select-Object -Last 1
      if ($null -ne $m) { return $m.Matches[0].Groups[1].Value }
    } catch { }
  }
  return $null
}

function Invoke-NodeSurfaceVerify {
  Log "--- Node-Surface verifizieren (nach der Installation) ---"
  $surf = Get-AdvertisedSurface
  $codexCmd = 'unknown'
  $claudeCmd = 'unknown'
  if ($null -ne $surf -and $surf -ne '') {
    if ($surf.Contains('codex.exec-server.stdio.v1')) { $codexCmd = 'yes' } else { $codexCmd = 'no' }
    if ($surf.Contains('anthropic.claude.terminal.start.v1')) { $claudeCmd = 'yes' } else { $claudeCmd = 'no' }
    Log "Der Node deklariert (advertised commands): $surf"
    Log "Abgeleitete Caps: codex.exec-server=$codexCmd, claude-sessions=$claudeCmd."
  } else {
    Warn "Advertised-Surface-Zeile lokal nicht gefunden (Vordergrund-Log) -- pruefe die Voraussetzungen:"
    if ((Get-CodexPluginState) -eq 'enabled') { $codexCmd = 'yes-expected' } else { $codexCmd = 'no' }
    if (Test-StandardPathVisible 'claude') { $claudeCmd = 'yes-expected' } else { $claudeCmd = 'no' }
    Log "codex-Plugin aktiv: $codexCmd | claude im Standard-PATH: $claudeCmd"
  }
  if ($codexCmd -eq 'yes' -or $codexCmd -eq 'yes-expected') {
    Log "OK: codex.exec-server.stdio.v1 ist/sollte deklariert sein."
  } else {
    Warn "WARNUNG -- unvollstaendige Surface: codex.exec-server.stdio.v1 fehlt."
    Warn "  Ursache: codex-Plugin auf dem Node nicht aktiv/installiert."
    Warn "  Abhilfe: 'openclaw plugins install @openclaw/codex' (bzw. 'openclaw plugins enable codex'), dann neu deklarieren ('openclaw node restart' / --reconfigure)."
  }
  if ($claudeCmd -eq 'yes' -or $claudeCmd -eq 'yes-expected') {
    Log "OK: anthropic.claude.terminal.start.v1 (cap claude-sessions) ist/sollte deklariert sein."
  } elseif ($S.WithExtraTools -eq 'yes') {
    Warn "WARNUNG -- claude-sessions fehlt trotz Extra-Tools: 'claude' ist im Dienst-Kontext nicht aufloesbar."
    Warn "  Abhilfe: 'claude' installieren/reparieren (npm i -g @anthropic-ai/claude-code), PATH pruefen, dann neu deklarieren."
  } else {
    Warn "Hinweis: claude-sessions wird nicht deklariert (--no-extra-tools, kein claude installiert)."
  }
  Log "Gateway-Seite (main/Operator) -- autoritative Deklaration und Freigabe:"
  Log "  openclaw nodes status"
  Log "  openclaw nodes describe --node <name-oder-id>   # muss 'codex.exec-server.stdio.v1' zeigen"
  Log "  Bei Surface-Erweiterung: openclaw nodes pending && openclaw nodes approve <nodeRequestId>"
}

function Resolve-ServiceMode {
  if ($S.Service -eq 'auto') { $S.ServiceResolved = 'yes'; return }
  if ($S.Service -eq 'yes') { $S.ServiceResolved = 'yes'; return }
  $S.ServiceResolved = 'no'
}

function Invoke-Main {
  if ($S.DoTools -eq 'yes') { Install-Tools }
  if ($S.DoTools -eq 'yes' -or $S.DoEnroll -eq 'yes') {
    Invoke-TailscaleStage
    Invoke-ReachabilityStage
  }
  if ($S.DoEnroll -eq 'yes') {
    if (-not (Test-Cmd 'openclaw')) { Die "openclaw CLI nicht gefunden (zuerst --tools-only ausfuehren)." }
    Invoke-NodePrepSurface
    Resolve-ServiceMode
    if ($S.AllCommands -eq 'yes') { $S.ExpectSurface = 'all'; $S.ExpectCommands = '' }
    elseif ($S.Commands.Count -gt 0) { $S.ExpectSurface = 'list'; $S.ExpectCommands = ($S.Commands -join ',') }
    else { $S.ExpectSurface = 'none'; $S.ExpectCommands = '' }
    if ($S.Mode -eq 'token') { $S.ExpectAuthMode = 'env' } else { $S.ExpectAuthMode = 'device' }
    $S.ExpectService = $S.ServiceResolved
    $decision = Get-ExistingNodeDecision
    $d = [string]$decision['decision']
    if ($d -eq 'none') {
      Log "Kein bestehender Node gefunden -- frische Enrollment."
    } elseif ($d -eq 'skip') {
      Log "Passender, gesunder Node vorhanden -- ueberspringe Enrollment (kein Geheimnis noetig)."
      if ($S.SurfacePrepChanged -eq 'yes') {
        Warn "Surface-Vorbereitung hat den Node veraendert (codex-Plugin/PATH); der laufende Dienst deklariert das erst nach einem Neustart."
        Warn "Neu deklarieren: 'openclaw node restart' -- das aendert die Command-Surface (Gateway: 'openclaw nodes approve <id>')."
      }
      Print-NextSteps
      Log "$($script:Prog): Fertig."
      return
    } elseif (@('reconfigure', 'mismatch', 'unhealthy') -contains $d) {
      if ($S.Reconfigure -eq 'yes') {
        Log "Bestehender Node ($d) -- --reconfigure: Neuinstallation."
      } else {
        Die "Bestehender Node passt nicht/ist nicht gesund (${d}: $($decision | ConvertTo-Json -Compress)). Nur mit --reconfigure neu installieren."
      }
    } else {
      Die "Node-Zustand nicht bestimmbar (fail-closed): $($decision | ConvertTo-Json -Compress). Abbruch."
    }
    if ($S.AssumeYes -ne 'yes') {
      $a = Read-Confirm "[enroll] Dieses Geraet als Node von $($S.EpOrigin) anbinden? [j/N] "
      if (@('j', 'J', 'y', 'Y') -notcontains $a) { Die "Abgebrochen." }
    }
    Read-SecretValue
    $S.SurfaceT0 = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')
    if ($S.Mode -eq 'join') {
      Invoke-EnrollJoin
    } else {
      if ($S.Secret -match '^(https?://|oc-pair://|openclaw-node://)') {
        Die "Eingabe sieht nach Join-Ziel aus. Nutze --mode join (Default)."
      }
      Invoke-EnrollToken
    }
    $S.Secret = ''
    Print-StatusSummary
    Invoke-NodeSurfaceVerify
    Print-NextSteps
  }
  Log "$($script:Prog): Fertig."
}

# ---- Entry point: clean error text, non-zero exit code, window stays open ----
try {
  Invoke-ArgParse $args
  if (-not $script:StopAfterParse) { Invoke-Main }
} catch {
  if ($_.Exception.Message -ne 'ENROLL_DIE') {
    [Console]::Error.WriteLine("[enroll] FEHLER: $($_.Exception.Message)")
  }
  $host.SetShouldExit(1)
} finally {
  Invoke-Cleanup
}
