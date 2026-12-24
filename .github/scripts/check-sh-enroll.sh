#!/usr/bin/env bash
# Service verification of public/augustus.sh and rupert.sh against a FAKE openclaw/systemctl.
# No gateway, no real join code, nothing is installed. Runs as a normal Linux user. PATH holds only
# the fakes, node and the system directories, HOME is empty: a real openclaw is not reachable.
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
shim="$work/bin"
mkdir -p "$shim"
ln -s "$(command -v node)" "$shim/node"

cat > "$shim/openclaw" <<'JS'
#!/usr/bin/env node
const fs = require('fs');
const path = require('path');
const args = process.argv.slice(2);
const dir = process.env.FAKE_OC_DIR;
const scenario = process.env.FAKE_OC_SCENARIO;
fs.appendFileSync(path.join(dir, 'calls.log'), args.join(' ') + '\n');
const out = (s) => fs.writeSync(1, s + '\n');
const cmd = args.slice(0, 2).join(' ');
const installed = path.join(dir, 'installed');
if (cmd === 'node identity') {
  out(JSON.stringify({ ok: false, error: { type: 'cli_error', message: 'no identity' } }));
  process.exit(1);
}
if (cmd === 'node status') {
  if (!args.includes('--json')) { out('Service: fake'); process.exit(0); }
  const up = fs.existsSync(installed);
  let status = up ? 'running' : 'stopped';
  if (up) {
    const counter = path.join(dir, 'status-reads');
    fs.appendFileSync(counter, 'x');
    if (scenario === 'slow' && fs.readFileSync(counter, 'utf8').length <= 3) status = 'unknown';
    if (scenario === 'never' || scenario === 'wrong-host') status = 'stopped';
    if (scenario === 'unreadable') process.exit(1);
  }
  const host = scenario === 'wrong-host' ? 'other.invalid' : 'example.invalid';
  const port = scenario === 'wrong-port' ? '8443' : '443';
  const tls = scenario === 'wrong-tls' ? '--no-tls' : '--tls';
  const programArguments = scenario === 'partial-args'
    ? ['node', 'run', '--port', port, tls]
    : ['node', 'run', '--host', host, '--port', port, tls];
  out(JSON.stringify({ service: {
    loaded: up,
    command: up ? { programArguments } : null,
    runtime: { status: status, missingUnit: !up },
  } }));
  process.exit(0);
}
if (args[0] === 'connect' || cmd === 'node install') fs.writeFileSync(installed, '1');
process.exit(0);
JS
printf '#!/bin/sh\nexit 0\n' > "$shim/systemctl"
printf '#!/bin/sh\nexit 0\n' > "$shim/journalctl"
printf '#!/bin/sh\necho Linger=yes\n' > "$shim/loginctl"
chmod +x "$shim"/openclaw "$shim"/systemctl "$shim"/journalctl "$shim"/loginctl

failed=0
join_url='https://example.invalid/j/FAKEjoinCODE9x7'
token='tok-FAKE-123'

# run_case <script> <name> <scenario> <mode> <service-wait> <rc> <uninstall yes|no> <expected text...>
run_case() {
  local script="$1" name="$2" scenario="$3" mode="$4" wait="$5" want_rc="$6" want_un="$7"
  shift 7
  local dir="$work/$script-$name" secret="$join_url" out rc=0 problems="" e did_un=no
  mkdir -p "$dir/home" "$dir/run"
  [ "$mode" = token ] && secret="$token"
  printf '%s' "$secret" > "$dir/secret"
  chmod 600 "$dir/secret"
  out="$(env -i PATH="$shim:/usr/bin:/bin" HOME="$dir/home" XDG_RUNTIME_DIR="$dir/run" \
    FAKE_OC_DIR="$dir" FAKE_OC_SCENARIO="$scenario" ENROLL_SERVICE_WAIT="$wait" \
    bash "$root/public/$script.sh" --mode "$mode" --service --enroll-only --no-extra-tools \
    --skip-tailscale --no-reachability-check --yes --gateway-url https://example.invalid \
    --secret-file "$dir/secret" 2>&1)" || rc=$?
  [ "$rc" -eq "$want_rc" ] || problems="$problems rc=$rc(expected $want_rc);"
  for e in "$@"; do
    case "$out" in *"$e"*) ;; *) problems="$problems missing '$e';" ;; esac
  done
  grep -q '^node uninstall' "$dir/calls.log" 2>/dev/null && did_un=yes
  [ "$did_un" = "$want_un" ] || problems="$problems uninstall=$did_un(expected $want_un);"
  case "$out" in *"$secret"*) problems="$problems SECRET in output;" ;; esac
  grep -qF -- "$secret" "$dir/calls.log" 2>/dev/null && problems="$problems SECRET in argv;"
  if [ -z "$problems" ]; then
    echo "PASS $script $name (rc=$rc)"
  else
    echo "FAIL $script $name:$problems"
    printf '%s\n' "$out"
    failed=$((failed + 1))
  fi
}

for s in augustus rupert; do
  for mode in join token; do
    run_case "$s" "$mode-ready" fresh "$mode" 90 0 no 'Dienst-ProgramArguments verifiziert' 'Fertig.'
    run_case "$s" "$mode-slow" slow "$mode" 90 0 no 'Warte auf den Node-Dienst' 'Fertig.'
    run_case "$s" "$mode-never-running" never "$mode" 8 1 no 'Es wurde nichts entfernt' 'von 8s' 'service-not-running'
    run_case "$s" "$mode-status-unreadable" unreadable "$mode" 8 1 no 'Es wurde nichts entfernt' 'status-unreadable'
    run_case "$s" "$mode-wrong-host" wrong-host "$mode" 90 1 yes 'Node wieder entfernt'
    run_case "$s" "$mode-wrong-port" wrong-port "$mode" 90 1 yes 'Node wieder entfernt'
    run_case "$s" "$mode-wrong-tls" wrong-tls "$mode" 90 1 yes 'Node wieder entfernt'
    run_case "$s" "$mode-partial-args" partial-args "$mode" 8 1 no 'Es wurde nichts entfernt' 'endpoint-unreadable'
    run_case "$s" "$mode-oversized-wait" slow "$mode" 99999999999999999999 0 no 'von 90s' 'Fertig.'
  done
done

if [ "$failed" -gt 0 ]; then echo "FAILED: $failed"; exit 1; fi
echo 'ALL SH ENROLL CHECKS PASSED'
