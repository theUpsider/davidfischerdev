#!/usr/bin/env bash
#
# node-enroll.sh -- enrol a fresh Linux device as an OpenClaw node of the 'Rupert'
# gateway (Simons server) and install the standard toolset in one step.
#
# SECRET BOUNDARY (honest -- there is NO "never on disk / never visible" promise):
#  * Tracing (set -x) is disabled as the FIRST executable action.
#  * Inherited credential variables (ENROLL_SECRET, OPENCLAW_GATEWAY_TOKEN, SECRET)
#    are refused BY PRESENCE before any subprocess starts.
#  * The enrollment secret is read hidden (read -rs) or from a private file
#    (--secret-file). --secret-file is READ BUT NOT DELETED (the file is retained).
#  * Join path (default): ONLY an HTTPS join URL of the exact form
#    https://<EP_HOST>[:<EP_PORT>]/j/<code> is accepted; its origin is checked
#    STRICTLY against the confirmed gateway endpoint BEFORE redemption. Setup codes,
#    oc-pair:// and openclaw-node:// links are REJECTED: their target gateway cannot
#    be bound before redemption. The CLI has NO expected-origin option (verified:
#    src/cli/connect-cli.ts -- only --all-commands/--commands/--discovery-url/
#    --display-name/--ephemeral/--service/--session-host/--target-file), so this
#    binding is enforced here in the wrapper. That is the documented boundary.
#    The secret is handed to 'openclaw connect --target-file <private 0600 file>';
#    the CLI reads and then REMOVES that private copy. It is not placed in argv and
#    it sits briefly on local disk (mode 0600) before the CLI removes it. A cleanup
#    trap (EXIT + INT/TERM/HUP) is registered up front so it never lingers.
#  * Token path (--mode token): the shared gateway token is passed ONLY to the one
#    'openclaw node ...' invocation via its environment. With --service the CLI
#    persists it to <stateDir>/node.systemd.env (mode 0600) so the service can
#    authenticate after reboot. Removing the node later does NOT rotate the token.
#    Evidence: src/daemon/systemd-service-files.ts:43 names node.systemd.env;
#    src/daemon/systemd-install.ts:335,446 publish it mode 0o600;
#    src/daemon/service-env.ts:290-298 and
#    src/commands/daemon-install-helpers.ts copy OPENCLAW_GATEWAY_TOKEN from file.
#    This is intentional CLI behaviour.
#  * Same-user processes and root can still observe a secret in a process
#    environment or memory.
#
# One authoritative gateway endpoint (--gateway-url, default
# https://wyse-5070-thin-client.tail83a750.ts.net). The reachability probe and the actual
# connection use the SAME scheme/host/port/TLS. LAN alternative: --lan
# (http://192.168.178.55:18789; Rupert's gateway currently binds loopback only, so --lan
# works once that is changed). A mismatch or a failed probe aborts.
#
# Paths: join (recommended) = admin-minted join URL -- it approves the device AND
# its first command surface. token = shared gateway token (explicit --mode token)
# -- needs a gateway device approval AND a separate surface approval.
#
set +x
set -Eeuo pipefail
umask 077

PROG="$(basename "$0")"
log()  { echo "[enroll] $*" >&2; }
warn() { echo "[enroll] WARN: $*" >&2; }
die()  { echo "[enroll] FEHLER: $*" >&2; exit 1; }
trap 'die "Abbruch in Zeile ${LINENO}"' ERR

# ---- Cleanup registered immediately (EXIT + signals): the private join dir never lingers ----
JOIN_DIR=""
cleanup() {
  if [ -n "$JOIN_DIR" ] && [ -d "$JOIN_DIR" ]; then rm -rf -- "$JOIN_DIR"; fi
  secret=""
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM HUP

# ---- Refuse inherited credential variables BY PRESENCE, before any subprocess ----
if [ -n "${ENROLL_SECRET+x}" ] || [ -n "${OPENCLAW_GATEWAY_TOKEN+x}" ] || [ -n "${SECRET+x}" ]; then
  die "Credential-Umgebungsvariablen sind gesetzt (ENROLL_SECRET/OPENCLAW_GATEWAY_TOKEN/SECRET). Vor dem Start entfernen (env -u ...); das Skript nutzt verdeckte Eingabe oder --secret-file."
fi
unset ENROLL_SECRET OPENCLAW_GATEWAY_TOKEN SECRET 2>/dev/null || true

# ---- Pins / Defaults (uebersteuerbar per env) ----
DEFAULT_OPENCLAW_VERSION="2026.12.14"
NVM_VERSION="v0.40.1"
NVM_INSTALL_SHA256="${ENROLL_NVM_INSTALL_SHA256:-abdb525ee9f5b48b34d8ed9fc67c6013fb0f659712e401ecd88ab989b3af8f53}"
NODE_ENGINE_RANGE_DEFAULT=">=24.16.0 <25 || >=26.1.0"
NODE_ENGINE_RANGE=""
DEFAULT_GATEWAY_URL="https://wyse-5070-thin-client.tail83a750.ts.net"
LAN_GATEWAY_URL="http://192.168.178.55:18789"

GATEWAY_URL="$DEFAULT_GATEWAY_URL"
DISPLAY_NAME="${ENROLL_DISPLAY_NAME:-$(hostname 2>/dev/null || echo device)}"
MODE="join"
SERVICE="auto"
SERVICE_RESOLVED=""
RECONFIGURE="no"
SESSION_HOST="yes"
SESSION_HOST_EXPLICIT="no"
DO_TOOLS="yes"
DO_ENROLL="yes"
WITH_EXTRA_TOOLS="yes"
ASSUME_YES="no"
OPENCLAW_VERSION="${ENROLL_OPENCLAW_VERSION:-$DEFAULT_OPENCLAW_VERSION}"
TOOL_FORCE="${ENROLL_TOOL_FORCE:-0}"
SKIP_TAILSCALE="no"
TAILSCALE_WAIT="${ENROLL_TAILSCALE_WAIT:-600}"
SERVICE_WAIT="${ENROLL_SERVICE_WAIT:-90}"
case "$SERVICE_WAIT" in ''|*[!0-9]*) SERVICE_WAIT=90 ;; esac
ALL_COMMANDS="yes"
ALL_COMMANDS_EXPLICIT="no"
SURFACE_PREP_CHANGED="no"
FG_LOG=""
SURFACE_T0=""
SECRET_FILE=""
CHECK_REACH="yes"
CHECK_REACH_REASON=""
NEEDS_TAILNET="no"
EXPECT_SERVICE=""
EXPECT_SURFACE=""
EXPECT_COMMANDS=""
EXPECT_AUTH_MODE=""
COMMANDS=()
secret=""

usage() {
  cat <<'EOF'
node-enroll.sh -- enrol this Linux device as an OpenClaw node of the 'Rupert' gateway
(Simons server on the Wyse 5070).

Usage: node-enroll.sh [options]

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
  --display-name NAME      Node name (default: hostname)
  --service                Install as a background user service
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
ENROLL_TAILSCALE_WAIT, ENROLL_NVM_INSTALL_SHA256,
ENROLL_SERVICE_WAIT (Sekunden auf den Node-Dienst, Default 90).

Piped one-liner (e.g. 'curl -fsSL <url> | bash'): when stdin is not a TTY the
confirmation, secret and sudo password prompts read the controlling terminal
/dev/tty, NOT the piped script text. With no terminal available the script aborts
with guidance;
for a fully non-interactive run pass --yes and --secret-file <path>.

The confirmed gateway endpoint is the DEFAULT_GATEWAY_URL (or --gateway-url). The
join URL is bound to exactly that origin before redemption; anything else aborts.
EOF
}

need2() { [ "$#" -ge 2 ] || die "Option $1 braucht einen Wert."; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --mode)            need2 "$@"; MODE="$2"; shift 2 ;;
    --mode=*)          MODE="$(printf '%s' "$1" | cut -d= -f2-)"; shift ;;
    --secret-file)     need2 "$@"; SECRET_FILE="$2"; shift 2 ;;
    --secret-file=*)   SECRET_FILE="$(printf '%s' "$1" | cut -d= -f2-)"; shift ;;
    --display-name)    need2 "$@"; DISPLAY_NAME="$2"; shift 2 ;;
    --display-name=*)  DISPLAY_NAME="$(printf '%s' "$1" | cut -d= -f2-)"; shift ;;
    --service)         SERVICE="yes"; shift ;;
    --no-service)      SERVICE="no"; shift ;;
    --reconfigure)     RECONFIGURE="yes"; shift ;;
    --session-host)    SESSION_HOST="yes"; SESSION_HOST_EXPLICIT="yes"; shift ;;
    --no-session-host) SESSION_HOST="no"; shift ;;
    --gateway-url)     need2 "$@"; GATEWAY_URL="$2"; shift 2 ;;
    --gateway-url=*)   GATEWAY_URL="$(printf '%s' "$1" | cut -d= -f2-)"; shift ;;
    --lan)             GATEWAY_URL="$LAN_GATEWAY_URL"; shift ;;
    --no-reachability-check) CHECK_REACH="no"; CHECK_REACH_REASON="explizit per --no-reachability-check"; shift ;;
    --openclaw-version)   need2 "$@"; OPENCLAW_VERSION="$2"; shift 2 ;;
    --openclaw-version=*) OPENCLAW_VERSION="$(printf '%s' "$1" | cut -d= -f2-)"; shift ;;
    --with-extra-tools) WITH_EXTRA_TOOLS="yes"; shift ;;
    --no-extra-tools)  WITH_EXTRA_TOOLS="no"; shift ;;
    --tools-only)      DO_ENROLL="no"; shift ;;
    --enroll-only)     DO_TOOLS="no"; shift ;;
    --commands)        need2 "$@"; COMMANDS+=("$2"); ALL_COMMANDS="no"; shift 2 ;;
    --commands=*)      COMMANDS+=("$(printf '%s' "$1" | cut -d= -f2-)"); ALL_COMMANDS="no"; shift ;;
    --all-commands)    ALL_COMMANDS="yes"; ALL_COMMANDS_EXPLICIT="yes"; shift ;;
    --safe-commands)   ALL_COMMANDS="no"; ALL_COMMANDS_EXPLICIT="no"; shift ;;
    --skip-tailscale)  SKIP_TAILSCALE="yes"; shift ;;
    --tailscale-wait)  need2 "$@"; TAILSCALE_WAIT="$2"; shift 2 ;;
    --tailscale-wait=*) TAILSCALE_WAIT="$(printf '%s' "$1" | cut -d= -f2-)"; shift ;;
    --yes|-y)          ASSUME_YES="yes"; shift ;;
    -h|--help)         usage; exit 0 ;;
    *) die "Unbekannte Option: $1 (siehe --help)" ;;
  esac
done

# ---- Fruehe, harte Ablehnungen ----
[ "$(uname -s)" = "Linux" ] || die "Nur Linux wird unterstuetzt (gefunden: $(uname -s))."
if [ "$(id -u)" -eq 0 ]; then
  die "Nicht als root ausfuehren. Bitte als normaler Nutzer starten; das Skript hebt einzelne Paketmanager-Schritte selbst per sudo an."
fi
case "$MODE" in join|token) ;; *) die "--mode muss join oder token sein (erhalten: $MODE).";; esac
[ -n "$DISPLAY_NAME" ] || die "--display-name darf nicht leer sein."
case "$TAILSCALE_WAIT" in ''|*[!0-9]*) die "--tailscale-wait muss eine Sekundenzahl sein.";; esac
if [ "$ALL_COMMANDS_EXPLICIT" = "yes" ] && [ "${#COMMANDS[@]}" -gt 0 ]; then
  die "--all-commands und --commands schliessen sich aus."
fi
if [ "$MODE" = "token" ] && [ "$SESSION_HOST" = "yes" ]; then
  if [ "$SESSION_HOST_EXPLICIT" = "yes" ]; then
    die "--session-host ist im Token-Modus nicht unterstuetzt (bewusst: kein stilles Ignorieren)."
  fi
  warn "Token-Modus: Session-Hosting wird nicht unterstuetzt -- SESSION_HOST=no (der Default 'yes' gilt fuer den Join-Pfad)."
  SESSION_HOST="no"
fi

# ---- Endpoint (ein autoritativer Host/Port/TLS) ----
EP_SCHEME=""; EP_HOST=""; EP_PORT=""; EP_TLS=""; EP_ORIGIN=""
parse_gateway_url() {
  local url="$1" rest
  case "$url" in
    https://*|wss://*) EP_SCHEME="https"; EP_TLS="yes" ;;
    http://*|ws://*)   EP_SCHEME="http";  EP_TLS="no"  ;;
    *) die "Ungueltige --gateway-url '$url' (erwartet http(s)://...)." ;;
  esac
  rest="${url#*://}"
  rest="${rest%%/*}"
  case "$rest" in
    *:*) EP_HOST="${rest%:*}"; EP_PORT="${rest##*:}" ;;
    *)   EP_HOST="$rest"
         if [ "$EP_TLS" = yes ]; then EP_PORT=443; else EP_PORT=80; fi ;;
  esac
  [ -n "$EP_HOST" ] || die "Kein Host in --gateway-url '$url'."
  case "$EP_PORT" in ''|*[!0-9]*) die "Ungueltiger Port in --gateway-url '$url'." ;; esac
  EP_ORIGIN="$EP_SCHEME://$EP_HOST:$EP_PORT"
}
parse_gateway_url "$GATEWAY_URL"
case "$EP_HOST" in *.ts.net) NEEDS_TAILNET="yes" ;; *) NEEDS_TAILNET="no" ;; esac
log "Endpoint: $EP_ORIGIN (TLS=$EP_TLS, Port=$EP_PORT, Tailnet=$NEEDS_TAILNET)."

# ---- kleine Helfer ----
have_timeout() { command -v timeout >/dev/null 2>&1; }
with_timeout() { local b="$1"; shift; if have_timeout; then timeout "$b" "$@"; else "$@"; fi; }
lc() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }

json_scalar() {
  local key="$1" data
  data="$(cat)"
  [ -n "$data" ] || return 0
  if command -v node >/dev/null 2>&1; then
    node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{let v=JSON.parse(s);for(const k of process.argv[1].split(".")){v=(v==null?undefined:v[k]);}if(v!==undefined&&v!==null&&typeof v!=="object")process.stdout.write(String(v));}catch(e){}});' "$key" <<<"$data"
  fi
}

# ---- sudo / Privilegien / systemd ----
have_sudo() { command -v sudo >/dev/null 2>&1; }
sudo_preflight() {
  command -v sudo >/dev/null 2>&1 || return 1
  if sudo -n true >/dev/null 2>&1; then return 0; fi
  if ! { : </dev/tty; } 2>/dev/null; then
    die "sudo benoetigt ein Passwort, aber kein Terminal (/dev/tty) verfuegbar (gepiptes/umgeleitetes stdin ohne TTY). Bitte passwortloses sudo einrichten oder die fehlenden Pakete manuell installieren."
  fi
  log "sudo benoetigt ein Passwort -- bitte jetzt ins Terminal eingeben:"
  sudo -v </dev/tty || return 1
}
as_root() { sudo "$@"; }

have_systemd() {
  if [ ! -d /run/systemd/system ]; then return 1; fi
  if ! command -v systemctl >/dev/null 2>&1; then return 1; fi
  systemctl --user show-environment >/dev/null 2>&1
}
linger_enabled() {
  command -v loginctl >/dev/null 2>&1 || return 1
  local v
  v="$(loginctl show-user "$(id -un)" -p Linger 2>/dev/null)" || return 1
  case "$v" in *Linger=yes*) return 0 ;; *) return 1 ;; esac
}

# ---- Tailscale ----
ts_present() { command -v tailscale >/dev/null 2>&1; }
ts_state()   { local b="${1:-5}"; with_timeout "$b" tailscale status --json 2>/dev/null | json_scalar BackendState || true; }
ts_ip()      { local b="${1:-5}"; with_timeout "$b" tailscale ip 2>/dev/null | head -1 || true; }
ts_connected() {
  ts_present || return 1
  [ "$(ts_state 5)" = "Running" ] || return 1
  [ -n "$(ts_ip 5)" ]
}

# Transport probe ONLY (distinct from authenticated gateway connectivity).
reachable() {
  command -v curl >/dev/null 2>&1 || return 1
  local b="${1:-8}" code
  code="$(with_timeout "$((b+2))" curl -sS -m "$b" -o /dev/null -w '%{http_code}' "$EP_ORIGIN" 2>/dev/null)" || return 1
  [ -n "$code" ] || return 1
  [ "$code" != "000" ] || return 1
  printf '%s' "$code"
}

# ---- PATH / nvm (nvm nur bei Tool-Installation sourcen) ----
ensure_path() {
  local with_nvm="${1:-yes}"
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
  esac
  if [ "$with_nvm" = yes ] && [ -s "$HOME/.nvm/nvm.sh" ]; then
    export NVM_DIR="$HOME/.nvm"
    # shellcheck disable=SC1091
    . "$HOME/.nvm/nvm.sh"
  fi
}
ensure_path no

# ---- Node-Engine-Aufloesung ----
resolve_engine_range() {
  local r=""
  if command -v npm >/dev/null 2>&1; then
    r="$(npm view "openclaw@$OPENCLAW_VERSION" engines.node 2>/dev/null | tr -d '"')" || r=""
  fi
  if [ -n "$r" ]; then
    NODE_ENGINE_RANGE="$r"
    log "Engine-Range von openclaw@$OPENCLAW_VERSION: $NODE_ENGINE_RANGE"
  else
    NODE_ENGINE_RANGE="$NODE_ENGINE_RANGE_DEFAULT"
    warn "Engine-Range von openclaw@$OPENCLAW_VERSION nicht abrufbar -- nutze Default '$NODE_ENGINE_RANGE_DEFAULT'."
  fi
}

node_ok() {
  command -v node >/dev/null 2>&1 || return 1
  local v range
  v="$(node -v 2>/dev/null)" || return 1
  v="${v#v}"
  range="$NODE_ENGINE_RANGE"
  [ -n "$range" ] || range="$NODE_ENGINE_RANGE_DEFAULT"
  node -e 'const V=process.argv[1].split(".").map(Number);const cmp=(a,b)=>{for(let i=0;i<3;i++){const x=a[i],y=b[i];if(x!==y)return x<y?-1:1;}return 0;};const one=(r)=>{for(const p of r.split(" ")){const q=p.trim();if(!q)continue;const m=/^(>=|<=|>|<|=)?([0-9]+)([.]([0-9]+))?([.]([0-9]+))?$/.exec(q);if(!m)return null;const t=[Number(m[2]),Number(m[3]||0),Number(m[4]||0)];const c=cmp(V,t);const op=m[1]||"=";if((op===">="&&c<0)||(op==="<="&&c>0)||(op===">"&&c<=0)||(op==="<"&&c>=0)||(op==="="&&c!==0))return false;}return true;};const alts=process.argv[2].split("||").map(one);process.exit(alts.some(x=>x===true)?0:1);' "$v" "$range" 2>/dev/null
}

install_node() {
  if node_ok; then log "Node.js $(node -v) erfuellt '$NODE_ENGINE_RANGE'."; return 0; fi
  log "Node.js fehlt/passt nicht -- installiere via nvm ($NVM_VERSION)."
  if [ ! -s "$HOME/.nvm/nvm.sh" ]; then
    command -v curl >/dev/null 2>&1 || die "curl fehlt -- bitte zuerst installieren."
    local tmpd f got
    tmpd="$(mktemp -d)"
    f="$tmpd/nvm-install.sh"
    curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh" -o "$f" || die "nvm-Installer-Download fehlgeschlagen."
    got="$(sha256sum "$f" | cut -d' ' -f1)"
    [ "$got" = "$NVM_INSTALL_SHA256" ] || die "nvm-Installer-Pruefsumme weicht ab (erwartet $NVM_INSTALL_SHA256, bekam $got). Abbruch."
    bash "$f" || die "nvm-Installation fehlgeschlagen."
    rm -rf "$tmpd"
  fi
  export NVM_DIR="$HOME/.nvm"
  # shellcheck disable=SC1091
  . "$HOME/.nvm/nvm.sh"
  nvm install --lts || die "nvm install --lts fehlgeschlagen."
  if ! node_ok; then
    warn "LTS-Node $(node -v) passt nicht zu '$NODE_ENGINE_RANGE' -- versuche 26."
    nvm install 26 || die "nvm install 26 fehlgeschlagen."
  fi
  node_ok || die "Keine Node-Version erfuellt '$NODE_ENGINE_RANGE'."
  local cur
  cur="$(node -v)"
  if [ "$(nvm current 2>/dev/null || true)" != "$cur" ]; then
    nvm alias default "$cur" >/dev/null || die "nvm alias default fehlgeschlagen."
  fi
  log "Node.js $cur installiert (Engine-Range erfuellt)."
}

install_system_deps() {
  local want=()
  command -v git  >/dev/null 2>&1 || want+=(git)
  command -v gh   >/dev/null 2>&1 || want+=(gh)
  command -v curl >/dev/null 2>&1 || want+=(curl)
  if command -v dpkg >/dev/null 2>&1; then
    dpkg -s libatomic1      >/dev/null 2>&1 || want+=(libatomic1)
    dpkg -s ca-certificates >/dev/null 2>&1 || want+=(ca-certificates)
  fi
  [ "${#want[@]}" -gt 0 ] || { log "git/gh/curl vorhanden."; return 0; }
  command -v apt-get >/dev/null 2>&1 || die "Pakete fehlen (${want[*]}) und apt-get ist nicht verfuegbar -- bitte manuell installieren."
  log "Installiere Systempakete: ${want[*]}"
  sudo_preflight || die "sudo nicht verfuegbar -- Pakete (${want[*]}) nicht installierbar."
  as_root apt-get update -qq || die "apt-get update fehlgeschlagen."
  as_root apt-get install -y -qq "${want[@]}" || die "Paketinstallation fehlgeschlagen: ${want[*]}"
}

pkg_bin() {
  case "$1" in
    openclaw@*) echo openclaw ;;
    @openai/codex) echo codex ;;
    @anthropic-ai/claude-code) echo claude ;;
    opencode-ai) echo opencode ;;
    oh-my-opencode) echo oh-my-opencode ;;
    *) echo "" ;;
  esac
}
openclaw_version() { openclaw --version 2>/dev/null | awk '{print $2}'; }
npm_tool_present() {
  local pkg="$1" bin
  bin="$(pkg_bin "$pkg")"
  [ -n "$bin" ] || return 1
  command -v "$bin" >/dev/null 2>&1 || return 1
  case "$pkg" in
    openclaw@*)
      local want have
      want="${pkg#openclaw@}"
      have="$(openclaw_version)" || have=""
      [ "$have" = "$want" ] || return 1 ;;
  esac
  return 0
}
install_npm_tools() {
  local pkgs=("openclaw@$OPENCLAW_VERSION")
  if [ "$WITH_EXTRA_TOOLS" = "yes" ]; then
    pkgs+=("@openai/codex" "@anthropic-ai/claude-code" "opencode-ai" "oh-my-opencode")
  fi
  local p failed=()
  for p in "${pkgs[@]}"; do
    if [ "$TOOL_FORCE" != "1" ] && npm_tool_present "$p"; then
      log "vorhanden: $p"; continue
    fi
    log "installiere: $p"
    npm install -g --no-fund --no-audit "$p" || failed+=("$p")
  done
  if [ "${#failed[@]}" -gt 0 ]; then
    die "npm-Installation fehlgeschlagen: ${failed[*]}"
  fi
}

install_tools() {
  log "--- Tools installieren ---"
  install_system_deps
  resolve_engine_range
  install_node
  ensure_path yes
  command -v npm >/dev/null 2>&1 || die "npm nicht gefunden."
  install_npm_tools
  ensure_path yes
  local missing=() b
  for b in node npm git gh openclaw; do
    command -v "$b" >/dev/null 2>&1 || missing+=("$b")
  done
  if [ "$WITH_EXTRA_TOOLS" = "yes" ]; then
    for b in codex claude opencode oh-my-opencode; do
      command -v "$b" >/dev/null 2>&1 || missing+=("$b")
    done
  fi
  if [ "${#missing[@]}" -gt 0 ]; then
    die "Pflicht-Tools fehlen nach der Installation: ${missing[*]}"
  fi
  local ov
  ov="$(openclaw_version)"
  [ "$ov" = "$OPENCLAW_VERSION" ] || die "openclaw-Version '$ov' != gewuenscht '$OPENCLAW_VERSION'."
  log "--- Tool-Uebersicht (exakte Versionen) ---"
  for b in node npm git gh openclaw; do
    printf '%s\n' "[enroll]  OK    $b -> $("$b" --version 2>/dev/null | head -1 || true)" >&2
  done
  if [ "$WITH_EXTRA_TOOLS" = "yes" ]; then
    for b in codex claude opencode oh-my-opencode; do
      printf '%s\n' "[enroll]  OK    $b -> $("$b" --version 2>/dev/null | head -1 || true)" >&2
    done
  else
    log "Zusatz-Tools (codex/claude/opencode/oh-my-opencode) nicht installiert (nur mit --with-extra-tools)."
  fi
  if ts_present; then
    printf '%s\n' "[enroll]  OK    tailscale -> $(tailscale version 2>/dev/null | head -1 || true)" >&2
  else
    printf '%s\n' "[enroll]  FEHLT tailscale" >&2
  fi
}

# ---- Tailscale-Installation (signierte Vendor-Pakete, gestaged) ----
install_tailscale() {
  if ts_present; then log "Tailscale vorhanden: $(tailscale version 2>/dev/null | head -1 || true)"; return 0; fi
  command -v apt-get >/dev/null 2>&1 || die "Tailscale fehlt und apt-get ist nicht verfuegbar -- bitte manuell installieren."
  local distro="" codename=""
  if [ -r /etc/os-release ]; then
    distro="$(. /etc/os-release && echo "${ID:-}")"
    codename="$(. /etc/os-release && echo "${VERSION_CODENAME:-}")"
  fi
  case "$distro" in
    ubuntu|debian) ;;
    *) die "Tailscale-Repo: Distribution '$distro' nicht unterstuetzt -- bitte manuell installieren." ;;
  esac
  [ -n "$codename" ] || die "Tailscale-Repo: Codename nicht ermittelbar -- bitte manuell installieren."
  command -v curl >/dev/null 2>&1 || die "curl fehlt -- Tailscale-Repo nicht einrichtbar."
  sudo_preflight || die "sudo nicht verfuegbar -- Tailscale nicht installierbar."
  log "Lade signiertes Tailscale-apt-Repo ($distro/$codename) vollstaendig, dann privilegiert installieren ..."
  local tmpd kf lf kb lb ts
  tmpd="$(mktemp -d)"; kf="$tmpd/keyring.gpg"; lf="$tmpd/tailscale.list"
  curl -fsSL "https://pkgs.tailscale.com/stable/$distro/$codename.noarmor.gpg" -o "$kf" || { rm -rf "$tmpd"; die "Tailscale-Keyring-Download fehlgeschlagen."; }
  curl -fsSL "https://pkgs.tailscale.com/stable/$distro/$codename.tailscale-keyring.list" -o "$lf" || { rm -rf "$tmpd"; die "Tailscale-Repo-Liste-Download fehlgeschlagen."; }
  [ -s "$kf" ] || { rm -rf "$tmpd"; die "Tailscale-Keyring leer."; }
  [ -s "$lf" ] || { rm -rf "$tmpd"; die "Tailscale-Repo-Liste leer."; }
  kb=/usr/share/keyrings/tailscale-archive-keyring.gpg
  lb=/etc/apt/sources.list.d/tailscale.list
  ts="$(date +%s)"
  if [ -e "$kb" ]; then as_root cp -a "$kb" "$kb.bak-enroll-$ts" || die "Backup bestehender Keyring fehlgeschlagen."; fi
  if [ -e "$lb" ]; then as_root cp -a "$lb" "$lb.bak-enroll-$ts" || die "Backup bestehender Sources-Liste fehlgeschlagen."; fi
  as_root install -m 0644 -o root -g root "$kf" "$kb" || { rm -rf "$tmpd"; die "Tailscale-Keyring konnte nicht gesetzt werden."; }
  as_root install -m 0644 -o root -g root "$lf" "$lb" || { rm -rf "$tmpd"; die "Tailscale-Repo-Liste konnte nicht gesetzt werden."; }
  rm -rf "$tmpd"
  as_root apt-get update -qq || die "apt-get update (Tailscale-Repo) fehlgeschlagen."
  as_root apt-get install -y -qq tailscale || die "Tailscale-Paketinstallation fehlgeschlagen."
  ts_present || die "Tailscale nach Installation nicht gefunden."
  log "Tailscale installiert: $(tailscale version 2>/dev/null | head -1 || true)"
}

tailscale_stage() {
  log "--- Tailscale ---"
  if [ "$SKIP_TAILSCALE" = "yes" ]; then
    warn "Tailscale-Stufe uebersprungen (--skip-tailscale)."
    return 0
  fi
  if [ "$NEEDS_TAILNET" != "yes" ]; then
    log "Kein Tailnet-Host ($EP_HOST) -- Tailscale-Stufe nicht erforderlich."
    return 0
  fi
  install_tailscale
  if ts_connected; then
    log "Tailscale verbunden: $(ts_ip 5)"
    return 0
  fi
  log "Tailscale ist nicht eingeloggt/verbunden."
  log "Bitte in einem ZWEITEN Terminal dieses Geraets ausfuehren (blockiert dieses Skript nicht):"
  log "    sudo tailscale up"
  log "und die Browser-Anmeldung abschliessen. Harte Deadline: ${TAILSCALE_WAIT}s ..."
  local deadline now left
  deadline=$(( $(date +%s) + TAILSCALE_WAIT ))
  while :; do
    if ts_connected; then
      log "Tailscale verbunden: $(ts_ip 5)"
      return 0
    fi
    now="$(date +%s)"
    [ "$now" -lt "$deadline" ] || break
    left=$(( deadline - now ))
    [ "$left" -gt 5 ] && left=5
    sleep "$left"
  done
  die "Timeout: Tailscale nach ${TAILSCALE_WAIT}s nicht verbunden. Abbruch. LAN-Betrieb: --lan; oder --skip-tailscale --no-reachability-check."
}

reachability_stage() {
  if [ "$CHECK_REACH" != "yes" ]; then
    warn "Erreichbarkeitsprobe uebersprungen ($CHECK_REACH_REASON)."
    return 0
  fi
  if [ "$NEEDS_TAILNET" = "yes" ]; then
    ts_connected || die "Tailnet nicht verbunden -- $EP_ORIGIN nicht pruefbar. Erst 'sudo tailscale up', oder --lan / --no-reachability-check."
  fi
  local code
  if code="$(reachable 8)"; then
    log "Transport erreichbar: $EP_ORIGIN (HTTP $code)."
    log "Hinweis: das belegt nur die Transportstrecke, NICHT die authentifizierte Gateway-Konnektivitaet."
  else
    die "Transport NICHT erreichbar: $EP_ORIGIN. Kein stiller Weiterlauf. LAN: --lan; oder --no-reachability-check."
  fi
}

# ---- bestehende Node pruefen: strukturiert, fail-closed, exakter Vergleich ----
existing_node_decision() {
  local d sfile ifile s_rc i_rc
  d="$(mktemp -d)"; chmod 700 "$d"
  sfile="$d/status.json"; ifile="$d/id.json"
  s_rc=0; openclaw node status --json >"$sfile" 2>/dev/null || s_rc=$?
  i_rc=0; openclaw node identity --json >"$ifile" 2>/dev/null || i_rc=$?
  EXPECT_HOST="$EP_HOST" EXPECT_PORT="$EP_PORT" EXPECT_TLS="$EP_TLS" EXPECT_SERVICE="$EXPECT_SERVICE" EXPECT_SURFACE="$EXPECT_SURFACE" EXPECT_COMMANDS="$EXPECT_COMMANDS" EXPECT_AUTH_MODE="$EXPECT_AUTH_MODE" EXPECT_DISPLAY="$DISPLAY_NAME" NODE_ENROLL_SFILE="$sfile" NODE_ENROLL_IFILE="$ifile" NODE_ENROLL_SRC="$s_rc" NODE_ENROLL_IRC="$i_rc" node -e 'const fs=require("fs");const rd=(p)=>{try{return JSON.parse(fs.readFileSync(p,"utf8"))}catch(e){return null}};const status=rd(process.env.NODE_ENROLL_SFILE);const ident=rd(process.env.NODE_ENROLL_IFILE);const sRc=Number(process.env.NODE_ENROLL_SRC);const iRc=Number(process.env.NODE_ENROLL_IRC);const out=(o)=>{process.stdout.write(JSON.stringify(o))};let idState="unknown";if(iRc===0){if(ident&&ident.ok===true&&ident.deviceId){idState="present"}else{idState="unknown"}}else if(ident&&ident.ok===false&&ident.error&&ident.error.type==="cli_error"){idState="absent"}else{idState="unknown"};if(sRc!==0||!status||typeof status!=="object"||!status.service){out({decision:"unknown",idState,reason:"status-unreadable"});process.exit(0)}const svc=status.service;const loaded=svc.loaded===true;const cmd=svc.command;const args=(cmd&&Array.isArray(cmd.programArguments))?cmd.programArguments:[];const rt=svc.runtime||{};const running=(String(rt.status||"")==="running")&&(rt.missingUnit!==true);if(idState==="absent"&&!running){out({decision:"none",idState,reason:"no-identity-service-not-running"});process.exit(0)}if(!loaded){out({decision:(idState==="absent"?"none":"reconfigure"),idState,reason:"service-not-loaded"});process.exit(0)}const val=(n)=>{const i=args.indexOf(n);return i>=0?args[i+1]:undefined};const has=(n)=>args.indexOf(n)>=0;const host=String(val("--host")||"").toLowerCase();const port=String(val("--port")||"");const tls=has("--no-tls")?false:(has("--tls")||has("--tls-fingerprint")?true:null);const disp=String(val("--display-name")||"");const surface=has("--all-commands")?"all":(has("--commands")?"list":"none");const cmds=has("--commands")?String(val("--commands")||"").split(",").filter(Boolean).sort():[];const authEnv=has("--auth-from-env")?"env":"device";const exp={host:String(process.env.EXPECT_HOST||"").toLowerCase(),port:String(process.env.EXPECT_PORT||""),svc:process.env.EXPECT_SERVICE==="yes",surface:process.env.EXPECT_SURFACE||"none",commands:String(process.env.EXPECT_COMMANDS||"").split(",").filter(Boolean).sort(),auth:process.env.EXPECT_AUTH_MODE||"device",display:String(process.env.EXPECT_DISPLAY||"")};const etls=process.env.EXPECT_TLS==="yes";const problems=[];if(!exp.svc){problems.push("service-mode")}if(host!==exp.host){problems.push("host")}if(port!==exp.port){problems.push("port")}if(tls!==etls){problems.push("tls")}if(disp!==""&&disp!==exp.display){problems.push("display-name")}if(surface!==exp.surface){problems.push("surface")}else if(surface==="list"&&cmds.join(",")!==exp.commands.join(",")){problems.push("commands")}if(authEnv!==exp.auth){problems.push("auth-mode")}if(problems.length>0){out({decision:"mismatch",idState,problems});process.exit(0)}if(!running){out({decision:"unhealthy",idState,rtStatus:String(rt.status||"")});process.exit(0)}out({decision:"skip",idState});process.exit(0);' >"$d/decision.json" 2>/dev/null || printf '%s' '{"decision":"unknown","reason":"decision-error"}' >"$d/decision.json"
  cat "$d/decision.json"
  rm -rf "$d"
}

# ---- Enrollment ----
private_tmpdir() {
  local base
  if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "${XDG_RUNTIME_DIR:-}" ]; then base="${XDG_RUNTIME_DIR:-}"
  elif [ -d /dev/shm ]; then base="/dev/shm"
  else base="${TMPDIR:-/tmp}"; fi
  local d
  d="$(mktemp -d "$base/enroll.XXXXXX")"
  chmod 700 "$d"
  printf '%s' "$d"
}

# Interactive prompt input source. When stdin is a real TTY, read stdin; when
# stdin is a pipe or file (e.g. 'curl -fsSL <url> | bash'), read the controlling
# terminal /dev/tty instead of consuming the piped script text; with no usable
# TTY at all, fail closed with guidance instead of hanging or mis-reading input.
prompt_read() {
  local var="$1"; shift
  if [ -t 0 ]; then
    IFS= read -r "$@" "${var?}"
  elif { : </dev/tty; } 2>/dev/null; then
    IFS= read -r "$@" "${var?}" </dev/tty
  else
    die "Keine interaktive Eingabe: stdin ist kein Terminal und /dev/tty ist nicht verfuegbar. Fuer einen nicht-interaktiven Lauf: --secret-file <pfad> (Datei-Eingabe) und --yes."
  fi
}

prompt_secret() {
  set +x

  if [ -n "$SECRET_FILE" ]; then
    [ -f "$SECRET_FILE" ] || die "--secret-file '$SECRET_FILE' ist keine regulaere Datei."
    [ -r "$SECRET_FILE" ] || die "--secret-file '$SECRET_FILE' ist nicht lesbar."
    local perm last2 g o
    perm="$(stat -c '%a' "$SECRET_FILE" 2>/dev/null || echo '')"
    last2="${perm: -2}"
    g="${last2:0:1}"; o="${last2:1:1}"
    case "$g$o" in *[4567]*) warn "--secret-file ist fuer Gruppe/Andere zugaenglich (Modus $perm)." ;; esac
    secret="$(tr -d '\n' < "$SECRET_FILE")"
    log "Geheimnis aus --secret-file gelesen (Datei bleibt erhalten)."
  else
    {
      echo "[enroll] Geheimnis einfuegen (Join-URL; geteilter Token nur mit --mode token)."
      echo "[enroll] Eingabe ist verborgen und landet nicht in History/Datei."
      printf '%s' "[enroll] Geheimnis: "
    } >&2
    prompt_read secret -s
    echo >&2
  fi
  [ -n "$secret" ] || die "Leeres Geheimnis."
}

# Strict, origin-bound join-target test. Sets JOIN_SCHEME/HOST/PORT/PATH. Unknown = fail.
JOIN_SCHEME=""; JOIN_HOST=""; JOIN_PORT=""
parse_join_url() {
  local url="$1" rest authority path code
  JOIN_SCHEME=""; JOIN_HOST=""; JOIN_PORT=""
  case "$url" in
    *"@"*|*"?"*|*"#"*) return 1 ;;
    *[[:space:]]*) return 1 ;;
  esac
  case "$url" in
    https://*) JOIN_SCHEME="https" ;;
    http://*) JOIN_SCHEME="http" ;;
    *) return 1 ;;
  esac
  rest="${url#*://}"
  case "$rest" in
    */*) authority="${rest%%/*}"; path="/${rest#*/}" ;;
    *) authority="$rest"; path="/" ;;
  esac
  [ -n "$authority" ] || return 1
  case "$authority" in
    *:*) JOIN_HOST="${authority%:*}"; JOIN_PORT="${authority##*:}" ;;
    *) JOIN_HOST="$authority"; if [ "$JOIN_SCHEME" = https ]; then JOIN_PORT=443; else JOIN_PORT=80; fi ;;
  esac
  [ -n "$JOIN_HOST" ] || return 1
  case "$JOIN_PORT" in ''|*[!0-9]*) return 1 ;; esac
  case "$path" in /j/*) : ;; *) return 1 ;; esac
  code="${path#/j/}"
  [ -n "$code" ] || return 1
  case "$code" in */*) return 1 ;; esac
  case "$code" in *[!A-Za-z0-9_-]*) return 1 ;; esac
  return 0
}

# One status read: prints ok, mismatch (a PRESENT host/port/TLS value differs) or a pending reason.
service_endpoint_state() {
  local d sfile rc res
  d="$(mktemp -d)"; chmod 700 "$d"; sfile="$d/s.json"
  rc=0; openclaw node status --json >"$sfile" 2>/dev/null || rc=$?
  res="status-unreadable"
  if [ "$rc" -eq 0 ]; then
    res="$(EXPECT_HOST="$EP_HOST" EXPECT_PORT="$EP_PORT" EXPECT_TLS="$EP_TLS" NODE_ENROLL_SFILE="$sfile" node -e 'const fs=require("fs");let st=null;try{st=JSON.parse(fs.readFileSync(process.env.NODE_ENROLL_SFILE,"utf8"))}catch(e){}const out=(x)=>{process.stdout.write(x);process.exit(0)};if(!st||!st.service)out("status-unreadable");const s=st.service;const a=(s.command&&Array.isArray(s.command.programArguments))?s.command.programArguments:[];const v=(n)=>{const i=a.indexOf(n);return i>=0?a[i+1]:undefined};const h=(n)=>a.indexOf(n)>=0;const host=v("--host"),port=v("--port");const tls=h("--no-tls")?false:(h("--tls")||h("--tls-fingerprint")?true:null);const eh=String(process.env.EXPECT_HOST||"").toLowerCase();const ep=String(process.env.EXPECT_PORT||"");const et=process.env.EXPECT_TLS==="yes";if((host!==undefined&&String(host).toLowerCase()!==eh)||(port!==undefined&&String(port)!==ep)||(tls!==null&&tls!==et))out("mismatch");if(host===undefined||port===undefined||tls===null)out("endpoint-unreadable");if(s.loaded!==true)out("not-loaded");const rt=s.runtime||{};if(String(rt.status||"")!=="running"||rt.missingUnit===true)out("service-not-running");out("ok");' 2>/dev/null)" || res="status-unreadable"
  fi
  rm -rf "$d"
  printf '%s' "$res"
}

# Wait for the freshly installed service. The join code is used up and the device is paired at
# this point, so ONLY a real endpoint contradiction removes the node. A slow or unreadable
# service stays installed and the script ends with an error and the next step.
confirm_node_service() {
  local start now state
  start="$(date +%s)"
  while :; do
    state="$(service_endpoint_state)"
    case "$state" in
      ok) log "Verbundener Endpoint = $EP_ORIGIN (Dienst-ProgramArguments verifiziert)."; return 0 ;;
      mismatch)
        openclaw node uninstall >/dev/null 2>&1 || die "Der Node-Dienst zeigt nicht auf $EP_ORIGIN, und 'openclaw node uninstall' ist fehlgeschlagen -- bitte manuell ausfuehren."
        die "Der Node-Dienst zeigt nicht auf $EP_ORIGIN -- Node wieder entfernt. Gateway-Eintrag ggf. mit 'openclaw nodes remove' bereinigen." ;;
    esac
    now="$(date +%s)"
    [ $((now - start)) -lt "$SERVICE_WAIT" ] || break
    log "Warte auf den Node-Dienst ($state, $((now - start))s von ${SERVICE_WAIT}s) ..."
    sleep 3
  done
  warn "Der Node-Dienst bleibt installiert; es wurde nichts entfernt. Das Geraet nicht neu anbinden."
  warn "Naechster Schritt: 'openclaw node status' pruefen, bei Bedarf 'openclaw node start'."
  warn "Danach auf dem Gateway pruefen: openclaw nodes status"
  die "Node-Dienst nach ${SERVICE_WAIT}s nicht als laufend auf $EP_ORIGIN bestaetigt ($state)."
}

verify_foreground_endpoint() {
  local logf="$1" url
  url="$(grep -oE 'gateway connected: [a-z]+://[^ ]+' "$logf" 2>/dev/null | tail -1 || true)"
  [ -n "$url" ] || { warn "Kein 'gateway connected'-Beleg im Vordergrund-Log gefunden."; return 1; }
  case "$url" in
    *"$EP_HOST"*) log "Vordergrund verbunden: $url"; return 0 ;;
    *) warn "Vordergrund verbunden mit '$url' -- erwartet $EP_ORIGIN."; return 1 ;;
  esac
}

enroll_join() {
  log "Join-Pfad: Join-URL (admin-gemintet -> erste Surface automatisch freigegeben)."
  parse_join_url "$secret" || die "Join-Ziel hat nicht die erwartete Form https://$EP_HOST:$EP_PORT/j/<code> (exaktes Schema/Host/Port/Pfad, keine userinfo/query/fragment). Setup-Codes/oc-pair/openclaw-node-Links werden abgelehnt (keine Origin-Bindung vor Einloesung moeglich)."
  if [ "$(lc "$JOIN_HOST")" != "$(lc "$EP_HOST")" ] || [ "$JOIN_PORT" != "$EP_PORT" ] || [ "$JOIN_SCHEME" != "$EP_SCHEME" ]; then
    die "Join-Ziel zeigt auf ${JOIN_SCHEME}://${JOIN_HOST}:${JOIN_PORT}, erwartet wird $EP_ORIGIN. Abbruch VOR Einloesung."
  fi
  log "Join-Ziel gegen $EP_ORIGIN gebunden. Trage Geheimnis in private Zieldatei (0600) ein ..."
  local dir target
  dir="$(private_tmpdir)"; JOIN_DIR="$dir"
  target="$dir/target"
  ( umask 077; printf '%s' "$secret" > "$target" ) || die "Private Zieldatei nicht schreibbar."
  chmod 600 "$target"
  local args=(connect --target-file "$target" --display-name "$DISPLAY_NAME")
  local c
  [ "$SESSION_HOST" = "yes" ] && args+=(--session-host)
  if [ "$ALL_COMMANDS" = "yes" ]; then
    args+=(--all-commands)
  elif [ "${#COMMANDS[@]}" -gt 0 ]; then
    for c in "${COMMANDS[@]}"; do args+=(--commands "$c"); done
  fi
  local svc="$SERVICE_RESOLVED"
  if [ "$svc" = "yes" ]; then args+=(--service); fi
  local logf="$dir/connect.log"
  FG_LOG="$logf"
  log "Starte openclaw connect ..."
  local rc=0
  if [ "$svc" = "yes" ]; then
    openclaw "${args[@]}" >"$logf" 2>&1 || rc=$?
    secret=""
    [ "$rc" -eq 0 ] || die "openclaw connect fehlgeschlagen (rc=$rc)."
    openclaw node start >/dev/null 2>&1 || true
    confirm_node_service
    if linger_enabled; then
      log "Linger aktiv -- Boot-Eignung: Dienst kann ohne Login starten (kein Beweis fuer pre-login-Konnektivitaet)."
    else
      warn "Linger ist aus: der Dienst startet erst nach einem Login. Aktivieren: sudo loginctl enable-linger $(id -un)"
    fi
  else
    openclaw "${args[@]}" 2>&1 | tee "$logf" || rc=$?
    secret=""
    [ "$rc" -eq 0 ] || die "openclaw connect fehlgeschlagen (rc=$rc)."
    verify_foreground_endpoint "$logf" || die "Vordergrund: verbundener Endpoint nicht als $EP_ORIGIN bestaetigt."
  fi
}

enroll_token() {
  warn "Token-Pfad: das geteilte Gateway-Geheimnis liegt danach auf diesem Geraet."
  warn "Mit --service legt die CLI es in <stateDir>/node.systemd.env (Modus 0600) ab; Entfernen des Nodes rotiert es NICHT."
  warn "Die Gateway-Seite muss Geraet + Command-Surface noch manuell freigeben."
  local svc="$SERVICE_RESOLVED"
  local tlsflag="--no-tls"
  [ "$EP_TLS" = yes ] && tlsflag="--tls"
  local args=(--host "$EP_HOST" --port "$EP_PORT" "$tlsflag" --display-name "$DISPLAY_NAME" --auth-from-env)
  local c
  if [ "$ALL_COMMANDS" = "yes" ]; then
    args+=(--all-commands)
  elif [ "${#COMMANDS[@]}" -gt 0 ]; then
    for c in "${COMMANDS[@]}"; do args+=(--commands "$c"); done
  fi
  if [ "$svc" = "yes" ]; then
    [ "$RECONFIGURE" = "yes" ] && args+=(--force)
    log "Installiere Node-Dienst ..."
    OPENCLAW_GATEWAY_TOKEN="$secret" openclaw node install "${args[@]}" || die "openclaw node install fehlgeschlagen."
    secret=""
    openclaw node start || warn "openclaw node start meldet einen Fehler -- pruefe den Dienststatus."
    confirm_node_service
    if linger_enabled; then
      log "Linger aktiv -- Boot-Eignung (kein Beweis fuer pre-login-Konnektivitaet)."
    else
      warn "Linger ist aus: der Dienst startet erst nach einem Login. Aktivieren: sudo loginctl enable-linger $(id -un)"
    fi
  else
    log "Kein systemd-User-Dienst -> Vordergrund (laeuft bis Strg+C)."
    OPENCLAW_GATEWAY_TOKEN="$secret" openclaw node run "${args[@]}"
    secret=""
  fi
}

print_status_summary() {
  log "Dienst (lokal): $(openclaw node status 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g')"
  log "Gateway-Freigabe: nicht lokal pruefbar -- auf dem Gateway: openclaw nodes status / openclaw nodes describe --node <name>."
  if [ "$MODE" = "join" ]; then
    log "Konnektivitaet: durch 'openclaw connect' ausgeloest (erster Hello); auf dem Gateway gegenpruefen."
  else
    log "Konnektivitaet: Freigabe steht aus (Geraet + Surface auf dem Gateway bestaetigen)."
  fi
}

print_next_steps() {
  echo "" >&2
  echo "[enroll] ---------------------------------------------------------------" >&2
  echo "[enroll] Geraet '$DISPLAY_NAME' Enrollment (Pfad: $MODE, Endpoint: $EP_ORIGIN)." >&2
  if [ "$MODE" = "join" ]; then
    echo "[enroll] Keine Gateway-Freigabe noetig (Join-URL = Admin-Bootstrap)." >&2
    echo "[enroll] Auf dem Gateway pruefen:  openclaw nodes status" >&2
    echo "[enroll] Entfernen:               openclaw nodes remove --node <id|name|ip>" >&2
  else
    echo "[enroll] Naechste Schritte auf dem GATEWAY (pro Geraet manuell):" >&2
    echo "[enroll]   openclaw devices list" >&2
    echo "[enroll]   openclaw devices approve <deviceRequestId>" >&2
    echo "[enroll]   openclaw nodes pending" >&2
    echo "[enroll]   openclaw nodes approve <nodeRequestId>" >&2
    echo "[enroll]   openclaw nodes status" >&2
    if [ "$SERVICE_RESOLVED" = "yes" ]; then
      echo "[enroll] Hinweis: der geteilte Token liegt jetzt in <stateDir>/node.systemd.env (0600);" >&2
      echo "[enroll] das Entfernen des Nodes rotiert ihn NICHT." >&2
    fi
  fi
  echo "[enroll] Logins pro Geraet (nicht automatisiert): codex login, claude /login, opencode auth login." >&2
  echo "[enroll] ---------------------------------------------------------------" >&2
}

# ---- Node-Surface: codex-Plugin, CLI-PATH, Verifikation ----
# codex.exec-server.stdio.v1 ist ein Node-Host-Kommando der codex-Extension und
# wird nur deklariert, wenn das codex-Plugin auf dem NODE aktiv ist (kein
# isAvailable-Gate). In stock-openclaw (npm) ist es NICHT gebundelt -> offizielles
# Plugin @openclaw/codex installieren. anthropic.claude.terminal.start.v1 /
# cap claude-sessions erscheint nur, wenn 'claude' im Node-Host-Env aufloesbar ist.
# Darum: Plugin sichern und die CLIs ueber den Standard-PATH sichtbar machen.
resolvable_min() {
  env PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    sh -c 'command -v "$1" >/dev/null 2>&1' sh "$1"
}

codex_plugin_state() {
  # enabled | disabled | absent  (node-lokale Plugin-Registry)
  openclaw plugins list --json 2>/dev/null | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{let j;try{j=JSON.parse(s)}catch(e){process.stdout.write("absent");process.exit(0)}const p=(j.plugins||[]).find(x=>x&&x.id==="codex");process.stdout.write(!p?"absent":(p.enabled===false?"disabled":"enabled"));});' 2>/dev/null || printf 'absent'
}
codex_plugin_enabled() { [ "$(codex_plugin_state)" = "enabled" ]; }

ensure_codex_in_allow() {
  local cur rc=0 add
  cur="$(openclaw config get plugins.allow --json 2>/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] || return 0
  add="$(printf '%s' "$cur" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{let v;try{v=JSON.parse(s)}catch(e){process.exit(0)}if(!Array.isArray(v)||v.length===0)process.exit(0);if(v.some(x=>String(x).toLowerCase()==="codex"))process.exit(0);process.stdout.write(JSON.stringify([...new Set([...v.map(String),"codex"])]));});')" || true
  [ -n "$add" ] || return 0
  warn "plugins.allow ist restriktiv und enthaelt 'codex' nicht -- ergaenze es."
  openclaw config set plugins.allow "$add" --strict-json >/dev/null 2>&1 || warn "plugins.allow konnte nicht ergaenzt werden -- 'codex' bitte manuell aufnehmen."
}

ensure_codex_plugin() {
  command -v openclaw >/dev/null 2>&1 || return 1
  local st
  st="$(codex_plugin_state)"
  if [ "$st" = "enabled" ]; then
    log "codex-Plugin ist auf dem Node aktiv."
    return 0
  fi
  if [ "$st" = "disabled" ]; then
    log "Aktiviere codex-Plugin auf dem Node (openclaw plugins enable codex) ..."
    openclaw plugins enable codex >/dev/null 2>&1 || warn "openclaw plugins enable codex fehlgeschlagen."
  else
    log "codex-Plugin ist in diesem openclaw-Build nicht enthalten -- installiere das offizielle Plugin @openclaw/codex ..."
    openclaw plugins install @openclaw/codex >/dev/null 2>&1 || warn "Installation von @openclaw/codex fehlgeschlagen (Registry/Netz?)."
  fi
  ensure_codex_in_allow
  st="$(codex_plugin_state)"
  case "$st" in
    enabled) SURFACE_PREP_CHANGED="yes"; log "codex-Plugin aktiv -- codex.exec-server.stdio.v1 kann deklariert werden."; return 0 ;;
    disabled) warn "codex-Plugin weiterhin deaktiviert (plugins.allow?) -- 'codex.exec-server.stdio.v1' wird fehlen."; return 1 ;;
    *) warn "codex-Plugin nicht verfuegbar -- 'codex.exec-server.stdio.v1' wird fehlen. Abhilfe: 'openclaw plugins install @openclaw/codex' auf dem Node."; return 1 ;;
  esac
}

ensure_node_cli_path() {
  local b="$1" src dst cur
  command -v "$b" >/dev/null 2>&1 || { warn "'$b' ist nicht installiert -- im Dienst-Kontext nicht aufloesbar."; return 1; }
  if resolvable_min "$b"; then
    log "'$b' ist bereits auf dem Standard-PATH sichtbar."
    return 0
  fi
  src="$(readlink -f "$(command -v "$b")" 2>/dev/null || command -v "$b")"
  dst="/usr/local/bin/$b"
  if [ -L "$dst" ]; then
    cur="$(readlink -f "$dst" 2>/dev/null || true)"
    [ "$cur" = "$src" ] && { log "'$b' ist bereits via $dst verlinkt."; return 0; }
  elif [ -e "$dst" ]; then
    warn "$dst existiert bereits als regulaere Datei -- nicht ueberschrieben."
    return 1
  fi
  log "Setze Symlink $dst -> $src (Sichtbarkeit im systemd-Dienst-Kontext)."
  if sudo_preflight && as_root ln -sfn "$src" "$dst"; then
    SURFACE_PREP_CHANGED="yes"
    log "'$b' ist jetzt ueber den Standard-PATH aufloesbar."
    return 0
  fi
  warn "Symlink $dst konnte nicht gesetzt werden -- '$b' bleibt evtl. nur im Shell-Kontext sichtbar."
  return 1
}

node_prep_surface() {
  if [ "$WITH_EXTRA_TOOLS" != "yes" ]; then
    warn "Zusatz-Tools deaktiviert (--no-extra-tools): codex-Plugin und CLI-PATH werden NICHT vorbereitet;"
    warn "die Codex-/Claude-Node-Surface bleibt unvollstaendig (kein codex.exec-server.stdio.v1)."
    return 0
  fi
  command -v openclaw >/dev/null 2>&1 || { warn "openclaw fehlt -- Node-Surface-Vorbereitung uebersprungen."; return 0; }
  log "--- Node-Surface vorbereiten (codex-Plugin + CLI-PATH) ---"
  ensure_codex_plugin || true
  ensure_node_cli_path codex || true
  ensure_node_cli_path claude || true
}

advertised_surface() {
  local line=""
  if [ "$SERVICE_RESOLVED" = "yes" ] && command -v journalctl >/dev/null 2>&1 && [ -n "$SURFACE_T0" ]; then
    line="$(journalctl --user --no-pager -o cat --since "$SURFACE_T0" 2>/dev/null | grep -F 'node-host: advertised commands:' | tail -1 || true)"
  fi
  if [ -z "$line" ] && [ -n "$FG_LOG" ] && [ -f "$FG_LOG" ]; then
    line="$(grep -F 'node-host: advertised commands:' "$FG_LOG" 2>/dev/null | tail -1 || true)"
  fi
  [ -n "$line" ] || return 1
  printf '%s' "${line##*node-host: advertised commands: }"
}

node_surface_verify() {
  log "--- Node-Surface verifizieren (nach der Installation) ---"
  local surf codex_cmd="unknown" claude_cmd="unknown"
  if surf="$(advertised_surface)"; then
    case "$surf" in *codex.exec-server.stdio.v1*) codex_cmd="yes" ;; *) codex_cmd="no" ;; esac
    case "$surf" in *anthropic.claude.terminal.start.v1*) claude_cmd="yes" ;; *) claude_cmd="no" ;; esac
    log "Der Node deklariert (advertised commands): $surf"
    log "Abgeleitete Caps: codex.exec-server=$codex_cmd, claude-sessions=$claude_cmd."
  else
    warn "Advertised-Surface-Zeile lokal nicht gefunden (journalctl/Foreground-Log) -- pruefe die Voraussetzungen:"
    if codex_plugin_enabled; then codex_cmd="yes-expected"; else codex_cmd="no"; fi
    if resolvable_min claude; then claude_cmd="yes-expected"; else claude_cmd="no"; fi
    log "codex-Plugin aktiv: $codex_cmd | claude im Standard-PATH: $claude_cmd"
  fi
  case "$codex_cmd" in
    yes|yes-expected) log "OK: codex.exec-server.stdio.v1 ist/sollte deklariert sein." ;;
    *) warn "WARNUNG -- unvollstaendige Surface: codex.exec-server.stdio.v1 fehlt."
       warn "  Ursache: codex-Plugin auf dem Node nicht aktiv/installiert."
       warn "  Abhilfe: 'openclaw plugins install @openclaw/codex' (bzw. 'openclaw plugins enable codex'), dann neu deklarieren ('openclaw node restart' / --reconfigure)." ;;
  esac
  case "$claude_cmd" in
    yes|yes-expected) log "OK: anthropic.claude.terminal.start.v1 (cap claude-sessions) ist/sollte deklariert sein." ;;
    *)
      if [ "$WITH_EXTRA_TOOLS" = "yes" ]; then
        warn "WARNUNG -- claude-sessions fehlt trotz Extra-Tools: 'claude' ist im Dienst-Kontext nicht aufloesbar."
        warn "  Abhilfe: 'claude' installieren/reparieren (npm i -g @anthropic-ai/claude-code), PATH/Symlink pruefen, dann neu deklarieren."
      else
        warn "Hinweis: claude-sessions wird nicht deklariert (--no-extra-tools, kein claude installiert)."
      fi ;;
  esac
  log "Gateway-Seite (main/Operator) -- autoritative Deklaration und Freigabe:"
  log "  openclaw nodes status"
  log "  openclaw nodes describe --node <name-oder-id>   # muss 'codex.exec-server.stdio.v1' zeigen"
  log "  Bei Surface-Erweiterung: openclaw nodes pending && openclaw nodes approve <nodeRequestId>"
}

resolve_service_mode() {
  if [ "$SERVICE" = "auto" ]; then
    if have_systemd; then SERVICE_RESOLVED="yes"
    else die "Kein systemd-User-Manager -- automatischer Dienst nicht moeglich. Vordergrund nur explizit mit --no-service."; fi
  elif [ "$SERVICE" = "yes" ]; then
    have_systemd || die "--service verlangt, aber kein systemd-User-Manager aktiv. Nutze --no-service."
    SERVICE_RESOLVED="yes"
  else
    SERVICE_RESOLVED="no"
  fi
}

main() {
  if [ "$DO_TOOLS" = "yes" ]; then
    install_tools
  fi
  if [ "$DO_TOOLS" = "yes" ] || [ "$DO_ENROLL" = "yes" ]; then
    tailscale_stage
    reachability_stage
  fi
  if [ "$DO_ENROLL" = "yes" ]; then
    command -v openclaw >/dev/null 2>&1 || die "openclaw CLI nicht gefunden (zuerst --tools-only ausfuehren)."
    node_prep_surface
    resolve_service_mode
    if [ "$ALL_COMMANDS" = "yes" ]; then EXPECT_SURFACE="all"; EXPECT_COMMANDS=""
    elif [ "${#COMMANDS[@]}" -gt 0 ]; then EXPECT_SURFACE="list"; EXPECT_COMMANDS="$(IFS=,; echo "${COMMANDS[*]}")"
    else EXPECT_SURFACE="none"; EXPECT_COMMANDS=""; fi
    if [ "$MODE" = "token" ]; then EXPECT_AUTH_MODE="env"; else EXPECT_AUTH_MODE="device"; fi
    EXPECT_SERVICE="$SERVICE_RESOLVED"
    local decision d
    decision="$(existing_node_decision)"
    d="$(printf '%s' "$decision" | json_scalar decision)"
    case "$d" in
      none) log "Kein bestehender Node gefunden -- frische Enrollment." ;;
      skip)
        log "Passender, gesunder Node vorhanden -- ueberspringe Enrollment (kein Geheimnis noetig)."
        if [ "$SURFACE_PREP_CHANGED" = "yes" ]; then
          warn "Surface-Vorbereitung hat den Node veraendert (codex-Plugin/PATH); der laufende Dienst deklariert das erst nach einem Neustart."
          warn "Neu deklarieren: 'openclaw node restart' -- das aendert die Command-Surface (Gateway: 'openclaw nodes approve <id>')."
        fi
        print_next_steps
        log "$PROG: Fertig."
        return 0 ;;
      reconfigure|mismatch|unhealthy)
        if [ "$RECONFIGURE" = "yes" ]; then
          log "Bestehender Node ($d) -- --reconfigure: Neuinstallation."
        else
          die "Bestehender Node passt nicht/ist nicht gesund ($d: $decision). Nur mit --reconfigure neu installieren."
        fi ;;
      *) die "Node-Zustand nicht bestimmbar (fail-closed): $decision. Abbruch." ;;
    esac
    if [ "$ASSUME_YES" != "yes" ]; then
      printf '%s' "[enroll] Dieses Geraet als Node von $EP_ORIGIN anbinden? [j/N] " >&2
      local a
      prompt_read a
      case "$a" in j|J|y|Y) ;; *) die "Abgebrochen." ;; esac
    fi
    prompt_secret
    SURFACE_T0="$(date '+%Y-%m-%d %H:%M:%S')"
    if [ "$MODE" = "join" ]; then
      enroll_join
    else
      case "$secret" in
        https://*|http://*|oc-pair://*|openclaw-node://*) die "Eingabe sieht nach Join-Ziel aus. Nutze --mode join (Default)." ;;
      esac
      enroll_token
    fi
    secret=""
    print_status_summary
    node_surface_verify
    print_next_steps
  fi
  log "$PROG: Fertig."
}
main "$@"
