# Report: "ask for tool settings" and the built-in port setting (engine 0.2.0)

Version folder `v0.2/`, git tag `v0.2.0`. `v0.1/` is untouched. No tool's own launcher was edited (only the demo tool's copy was upgraded).

## CL_ASK syntax (config block)

    CL_ASK=(
      "NCBI_EMAIL|Contact e-mail for NCBI (required by NCBI Entrez)|required|plain|email"
      "NCBI_API_KEY|NCBI API key (optional; raises the rate limit)|optional|secret|"
    )

Fields: `VAR|prompt text|required/optional|plain/secret|validator`. Prompt text may not contain `|`. Validators: `email` or empty; anything else is a config error.

## Behaviour
- Resolution, first hit wins: process environment, `--set VAR=VALUE`, `VAR=` in version.env (V_VAR), remembered answer in `~/.config/condaLauncher/<tool>.answers.env` (mode 600; `CL_ANSWERS_DIR` overrides the folder; a remembered empty value = "do not ask again" for an optional setting).
- `start` and `preflight` at a terminal (not `--yes`, `--json`, `--no-ask`, `CL_NO_TTY`): prompt for unresolved settings, or all with `--ask`; current value as default (secret masked `ab***yz`, never echoed), `-` clears an optional one, validation with re-ask (3 tries), offer to remember (default yes).
- Non-interactive: required missing = FAIL with a one-line fix naming `export VAR=...`, `--set VAR=VALUE`, or running interactively; optional missing = note (PASS line "not set (optional)").
- Values are exported in `_server_env` before `cl_tool_env` (single and pool starts).
- Secrets: checks and `status` print only `set (from <source>)` / `not set`; nothing in state file, logs, reports or `--json`. `status` lists settings. Verified by tests (grep of run/ finds no secret).
- Flags added: `--set VAR=VALUE` (repeatable), `--ask`, `--no-ask`. `init` writes a commented CL_ASK example. Help text, USAGE.md, TOOL_CONTRACT.md, README, CHANGELOG updated.

## Port as a built-in setting (every tool, no declaration)
- Order: `--port N`, `--set PORT=N`, port remembered for that version on this host (`PORT__<version>=N` in the same answers file), preset (version.env / role port / default). No env var is read (the engine had none; `CL_PORT` is an output for the tool).
- `start` at a terminal asks `Port for <version> [preset N]:` (Enter keeps the preset or the remembered one); validates 1-65535, warns below 1024, refuses a busy or claimed port and re-asks; offers to remember a changed port (default NO). Never prompts non-interactively, with `--yes` or `--no-ask`.
- The final port is in the `Start ...` header line, `status`, the health poll, the state file and the printed URLs (all derive from PORT). `--set PORT=` is validated (rc 2 if not a port).
- Note: a tool whose demo/real launcher has `CL_WORKERS_MAX >= 2` also shows the workers menu at a terminal; the new pty tests pass `--workers 1`.
- The Start prompt appears only on `start`; `preflight` uses the remembered/preset port silently.

## Tests
`bash v0.2/tests/run_all.sh`: **104/104 PASS with caddy** (CL_TEST_CADDY), **92/92 PASS without** (pool tests skipped). Before: 55 / 43 (v0.1 suite, per HANDOFF) in v0.1 numbers; v0.2 suite started at 81/93 for CL_ASK alone (20 new) and gained 11 for the port.
New tests cover: resolution order (env > --set > version.env > remembered), --set, store mode 600, required-missing FAIL with the three ways, optional note, secret masking (`ab***yz`) and no echo, validator rejects `not-an-email`, no secret in state/log/reports/status, hook sees values, `--ask`, `--no-ask`, and for the port: valid/invalid/busy/remember(y and default no)/non-interactive/--port vs --set. Interactive tests run through a pseudo terminal (`v0.2/tests/pty_drive.py`, new).
`tools/check-private.sh --all`: clean.

## Not done / caveats
- Not pushed anywhere (as instructed). No tool launcher rolled out; run `<tool>/launch-<tool>.sh upgrade v0.2/condaLauncher.sh`, then add CL_ASK to `21_cloningFactory/launch-cloneforge.sh`'s config block.
- Remembered secrets are stored in plain text in a mode-600 file (documented). `--set` values are visible in `ps`.
- Prompting happens before the report starts, so prompts are not in the saved report (intentional, keeps secrets out).
- Only two validators exist (email, none).
