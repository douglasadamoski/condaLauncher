#!/usr/bin/env bash
# End-to-end tests for condaLauncher, run against a scratch copy of examples/demo-tool.
#   bash tests/run_all.sh                 uses the first conda env that has python
#   CL_TEST_ENV=/path/to/env bash tests/run_all.sh
# Needs: a conda env with python 3, free ports 18761-18763 and 18791-18794 (and 18771-18780 for the pool tests, which
# also need caddy on PATH or CL_TEST_CADDY=/path/to/caddy; without it they are skipped). Leaves nothing running.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; V="$(dirname "$HERE")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/cl-test.XXXXXX")"
cp -r "$V/examples/demo-tool/." "$WORK/"; rm -rf "$WORK/run"
L="$WORK/launch-demo.sh"
export CL_NO_TTY=1 NO_COLOR=1 CL_SITE_FILE=/dev/null
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | tail -n 15 | sed 's/^/        | /'; }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
http() { local r; r="$(timeout 4 bash -c 'exec 3<>/dev/tcp/127.0.0.1/$1 || exit 1; printf "GET / HTTP/1.0\r\n\r\n" >&3; cat <&3' _ "$1" 2>/dev/null)"; printf '%s' "$r"; }
cleanup() { "$L" stop --all --yes --force </dev/null >/dev/null 2>&1; [ -n "${BLOCK_PID:-}" ] && kill "$BLOCK_PID" 2>/dev/null; rm -rf "$WORK"; }
trap cleanup EXIT

ENVP="${CL_TEST_ENV:-}"
if [ -z "$ENVP" ]; then
  ENVP="$("$L" envs --json </dev/null | grep -o '"prefix":"[^"]*","has_interpreter":true' | head -n1 | sed 's/"prefix":"\([^"]*\)".*/\1/')"
fi
[ -x "$ENVP/bin/python" ] || { echo "no conda env with python found; set CL_TEST_ENV"; exit 2; }
echo "condaLauncher tests  (env: $(basename "$ENVP"), scratch: $WORK)"

echo "-- syntax and plain-shell start"
check "template parses"            bash -n "$V/condaLauncher.sh"
check "demo launcher parses"       bash -n "$L"
out="$(env -i HOME="$HOME" TERM=dumb PATH=/usr/bin:/bin bash "$L" status </dev/null 2>&1)"
[[ $out == *v0.1*v0.2* || $out == *v0.2*v0.1* ]] && ok "runs with no conda on PATH (env -i)" || bad "runs with no conda on PATH (env -i)" "$out"
out="$(timeout 5 "$L" </dev/null 2>&1)"; rc=$?
[ "$rc" = 2 ] && ok "menu without a terminal exits (rc 2), no hang" || bad "menu without a terminal exits (rc $rc)" "$out"
out="$("$L" --help </dev/null)"; [[ $out == *"Without the menu"* ]] && ok "help prints" || bad "help prints" "$out"

echo "-- preflight"
out="$("$L" preflight --version v0.2 --env "$ENVP" --json </dev/null)"
[[ $out == *'"fail":0'* ]] && ok "preflight v0.2 passes (json)" || bad "preflight v0.2 passes" "$out"
out="$("$L" preflight --version v0.3-broken --env "$ENVP" </dev/null)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"no entry point"* ]] && ok "broken version reported by preflight" || bad "broken version reported (rc $rc)" "$out"
ls "$WORK"/run/reports/*preflight* >/dev/null 2>&1 && ok "report files written" || bad "report files written"
grep -q $'\033' "$WORK"/run/reports/*.log && bad "reports contain escape codes" || ok "reports are plain text"

echo "-- start two versions side by side"
t0=$SECONDS
out="$("$L" start --version v0.2 --env "$ENVP" --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && ok "start v0.2 (dev)" || bad "start v0.2 (rc $rc)" "$out"
out="$("$L" start --version v0.1 --env "$ENVP" --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && ok "start v0.1 (prod)" || bad "start v0.1 (rc $rc)" "$out"
(( SECONDS - t0 < 30 )) && ok "launcher returned while servers keep running" || bad "launcher took $((SECONDS - t0)) s"
[[ $(http 18762) == *"DEVELOPMENT v0.2"* ]] && ok "v0.2 serves the dev banner (ROLE=dev default)" || bad "v0.2 banner" "$(http 18762)"
r="$(http 18761)"; [[ $r == *"Demo tool v0.1"* && $r != *DEVELOPMENT* ]] && ok "v0.1 serves without banner (ROLE=prod)" || bad "v0.1 no banner" "$r"
out="$("$L" status --json </dev/null)"
[ "$(grep -o '"state":"up"' <<<"$out" | wc -l)" = 2 ] && ok "status --json: 2 up" || bad "status --json: 2 up" "$out"
grep -q "^$(hostname -s | cut -d. -f1).prefix=$ENVP" "$WORK/v0.2/deploy/launcher.local" && ok "env recorded per host" || bad "env recorded per host"
[ "$(cat "$WORK"/run/last@*)" = v0.1 ] && ok "last used version recorded" || bad "last used version recorded"

echo "-- cl_tool_checks hook"
cp "$L" "$L.bak"
# the hook goes inside the config block (before its closing marker), as a real tool would put it
awk '/^# <<< condaLauncher config <<</ { print "cl_tool_checks() { echo \"PASS|hook ok|fine\"; echo \"FAIL|hook broken|it is broken|fix it like this\"; }" } { print }' "$L.bak" > "$L"
out="$("$L" preflight --version v0.2 --env "$ENVP" </dev/null 2>&1)"; rc=$?
[ "$rc" != 0 ] && [[ $out == *"hook broken"* && $out == *"fix it like this"* && $out == *"hook ok"* ]] && ok "cl_tool_checks lines are reported and a FAIL blocks" || bad "cl_tool_checks hook (rc $rc)" "$out"
mv "$L.bak" "$L"

echo "-- locks are not leaked to servers"
t0=$SECONDS; "$L" stop --version nothing-here --yes </dev/null >/dev/null 2>&1
out="$("$L" start --version v0.1 --env "$ENVP" --yes </dev/null 2>&1)"; rc=$?
(( SECONDS - t0 < 10 )) && ok "second run does not wait on a lock" || bad "second run waited $((SECONDS - t0)) s"
[ "$rc" = 1 ] && [[ $out == *"already running"* ]] && ok "start refuses a running version" || bad "start refuses a running version (rc $rc)" "$out"

echo "-- stop one, the other stays"
out="$("$L" stop --version v0.2 --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && ok "stop v0.2" || bad "stop v0.2 (rc $rc)" "$out"
[ -z "$(http 18762)" ] && ok "port 18762 freed" || bad "port 18762 freed"
[[ $(http 18761) == *"v0.1"* ]] && ok "v0.1 still up" || bad "v0.1 still up"

echo "-- banner text"
"$L" stop --version v0.1 --yes </dev/null >/dev/null 2>&1
out="$("$L" start --version v0.1 --env "$ENVP" --banner on --yes </dev/null 2>&1)"
[[ $(http 18761) == *"DEVELOPMENT v0.1 — not for real experiments"* ]] && ok "default banner template expands {VERSION}" || bad "default banner template" "$(http 18761 | tail -c 300)"
"$L" stop --version v0.1 --yes </dev/null >/dev/null 2>&1
"$L" start --version v0.1 --env "$ENVP" --banner off --yes </dev/null >/dev/null 2>&1

echo "-- busy port falls back"
python3 -m http.server 18762 --bind 127.0.0.1 >/dev/null 2>&1 & BLOCK_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -n "$(http 18762)" ] && break; sleep 0.2; done
out="$("$L" start --version v0.2 --env "$ENVP" --banner off --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [[ $out == *"using 18763"* ]] && ok "busy port 18762 -> 18763 with WARN" || bad "busy port fallback (rc $rc)" "$out"
r="$(http 18763)"; [[ $r == *"v0.2"* && $r != *DEVELOPMENT* ]] && ok "--banner off honoured" || bad "--banner off honoured" "$r"
kill "$BLOCK_PID" 2>/dev/null; BLOCK_PID=""

echo "-- crash and stale records"
pid="$(sed -n 's/^pid=//p' "$WORK"/run/v0.2@*.state)"; kill -9 -- "-$pid" 2>/dev/null; sleep 0.5
out="$("$L" status </dev/null)"; [[ $out == *crashed* ]] && ok "killed server shows as crashed" || bad "crashed state" "$out"
out="$("$L" stop --version v0.2 --yes </dev/null 2>&1)"
ls "$WORK"/run/v0.2@*.state >/dev/null 2>&1 && bad "stale record removed" || ok "stale record removed"

echo "-- stop all"
out="$("$L" stop --all --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -z "$(http 18761)" ] && ok "stop --all" || bad "stop --all (rc $rc)" "$out"
[ "$("$L" status --json </dev/null | grep -c '"state":"up"')" = 0 ] && ok "nothing left running" || bad "nothing left running"

echo "-- a missing command is offered for install"
sed 's/^CL_REQUIRE_CMDS=""/CL_REQUIRE_CMDS="nosuchcmd=nosuchpkg"/' "$L" > "$WORK/launch-cmd.sh"; chmod +x "$WORK/launch-cmd.sh"
out="$("$WORK/launch-cmd.sh" preflight --version v0.1 --env "$ENVP" </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"command nosuchcmd"* && $out == *"install -p"*"nosuchpkg"* ]] && ok "missing command fails with an install line naming the conda package" || bad "missing command (rc $rc)" "$out"
[[ $out == *"re-run with --install"* ]] && ok "and points to --install (never installs on its own)" || bad "install offer text" "$out"
rm -f "$WORK/launch-cmd.sh"

echo "-- workers need the tool's declaration"
sed 's/^CL_WORKERS_MAX=4$/CL_WORKERS_MAX=0/' "$L" > "$WORK/launch-nowork.sh"; chmod +x "$WORK/launch-nowork.sh"
out="$("$WORK/launch-nowork.sh" start --version v0.1 --env "$ENVP" --workers 2 --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"has not declared support for workers"* ]] && [ -z "$(http 18761)" ] && ok "a tool without CL_WORKERS_MAX refuses --workers 2 (and starts nothing)" || bad "undeclared workers (rc $rc)" "$out"
out="$("$WORK/launch-nowork.sh" start --version v0.1 --env "$ENVP" --workers 1 --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && ok "the same tool still starts with --workers 1" || bad "--workers 1 on an undeclared tool (rc $rc)" "$out"
"$L" stop --version v0.1 --yes </dev/null >/dev/null 2>&1; rm -f "$WORK/launch-nowork.sh"
out="$("$L" start --version v0.1 --env "$ENVP" --workers 9 --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"allows at most 4"* ]] && ok "--workers above CL_WORKERS_MAX is refused" || bad "--workers 9 (rc $rc)" "$out"

echo "-- pool: start --workers N"
CADDY="${CL_TEST_CADDY:-$(command -v caddy || true)}"
if [ -z "$CADDY" ] || [ ! -x "$CADDY" ]; then echo "  SKIP  no caddy on PATH (set CL_TEST_CADDY=/path/to/caddy to run these)"
else
  export PATH="$(dirname "$CADDY"):$PATH"
  out="$("$L" start --version v0.1 --env "$ENVP" --workers abc --yes </dev/null 2>&1)"; rc=$?
  [ "$rc" = 1 ] && [[ $out == *"not a number"* ]] && ok "--workers abc is refused" || bad "--workers abc (rc $rc)" "$out"
  out="$("$L" start --version v0.1 --env "$ENVP" --workers 1 --yes </dev/null 2>&1)"; rc=$?
  [ "$rc" = 0 ] && [[ $out == *"pool of 1"* ]] && [ -z "$(ls "$WORK"/run/v0.1~w* 2>/dev/null)" ] && ok "--workers 1 warns and runs one plain process" || bad "--workers 1 (rc $rc)" "$out"
  "$L" stop --version v0.1 --yes </dev/null >/dev/null 2>&1
  sed 's/^CL_WORKERS_DEFAULT=0$/CL_WORKERS_DEFAULT=2/' "$L" > "$WORK/launch-dflt.sh"; chmod +x "$WORK/launch-dflt.sh"
  grep -q '^CL_WORKERS_DEFAULT=2$' "$WORK/launch-dflt.sh" || sed -i 's/^CL_WORKERS_MAX=4$/CL_WORKERS_MAX=4\nCL_WORKERS_DEFAULT=2/' "$WORK/launch-dflt.sh"
  out="$("$WORK/launch-dflt.sh" start --version v0.1 --env "$ENVP" --yes </dev/null 2>&1)"; rc=$?
  [ "$rc" = 0 ] && [[ $out == *"all 2 workers answer"* ]] && ok "CL_WORKERS_DEFAULT=2 starts a pool with no flag" || bad "default workers (rc $rc)" "$out"
  "$L" stop --version v0.1 --yes </dev/null >/dev/null 2>&1; rm -f "$WORK/launch-dflt.sh"
  out="$("$L" start --version v0.1 --env "$ENVP" --workers 3 --yes </dev/null 2>&1)"; rc=$?
  [ "$rc" = 0 ] && [[ $out == *"all 3 workers answer"* ]] && ok "start --workers 3" || bad "start --workers 3 (rc $rc)" "$out"
  [[ $(http 18761) == *"Demo tool v0.1"* ]] && ok "the public port answers through the proxy" || bad "public port through the proxy" "$(http 18761)"
  [ "$(ls "$WORK"/run/v0.1~w*@*.state 2>/dev/null | wc -l)" = 3 ] && ok "three worker records" || bad "three worker records"
  out="$("$L" status </dev/null)"; [ "$(grep -c ' worker ' <<<"$out")" = 3 ] && ok "status lists the three workers under the version" || bad "status lists workers" "$out"
  if command -v curl >/dev/null 2>&1; then
    cks=""; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do rm -f "$WORK/jar$i"; curl -s -o /dev/null -c "$WORK/jar$i" http://127.0.0.1:18761/; cks+="$(awk '$6=="clw"{print $7}' "$WORK/jar$i")"$'\n'; done
    [ "$(sort -u <<<"$cks" | grep -c .)" -ge 2 ] && ok "fresh browsers are spread over several workers" || bad "spread over workers" "$cks"
    c1="$(awk '$6=="clw"{print $7}' "$WORK/jar1")"; curl -s -o /dev/null -b "$WORK/jar1" -c "$WORK/jar1" http://127.0.0.1:18761/
    [ "$(awk '$6=="clw"{print $7}' "$WORK/jar1")" = "$c1" ] && ok "a browser with the cookie stays on its worker" || bad "cookie stickiness"
    # freeze worker 1 (stands in for a worker busy with a long export), hold one request open on it as the export would
    wpid="$(sed -n 's/^pid=//p' "$WORK"/run/v0.1~w1@*.state)"
    kill -STOP -- "-$wpid" 2>/dev/null || kill -STOP "$wpid"
    held=""; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
      [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 -b "$WORK/jar$i" http://127.0.0.1:18761/)" = 000 ] && { held="$i"; break; }; done
    if [ -z "$held" ]; then bad "no browser was pinned to the frozen worker"
    else
      curl -s -o /dev/null --max-time 40 -b "$WORK/jar$held" http://127.0.0.1:18761/ & HOLD_PID=$!
      sleep 1; n_ok=0
      for i in 1 2 3 4 5 6 7 8; do rm -f "$WORK/jarn"; code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -c "$WORK/jarn" http://127.0.0.1:18761/)"; [ "$code" = 200 ] && n_ok=$((n_ok + 1)); done
      [ "$n_ok" = 8 ] && ok "with a worker stuck on a long request, 8 new browsers are all served by the others" || bad "frozen worker: $n_ok/8 served"
      kill -CONT -- "-$wpid" 2>/dev/null || kill -CONT "$wpid"; wait "$HOLD_PID" 2>/dev/null
    fi
  else echo "  SKIP  no curl: stickiness and frozen-worker checks"; fi
  out="$("$L" stop --version v0.1 --yes </dev/null 2>&1)"; rc=$?
  [ "$rc" = 0 ] && [ -z "$(http 18761)" ] && [ -z "$(ls "$WORK"/run/*.state 2>/dev/null)" ] && ok "stop takes the proxy and all workers, no records left" || bad "pool stop (rc $rc)" "$out"
  [ -z "$(ss -ltnH 'sport >= :18771 and sport <= :18780' 2>/dev/null)" ] && ok "worker ports freed" || bad "worker ports freed"
fi

echo "-- other hosts are reported, never touched"
printf 'pid=1\nstarttime=1\nhost=other-host\nversion=v0.1\nport=18761\nbind=127.0.0.1\nenv=/x\nbanner=\nrole=prod\nstarted=1\nlog=/dev/null\n' > "$WORK/run/v0.1@other-host.state"
out="$("$L" stop --all --yes </dev/null 2>&1)"
[ -f "$WORK/run/v0.1@other-host.state" ] && [[ $out == *"other hosts"* ]] && ok "other-host record kept and reported" || bad "other-host" "$out"
rm -f "$WORK/run/v0.1@other-host.state"

echo "-- logo colour markup"
mk="$WORK/logo.txt"; printf 'AB {r}CD{/} EF\n{g}GH{/}\n' > "$mk"
out="$("$L" status </dev/null)"
[[ $out == *"AB CD EF"* && $out != *"{r}"* ]] && ok "logo markup removed without colour" || bad "logo markup removed" "$(head -3 <<<"$out")"
out="$(env -u NO_COLOR FORCE_COLOR=1 CL_COLOR_DEPTH=256 "$L" status </dev/null)"
[[ $out == *$'\033[38;5;211mCD'* ]] && ok "logo markup coloured ({r} = theme red)" || bad "logo markup coloured" "$(head -3 <<<"$out" | cat -v)"
rm -f "$mk"

echo "-- port follows the banner (CL_PORT_PROD / CL_PORT_DEV, 0.1.5)"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
sed 's/^\(CL_PORT_DEFAULT=.*\)$/\1\nCL_PORT_PROD=18791\nCL_PORT_DEV=18792/' "$L" > "$WORK/launch-role.sh"; chmod +x "$WORK/launch-role.sh"
R="$WORK/launch-role.sh"
out="$("$R" start --version v0.1 --env "$ENVP" --banner off --yes </dev/null 2>&1)"; rc=$?
r="$(http 18791)"; [ "$rc" = 0 ] && [[ $r == *"Demo tool v0.1"* && $r != *DEVELOPMENT* ]] && ok "banner off -> prod port 18791" || bad "banner off -> prod port (rc $rc)" "$out"
out="$("$R" start --version v0.2 --env "$ENVP" --banner on --yes </dev/null 2>&1)"; rc=$?
r="$(http 18792)"; [ "$rc" = 0 ] && [[ $r == *"DEVELOPMENT v0.2"* ]] && ok "banner on -> dev port 18792 (version.env PORT=18762 ignored)" || bad "banner on -> dev port (rc $rc)" "$out"
[ -z "$(http 18762)" ] && ok "version.env PORT not used when role ports are set" || bad "version.env PORT used"
"$R" stop --all --yes --force </dev/null >/dev/null 2>&1
out="$("$R" start --version v0.1 --env "$ENVP" --yes </dev/null 2>&1)"; rc=$?
[ -n "$(http 18791)" ] && ok "--yes on a ROLE=prod version: no banner -> prod port" || bad "--yes prod default (rc $rc)" "$out"
out="$("$R" start --version v0.2 --env "$ENVP" --yes </dev/null 2>&1)"; rc=$?
r="$(http 18792)"; [[ $r == *DEVELOPMENT* ]] && ok "--yes on a ROLE=dev version: banner -> dev port" || bad "--yes dev default (rc $rc)" "$out"
"$R" stop --all --yes --force </dev/null >/dev/null 2>&1
out="$("$R" preflight --version v0.2 --env "$ENVP" </dev/null 2>&1)"
[[ $out == *"port by role"* && $out == *"PORT=18762"*"ignored"* ]] && ok "preflight shows the role port and warns about the ignored PORT=" || bad "preflight role port" "$out"
python3 -m http.server 18791 --bind 127.0.0.1 >/dev/null 2>&1 & BLOCK_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -n "$(http 18791)" ] && break; sleep 0.2; done
out="$("$R" start --version v0.1 --env "$ENVP" --banner off --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [[ $out == *"using 18793"* ]] && [ -z "$(http 18792)" ] && ok "busy prod port never falls back onto the dev port (18791 -> 18793)" || bad "role-port fallback (rc $rc)" "$out"
kill "$BLOCK_PID" 2>/dev/null; BLOCK_PID=""
"$R" stop --all --yes --force </dev/null >/dev/null 2>&1
out="$("$R" start --version v0.1 --env "$ENVP" --banner off --port 18794 --yes </dev/null 2>&1)"; rc=$?
[ -n "$(http 18794)" ] && [ -z "$(http 18791)" ] && ok "--port still overrides the role port" || bad "--port override (rc $rc)" "$out"
"$R" stop --all --yes --force </dev/null >/dev/null 2>&1
sed -i '/^# <<< condaLauncher config <<</a cl_tool_env() { echo "HOOK-ERROR-MARKER: missing file x" >\&2; return 1; }' "$R"
out="$("$R" start --version v0.1 --env "$ENVP" --banner off --port 18795 --yes </dev/null 2>&1)"; rc=$?
[ "$rc" != 0 ] && [[ $out == *"HOOK-ERROR-MARKER"* ]] && ok "a failing cl_tool_env shows its message in the failure box" || bad "hook error hidden (rc $rc)" "$out"
rm -f "$R"

echo "-- tool settings (CL_ASK)"
A="$WORK/launch-ask.sh"; cp "$L" "$A"
cat > "$WORK/ask-config.txt" <<'CFG'
CL_ASK=(
  "NCBI_EMAIL|Contact e-mail for NCBI (required by NCBI Entrez)|required|plain|email"
  "NCBI_API_KEY|NCBI API key (optional; raises the rate limit)|optional|secret|"
)
cl_tool_env() { printf '%s|%s|%s\n' "${NCBI_EMAIL:-}" "${NCBI_API_KEY:-}" "$CL_VERSION" > "$CL_VDIR/ask.out"; }
CFG
sed -i "/^# <<< condaLauncher config <<</{
r $WORK/ask-config.txt
N
}" "$A"
chmod +x "$A"; bash -n "$A" && grep -q '^CL_ASK=(' "$A" && ok "launcher with CL_ASK parses" || bad "launcher with CL_ASK parses"
export CL_ANSWERS_DIR="$WORK/answers"; unset NCBI_EMAIL NCBI_API_KEY
SECRET="abc3cr3t-key-1234wxyz"
pf() { "$A" preflight --version v0.1 --env "$ENVP" "$@" </dev/null 2>&1; }
out="$(pf --yes)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"required, not set"* && $out == *"export NCBI_EMAIL=..."* && $out == *"--set NCBI_EMAIL=VALUE"* && $out == *"interactively"* ]] \
  && ok "non-interactive: missing REQUIRED setting FAILs with the three ways to supply it" || bad "required missing (rc $rc)" "$out"
[[ $out == *"not set (optional)"* ]] && ok "missing optional setting is only a note" || bad "optional note" "$out"
out="$(pf --yes --no-ask --set NCBI_EMAIL=a@example.org)"; rc=$?
[ "$rc" = 0 ] && [[ $out == *"from --set: a@example.org"* && $out == *"not set (optional)"* ]] && ok "optional missing does not fail preflight (rc 0)" || bad "optional missing (rc $rc)" "$out"
out="$(NCBI_EMAIL=env@example.org pf --set NCBI_EMAIL=set@example.org)"
[[ $out == *"from env: env@example.org"* ]] && ok "resolution: environment beats --set" || bad "env beats --set" "$out"
mkdir -p "$CL_ANSWERS_DIR"; printf 'NCBI_EMAIL=mem@example.org\nNCBI_API_KEY=\n' > "$CL_ANSWERS_DIR/demo.answers.env"; chmod 600 "$CL_ANSWERS_DIR/demo.answers.env"
out="$(pf)"; [[ $out == *"from remembered: mem@example.org"* && $out == *"not set (optional), remembered"* ]] && ok "resolution: remembered answer (and a remembered 'do not ask')" || bad "remembered" "$out"
cp "$WORK/v0.1/deploy/version.env" "$WORK/ve.bak"; printf '\nNCBI_EMAIL=ver@example.org\n' >> "$WORK/v0.1/deploy/version.env"
out="$(pf)"; [[ $out == *"from version.env: ver@example.org"* ]] && ok "resolution: version.env beats remembered" || bad "version.env beats remembered" "$out"
out="$(pf --set NCBI_EMAIL=set@example.org)"; [[ $out == *"from --set: set@example.org"* ]] && ok "resolution: --set beats version.env" || bad "--set beats version.env" "$out"
cp "$WORK/ve.bak" "$WORK/v0.1/deploy/version.env"
out="$(pf --set NCBI_EMAIL=not-an-email)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"not an e-mail address"* ]] && ok "validator rejects 'not-an-email'" || bad "validator (rc $rc)" "$out"
out="$("$A" preflight --version v0.1 --env "$ENVP" --set NOPE=1 </dev/null 2>&1)"; rc=$?
[ "$rc" = 2 ] && [[ $out == *"does not declare"* ]] && ok "--set of an undeclared setting is refused (rc 2)" || bad "--set undeclared (rc $rc)" "$out"
out="$(pf --set NCBI_API_KEY="$SECRET")"
[[ $out != *"$SECRET"* && $out == *"setting NCBI_API_KEY"*"set (from --set)"* ]] && ok "a secret is shown only as 'set' in checks" || bad "secret in preflight output" "$out"
grep -rqF "$SECRET" "$WORK/run/reports" 2>/dev/null && bad "secret found in a report" || ok "no secret in the saved reports"
out="$("$A" status </dev/null 2>&1)"
[[ $out == *"settings:"*"NCBI_EMAIL set (remembered)"*"NCBI_API_KEY not set"* && $out != *"mem@example.org"* ]] && ok "status lists settings as set / not set" || bad "status settings" "$out"
out="$(NCBI_API_KEY="$SECRET" "$A" status </dev/null 2>&1)"; [[ $out != *"$SECRET"* && $out == *"NCBI_API_KEY set (env)"* ]] && ok "status never prints a secret" || bad "status secret" "$out"
"$A" stop --all --yes --force </dev/null >/dev/null 2>&1
out="$("$A" start --version v0.1 --env "$ENVP" --banner off --port 18796 --yes --set NCBI_EMAIL=run@example.org --set NCBI_API_KEY="$SECRET" </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$WORK/v0.1/ask.out" 2>/dev/null)" = "run@example.org|$SECRET|v0.1" ] && ok "start exports the settings before cl_tool_env runs" || bad "start with settings (rc $rc)" "$out $(cat "$WORK/v0.1/ask.out" 2>/dev/null)"
[[ $out != *"$SECRET"* ]] && ok "no secret in the start output" || bad "secret in start output"
grep -rqF "$SECRET" "$WORK/run" 2>/dev/null && bad "secret found under run/ (state, log or report)" || ok "no secret in run/ (state file, log, reports)"
grep -q 'NCBI_API_KEY' "$WORK"/run/*.state 2>/dev/null && bad "state file names a setting" || ok "state file holds no settings"
"$A" stop --all --yes --force </dev/null >/dev/null 2>&1
rm -f "$CL_ANSWERS_DIR"/* "$WORK/v0.1/ask.out"
out="$(pf --yes)"; rc=$?; [ "$rc" = 1 ] && ok "with the store emptied the required setting fails again" || bad "empty store (rc $rc)"
cat > "$WORK/steps1.json" <<JSON
[["(required)", "not-an-email"], ["try again", ""], ["(required)", "me@example.org"], ["Remember NCBI_EMAIL", ""],
 ["(optional)", "$SECRET"], ["Remember NCBI_API_KEY", "y"]]
JSON
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/steps1.json" "$A" preflight --version v0.1 --env "$ENVP")"; rc=$?
[ "$rc" = 0 ] && [[ $out == *"Settings for"* && $out == *"not an e-mail address (name@domain.tld); try again"* && $out == *"from prompt: me@example.org"* ]] && ok "interactive: prompts, rejects a bad e-mail, accepts a good one" || bad "interactive prompt (rc $rc)" "$(grep -n "Settings for\|try again\|setting NCBI" <<<"$out")"
[[ $out != *"$SECRET"* ]] && ok "interactive: a secret is not echoed" || bad "secret echoed at the prompt" "$out"
SF="$CL_ANSWERS_DIR/demo.answers.env"
[ "$(stat -c %a "$SF" 2>/dev/null)" = 600 ] && ok "remembered store has mode 600" || bad "store mode $(stat -c %a "$SF" 2>/dev/null)"
grep -q '^NCBI_EMAIL=me@example.org$' "$SF" && grep -q "^NCBI_API_KEY=$SECRET\$" "$SF" && ok "answers were remembered" || bad "remembered content"
case "$CL_ANSWERS_DIR" in "$WORK"/*) ok "store is a per-host file, not inside the version folders" ;; *) bad "store location" ;; esac
echo '[]' > "$WORK/none.json"
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/none.json" "$A" preflight --version v0.1 --env "$ENVP")"; rc=$?
[ "$rc" = 0 ] && [[ $out != *"Settings for"* && $out == *"from remembered: me@example.org"* ]] && ok "interactive: remembered answers are not asked again" || bad "remembered, no prompt (rc $rc)" "$out"
cat > "$WORK/steps2.json" <<JSON
[["(required)", "other@example.org"], ["Remember NCBI_EMAIL", "n"], ["(optional)", ""]]
JSON
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/steps2.json" "$A" preflight --version v0.1 --env "$ENVP" --ask)"; rc=$?
[ "$rc" = 0 ] && [[ $out == *"[me@example.org]"* && $out == *"[ab***yz]"* && $out != *"$SECRET"* ]] && ok "--ask shows the remembered value (secret masked ab***yz); Enter keeps it" || bad "--ask defaults (rc $rc)" "$out"
grep -q '^NCBI_EMAIL=me@example.org$' "$SF" && grep -q "^NCBI_API_KEY=$SECRET\$" "$SF" && ok "declining to remember leaves the store unchanged" || bad "store changed"
rm -f "$SF"
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/none.json" "$A" preflight --version v0.1 --env "$ENVP" --no-ask)"; rc=$?
[ "$rc" = 1 ] && [[ $out != *"Settings for"* && $out == *"required, not set"* ]] && ok "--no-ask never prompts, even at a terminal" || bad "--no-ask (rc $rc)" "$out"
out="$("$L" help </dev/null 2>&1)"; [[ $out == *"--set VAR=VALUE"* && $out == *"--no-ask"* ]] && ok "help documents --set / --ask / --no-ask" || bad "help text"
unset CL_ANSWERS_DIR; rm -f "$A"

echo "-- port is a setting for every tool (--set PORT, Start prompt, remembered per version)"
export CL_ANSWERS_DIR="$WORK/answers-port"; rm -rf "$CL_ANSWERS_DIR"
PSF="$CL_ANSWERS_DIR/demo.answers.env"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
out="$("$L" start --version v0.1 --env "$ENVP" --banner off --yes --set PORT=18797 </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -n "$(http 18797)" ] && grep -q '^port=18797$' "$WORK"/run/v0.1@*.state && [[ $out == *"port 18797"* ]] && ok "--set PORT=N: server, health check, state file and header use it" || bad "--set PORT (rc $rc)" "$out"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
out="$("$L" start --version v0.1 --env "$ENVP" --banner off --yes --set PORT=18797 --port 18798 </dev/null 2>&1)"
[ -n "$(http 18798)" ] && [ -z "$(http 18797)" ] && ok "--port beats --set PORT" || bad "--port vs --set" "$out"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
out="$("$L" start --version v0.1 --env "$ENVP" --yes --set PORT=70000 </dev/null 2>&1)"; rc=$?
[ "$rc" = 2 ] && [[ $out == *"not a port"* ]] && ok "--set PORT=70000 is refused" || bad "--set PORT invalid (rc $rc)" "$out"
out="$("$L" start --version v0.1 --env "$ENVP" --banner off --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -n "$(http 18761)" ] && ok "non-interactive start never prompts: uses the preset (18761)" || bad "preset start (rc $rc)" "$out"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
cat > "$WORK/p1.json" <<JSON
[["Port for v0.1", "\u0015abc"], ["'abc' is not a port", "\u001570000"], ["'70000' is not a port", "\u001518797"], ["Remember port 18797", "y"]]
JSON
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/p1.json" "$L" start --version v0.1 --env "$ENVP" --banner off --workers 1)"; rc=$?
[ "$rc" = 0 ] && [[ $out == *"Port for v0.1 [preset 18761]"* && $out == *"'abc' is not a port"* && $out == *"'70000' is not a port"* ]] && ok "prompt shows the preset and rejects abc and 70000" || bad "port prompt (rc $rc)" "$(grep -n 'Port for\|not a port\|FAIL' <<<"$out")"
[ -n "$(http 18797)" ] && grep -q '^port=18797$' "$WORK"/run/v0.1@*.state && [[ $out == *"port 18797"* ]] && ok "typed port reaches the server, health check, state file and header" || bad "typed port" "$out"
grep -q '^PORT__v0_1=18797$' "$PSF" && [ "$(stat -c %a "$PSF")" = 600 ] && ok "answer 'y' remembers the port for that version (mode 600)" || bad "remember port" "$(cat "$PSF" 2>/dev/null)"
out="$("$L" status --json </dev/null 2>&1)"; [[ $out == *'"port":18797'* ]] && ok "status shows the remembered/chosen port" || bad "status port" "$out"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
python3 -m http.server 18799 --bind 127.0.0.1 >/dev/null 2>&1 & PBLOCK=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -n "$(http 18799)" ] && break; sleep 0.2; done
cat > "$WORK/p2.json" <<JSON
[["Port for v0.1 [remembered 18797, preset 18761]", "\u001518799"], ["is busy", ""]]
JSON
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/p2.json" "$L" start --version v0.1 --env "$ENVP" --banner off --workers 1)"; rc=$?
kill "$PBLOCK" 2>/dev/null
[ "$rc" = 0 ] && [[ $out == *"port 18799 is busy"* ]] && [ -n "$(http 18797)" ] && ok "busy port is refused and re-asked; Enter keeps the remembered port" || bad "busy port (rc $rc)" "$(grep -n 'Port for\|busy' <<<"$out")"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
rm -f "$PSF"
cat > "$WORK/p3.json" <<JSON
[["Port for v0.1", "\u001518798"], ["Remember port 18798", ""]]
JSON
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/p3.json" "$L" start --version v0.1 --env "$ENVP" --banner off --workers 1)"; rc=$?
[ "$rc" = 0 ] && [ -n "$(http 18798)" ] && ! grep -q 18798 "$PSF" 2>/dev/null && ok "remembering a port defaults to NO" || bad "remember default (rc $rc)"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
echo '[]' > "$WORK/none.json"; "$L" stop --all --yes --force </dev/null >/dev/null 2>&1
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/none.json" "$L" start --version v0.1 --env "$ENVP" --banner off --workers 1 --no-ask)"; rc=$?
[ "$rc" = 0 ] && [[ $out != *"Port for"* ]] && [ -n "$(http 18761)" ] && ok "--no-ask skips the port prompt even at a terminal" || bad "--no-ask port (rc $rc)"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
unset CL_ANSWERS_DIR

echo "-- data check and download (CL_DATA_CMD, DATA-tagged FAIL lines)"
D="$WORK/launch-data.sh"; cp "$L" "$D"
cat > "$WORK/v0.1/fetch.sh" <<'FETCH'
#!/usr/bin/env bash
# fake data command: reports with --dry-run, fetches (creates data/ready) only with --yes, never touches other files
cd "$(dirname "$0")" || exit 1
echo "$*" >> fetch.calls
case "$*" in *--dry-run*) if [ -e data/ready ]; then echo "ready: OK"; exit 0; else echo "ready: MISSING"; exit 1; fi ;; esac
[ -n "${FAKE_FETCH_FAIL:-}" ] && { echo "ready: download failed"; exit 3; }
if [ -e data/ready ]; then echo "ready: OK (kept)"; exit 0; fi
case "$*" in *--yes*) mkdir -p data; echo fetched > data/ready; echo "ready: fetched"; exit 0 ;; *) echo "needs --yes"; exit 1 ;; esac
FETCH
chmod +x "$WORK/v0.1/fetch.sh"; mkdir -p "$WORK/v0.1/data"; echo "keep me" > "$WORK/v0.1/data/existing.txt"; touch -d '2020-01-01 00:00:00' "$WORK/v0.1/data/existing.txt"
awk '/^# <<< condaLauncher config <<</ {
  print "CL_DATA_CMD=(bash \"{VDIR}/fetch.sh\" --env \"{ENV}\")"
  print "CL_DATA_DRYRUN_FLAG=\"--dry-run\"; CL_DATA_YES_FLAG=\"--yes\""
  print "cl_tool_checks() { if [ -e \"$CL_VDIR/data/ready\" ]; then echo \"PASS|ready data|present\"; else echo \"FAIL|ready data|missing|fetch it|${FAKE_TAG-DATA}\"; fi; }" }
  { print }' "$L" > "$D"; chmod +x "$D"
sig() { stat -c '%Y' "$WORK/v0.1/data/existing.txt"; md5sum < "$WORK/v0.1/data/existing.txt"; }
SIG0="$(sig)"; rm -f "$WORK/v0.1/fetch.calls" "$WORK/v0.1/data/ready"
DARGS=(--version v0.1 --env "$ENVP" --banner off --port 18795)
out="$("$L" data </dev/null 2>&1)"; rc=$?
[ "$rc" = 2 ] && [[ $out == *"no data step"* ]] && ok "tool without CL_DATA_CMD: data says so (rc 2)" || bad "no CL_DATA_CMD (rc $rc)" "$out"
out="$("$D" bogus </dev/null 2>&1)"; [[ $out == *"data|setup"* ]] && ok "one-line usage lists data|setup" || bad "usage line" "$out"
out="$("$D" help </dev/null 2>&1)"; [[ $out == *"$(basename "$D") data "*"--dry-run"*"--fetch-missing"* || ( $out == *" data "*"--dry-run"* && $out == *"--fetch-missing"* ) ]] && ok "help lists data, --dry-run and --fetch-missing" || bad "help text" "$out"
out="$("$D" data --version v0.1 --dry-run </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"ready: MISSING"* ]] && [ ! -e "$WORK/v0.1/data/ready" ] && grep -q -- '--dry-run' "$WORK/v0.1/fetch.calls" && ! grep -q -- '--yes' "$WORK/v0.1/fetch.calls" && ok "data --dry-run: status only, nothing fetched, tool status passed through" || bad "data --dry-run (rc $rc)" "$out"
out="$("$D" setup --version v0.1 </dev/null 2>&1)"; rc=$?
[[ $out == *"ready: MISSING"* && $out == *"To fetch only what is missing: ./launch-data.sh data --version v0.1 --yes"* ]] && [ ! -e "$WORK/v0.1/data/ready" ] && ok "setup (alias), no terminal: status table, then prints the exact fetch command" || bad "setup no terminal (rc $rc)" "$out"
out="$("$D" setup --version v0.1 --env myenv --only a,b --store /x </dev/null 2>&1)"
grep -q -- '--env myenv --dry-run --only a,b --store /x' "$WORK/v0.1/fetch.calls" && ok "--env/--only/--store reach the tool command ({ENV} replaced)" || bad "passthrough" "$(cat "$WORK/v0.1/fetch.calls")"
out="$("$D" data --version v0.1 --yes --env e1 -- --extra </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -e "$WORK/v0.1/data/ready" ] && grep -q -- '--env e1 --yes --extra' "$WORK/v0.1/fetch.calls" && ok "data --yes fetches (--yes flag, '--' passthrough)" || bad "data --yes (rc $rc)" "$out"
rm -f "$WORK/v0.1/data/ready"
out="$("$D" start "${DARGS[@]}" </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"Required data is missing: ready data"* && $out == *"Fetch it with:  ./launch-data.sh data --version v0.1 --env $ENVP --yes"* ]] && [ ! -e "$WORK/v0.1/data/ready" ] && ok "start, no terminal, data missing: fails, prints the exact command, fetches nothing" || bad "start no terminal (rc $rc)" "$out"
out="$("$D" start "${DARGS[@]}" --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"--fetch-missing"* ]] && [ ! -e "$WORK/v0.1/data/ready" ] && ok "start --yes alone never downloads" || bad "start --yes (rc $rc)" "$out"
out="$(FAKE_TAG= "$D" start "${DARGS[@]}" --yes --fetch-missing </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && [[ $out != *"Required data is missing"* ]] && [[ $out == *"ready data"*"missing"* ]] && [ ! -e "$WORK/v0.1/data/ready" ] && ok "an untagged FAIL line (old 4-field format) is never offered for download" || bad "untagged FAIL (rc $rc)" "$out"
out="$(FAKE_FETCH_FAIL=1 "$D" start "${DARGS[@]}" --yes --fetch-missing </dev/null 2>&1)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"data command exited with status 3"* && $out == *"NOT started"* ]] && [ ! -e "$WORK/v0.1/data/ready" ] && ok "failing data command: its status is shown, start keeps failing" || bad "failing fetch (rc $rc)" "$out"
rm -f "$WORK/v0.1/fetch.calls"
out="$("$D" start "${DARGS[@]}" --yes --fetch-missing --only kept </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -e "$WORK/v0.1/data/ready" ] && [[ $out == *"Checking again"* && $out == *"PASS  ready data"* ]] && [ -n "$(http 18795)" ] && ok "start --yes --fetch-missing: fetches, checks again, then starts" || bad "start --fetch-missing (rc $rc)" "$out"
grep -q -- '--yes --only kept' "$WORK/v0.1/fetch.calls" && [ "$(sig)" = "$SIG0" ] && ok "existing data untouched (mtime and checksum unchanged)" || bad "existing data changed"
"$D" stop --all --yes --force </dev/null >/dev/null 2>&1
n0="$(wc -l < "$WORK/v0.1/fetch.calls")"
out="$("$D" start "${DARGS[@]}" --yes --fetch-missing </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ "$(wc -l < "$WORK/v0.1/fetch.calls")" = "$n0" ] && [[ $out != *"Required data"* ]] && ok "data present: no offer, the data command is not run" || bad "data present (rc $rc)" "$out"
"$D" stop --all --yes --force </dev/null >/dev/null 2>&1
rm -f "$WORK/v0.1/data/ready"
echo '[["Run the data check and download now?", "n"]]' > "$WORK/d0.json"
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/d0.json" "$D" start "${DARGS[@]}" --workers 1 --no-ask)"; rc=$?
[ "$rc" = 1 ] && [[ $out == *"Required data is missing. Run the data check and download now? [y/N]"* && $out == *"Fetch it with:"* ]] && [ ! -e "$WORK/v0.1/data/ready" ] && ok "interactive: the offer defaults to no and answering n fetches nothing" || bad "interactive n (rc $rc)" "$out"
echo '[["Run the data check and download now?", "y"]]' > "$WORK/d1.json"
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/d1.json" "$D" start "${DARGS[@]}" --workers 1 --no-ask)"; rc=$?
[ "$rc" = 0 ] && [ -e "$WORK/v0.1/data/ready" ] && [[ $out == *"Data step finished"* && $out == *"Checking again"* ]] && [ -n "$(http 18795)" ] && [ "$(sig)" = "$SIG0" ] && ok "interactive: y runs the data command, checks again and continues to start" || bad "interactive y (rc $rc)" "$out"
"$D" stop --all --yes --force </dev/null >/dev/null 2>&1
rm -f "$WORK/v0.1/data/ready"
echo '[["Fetch only what is missing now?", "n"]]' > "$WORK/d2.json"
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/d2.json" "$D" data --version v0.1)"; rc=$?
[[ $out == *"ready: MISSING"* && $out == *"Nothing fetched"* ]] && [ ! -e "$WORK/v0.1/data/ready" ] && ok "interactive data: status table, then the question; n fetches nothing" || bad "interactive data n (rc $rc)" "$out"
echo '[["Fetch only what is missing now?", "y"]]' > "$WORK/d3.json"
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/d3.json" "$D" data --version v0.1)"; rc=$?
[ "$rc" = 0 ] && [ -e "$WORK/v0.1/data/ready" ] && [ "$(sig)" = "$SIG0" ] && ok "interactive data: y fetches only what is missing" || bad "interactive data y (rc $rc)" "$out"
echo '[["Diagnostics", "q"]]' > "$WORK/m0.json"
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/m0.json" "$D")"
[[ $out == *"Data check and download"* ]] && ok "main menu shows 'Data check and download' when the tool configures it" || bad "menu entry" "$out"
out="$(python3 -I "$V/tests/pty_drive.py" "$WORK/m0.json" "$L")"
[[ $out != *"Data check and download"* ]] && ok "main menu has no such entry for tools without CL_DATA_CMD" || bad "menu entry present without hook" "$out"
rm -f "$WORK/v0.1/data/ready" "$D"

echo "-- cl_tool_after_start / cl_tool_after_stop hooks (0.2.4)"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
LH="$WORK/launch-hook.sh"; HM="$WORK/hook.marker"; rm -f "$HM"
awk -v hm="$HM" '{print} /^# >>> condaLauncher config >>>/ && !d {d=1; print "cl_tool_after_start() { echo \"start:$1:$3\" >> " hm "; out \"  hook says hello\"; return 1; }"; print "cl_tool_after_stop() { echo \"stop:$1:$3\" >> " hm "; }"}' "$L" > "$LH"
chmod +x "$LH"
out="$("$LH" start --version v0.1 --env "$ENVP" --banner off --yes </dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [[ $out == *"hook says hello"* ]] && grep -q '^start:v0.1:' "$HM" && ok "after-start hook runs once the server is healthy, and its failure does not fail the start" || bad "after-start hook (rc $rc)" "$out"
out="$("$LH" stop --version v0.1 --yes </dev/null 2>&1)"; rc=$?
grep -q '^stop:v0.1:' "$HM" && ok "after-stop hook runs when the server is stopped" || bad "after-stop hook (rc $rc)" "$out"
"$L" stop --all --yes --force </dev/null >/dev/null 2>&1
echo "-- init and upgrade"
mkdir -p "$WORK/newtool/v1.0" && cp "$WORK/v0.1/server.py" "$WORK/newtool/v1.0/app.py"
sed -i 's/ThreadingHTTPServer((a.host/ThreadingHTTPServer((a.host/' "$WORK/newtool/v1.0/app.py"
out="$("$V/condaLauncher.sh" init "$WORK/newtool" </dev/null 2>&1)"
[ -x "$WORK/newtool/launch-newtool.sh" ] && bash -n "$WORK/newtool/launch-newtool.sh" && ok "init writes a working launcher" || bad "init" "$out"
grep -q 'CL_KIND="python"' "$WORK/newtool/launch-newtool.sh" && ok "init detects a python server" || bad "init detects python"
before="$(awk '/^# >>> condaLauncher config/,/^# <<< condaLauncher config/' "$L" | md5sum)"
"$L" upgrade "$V/condaLauncher.sh" >/dev/null 2>&1; rc=$?
after="$(awk '/^# >>> condaLauncher config/,/^# <<< condaLauncher config/' "$L" | md5sum)"
[ "$rc" = 0 ] && [ "$before" = "$after" ] && bash -n "$L" && ok "upgrade keeps the config block" || bad "upgrade (rc $rc)"
eng() { sed '1,/^# <<< condaLauncher config <<</d' "$1"; }
[ "$(eng "$V/condaLauncher.sh" | md5sum)" = "$(eng "$L" | md5sum)" ] && ok "upgraded engine identical to the template" || bad "upgraded engine differs from the template"
[ "$(grep -c '^# >>> condaLauncher config >>>' "$L")" = 1 ] && ok "exactly one config block after upgrade" || bad "config block count"
mkdir -p "$WORK/third/v2" && cp "$WORK/v0.1/server.py" "$WORK/third/v2/app.py"
out="$("$L" init "$WORK/third" </dev/null 2>&1)"
[ -x "$WORK/third/launch-third.sh" ] && bash -n "$WORK/third/launch-third.sh" && [ "$(grep -c '^# >>> condaLauncher config >>>' "$WORK/third/launch-third.sh")" = 1 ] \
  && ok "init from a tool's launcher (not the template) works" || bad "init from a tool's launcher" "$out"

echo
echo "condaLauncher tests: $PASS/$((PASS + FAIL)) PASS, $FAIL FAIL"
[ "$FAIL" -eq 0 ]
