# Changelog

## v0.2.4 (2026-12-01)

- **Companion processes: `cl_tool_after_start` and `cl_tool_after_stop` hooks.** One `start` (menu or command line) can also start what
  belongs with the server, and one `stop` stops it again. Both are optional functions in the launcher config block, called with the
  version, its folder and the port (start also gets the bind address). A failing hook never fails the start or stop. See
  `docs/TOOL_CONTRACT.md`. Tests: 2 more (127 with caddy).

## v0.2.3 (2026-12-01)

- **The suggested port is pre-typed at the start prompt.** At a terminal, `Port for <version> [...]:` now shows the preset (or the remembered
  port) already typed into the line, via readline: Enter accepts it, editing or deleting it overrides it. The prompt text and the busy-port
  and range checks are unchanged. Without a terminal nothing changes (the preset is used without asking). Secret prompts are never pre-typed.
  A tool launcher gets this with `./launch-<tool>.sh upgrade <template>`; its config block is kept.
  - Tests: the three port prompts in `tests/run_all.sh` now clear the pre-typed text (Ctrl-U) before typing an answer, as a user would.
  - Version number: a small feature inside the 0.2 folder, hence 0.2.3 and no new folder.

## v0.2.2 (2026-11-25)

- **"Data check and download" is an engine feature.** A tool that needs data on disk (reference databases, a built front end, models)
  sets `CL_DATA_CMD` in its config block: the command to run inside the version folder, an array like `CL_CMD`, with the placeholders
  `{VDIR} {VERSION} {ENV} {TOOL} {HOST}` (`{ENV}` = `--env`, else `CL_ENV_NAME`). The command must itself report and fetch **only what is
  missing** and never touch verified data; the engine only runs it, never wraps it in anything destructive. Optional `CL_DATA_LABEL`
  (default `Data check and download`), `CL_DATA_DRYRUN_FLAG` (e.g. `--dry-run`: the command's report-only mode) and `CL_DATA_YES_FLAG`
  (e.g. `--yes`: fetch without asking).
  - Menu: a "Data check and download" entry (before Help, only when the hook is set). It shows the status table (the command plus the
    dry-run flag, else the plain command), then asks whether to fetch only what is missing.
  - CLI: `data` (aliases `setup`, `fetch`) with `--version V --dry-run --yes --env E --only IDS --store DIR`; `--only`/`--store` and
    anything after `--` are handed to the tool's command. Without a terminal it prints the status and the exact command to fetch.
    Listed in `help` and in the one-line `usage:`. A tool without `CL_DATA_CMD` answers "no data step" (rc 2).
  - **Start offers it when required data is missing.** A `FAIL|name|detail|fix|DATA` line from `cl_tool_checks` (new optional fifth
    field; four-field lines work as before) marks a failure as missing data. When one of those fails, `start` asks "Required data is
    missing. Run the data check and download now? [y/N]" (terminal only); a yes runs the command (with the yes flag), checks again and
    goes on with the start. Without a terminal it prints the exact `data ... --yes` command and fails as before; `--yes` alone never
    downloads, `--yes --fetch-missing` runs it by itself and continues. A failing data command keeps the usual NOT started box.
    `preflight` prints the same command under a failed DATA check. New flag `--fetch-missing`.
  - Tests: 21 more (125 with caddy): fake tool with missing data and a fake fetch command, non-interactive and on a pty.
  - Version number: a feature inside the 0.2 folder, like 0.2.1 (hook) and 0.1.4 (pool mode), hence 0.2.2 and no new folder.

## v0.2.1 (2026-11-20)

- **Optional `cl_tool_checks()` hook for tool-specific preflight checks.** It prints `PASS|name|detail`, `WARN|name|detail|fix` or
  `FAIL|name|detail|fix` lines, reported in the "Files" section; a FAIL blocks `start`. Documented in TOOL_CONTRACT.md. Requested for
  CloneForge: a half-copied web bundle (index.html present, a referenced .js missing) gave a blank page with no error at start.

## v0.2.0 (2026-11-20)

- **Tool settings: the launcher asks for them.** A tool declares `CL_ASK=( "VAR|prompt|required/optional|plain/secret|validator" ... )`
  (validators: `email`, or empty). Each value resolves from the environment, `--set VAR=VALUE`, `version.env` (`VAR=`), or the answer
  remembered on this host (`~/.config/condaLauncher/<tool>.answers.env`, mode 600, `CL_ANSWERS_DIR` overrides the folder), first hit wins.
  At a terminal `start` and `preflight` prompt for what is missing (or everything with `--ask`): the current value is the default, a secret is
  never echoed and shown masked (`ab***yz`), the answer is validated, and the launcher offers to remember it. `--no-ask` never prompts.
  Without a terminal a missing required setting FAILs with one line naming the three ways to supply it; a missing optional one is a note.
  Values are exported into the server's environment before `cl_tool_env()` runs. Secrets never appear in logs, state files, reports, `--json`
  or `status`, which lists settings as set / not set. Requested for CloneForge (`NCBI_EMAIL`, `NCBI_API_KEY`).
- **The port is a built-in setting for every tool.** Order: `--port`, `--set PORT=N`, the port remembered for that version on this
  host, the preset (version.env / role port / default). At a terminal `start` asks `Port for <version> [preset N]:` (Enter keeps it),
  validates 1-65535, refuses a busy port and re-asks, and offers to remember a changed port (default no). Never prompts without a
  terminal, with `--yes` or `--no-ask`. The `Start` line, status, health check and state file all use the final port.
- New flags: `--set VAR=VALUE` (repeatable), `--ask`, `--no-ask`. `init` writes a commented `CL_ASK` example.
- Tests: 31 more (92 without caddy, 104 with); an interactive test drives the prompts on a pseudo terminal (`tests/pty_drive.py`).
- The version folder is `v0.2/`; `v0.1/` stays as it was.

## v0.1.6 (2026-11-19)

- **A failing `cl_tool_env()` hook is no longer silent.** Its output (stdout and stderr) now goes to the start log
  before the server command runs, so a start that fails inside the hook (missing file, failed package install)
  shows the reason in the failure box instead of only "the process did not start". The box shows the last
  15 log lines (was 10). Found with OmicsSuite, whose hook installs a package before every start.
- Test: a hook that prints a message and fails must show it (52 without caddy).

## v0.1.5 (2026-11-18)

- **Port by role:** a tool that sets both `CL_PORT_PROD` and `CL_PORT_DEV` gets its port from the banner question:
  no banner (production) starts on `CL_PORT_PROD`, a banner (development) on `CL_PORT_DEV`. `PORT=` in
  `version.env` is then ignored and preflight warns about it; `--port` still overrides. Before the banner is
  chosen (`status`, `preflight`) the version's `ROLE` decides. When the role port is busy the usual fallback scan
  skips both role ports, so production can never land on the development port. Requested for NMD-Predict
  (8685 prod / 8686 dev).
- `init` writes the two new (empty) settings into the config block.
- Tests: 8 more (banner on/off, `--yes` with ROLE=prod/dev, the ignored `PORT=`, the fallback, `--port`); 51 without caddy.

## v0.1.4 (2026-11-16)

- **Pool mode:** `start --workers N` (or `WORKERS=N` in `version.env`) starts N server processes on loopback
  ports and a Caddy proxy on the normal port. Browsers are pinned to a worker by cookie, new ones go to the
  least busy worker, health checking is passive only. For tools that block while working (a Shiny app
  exporting a file) this stops one user from freezing the others. `status` lists the workers, `stop` takes the
  pool down together, preflight checks the proxy and offers to install it. Workers get `CL_POOL=1` so a tool
  can keep per-worker scratch space (docs/TOOL_CONTRACT.md). Settings: `CL_POOL_PROXY`, `CL_POOL_COOKIE`,
  `CL_POOL_TIMEOUT`, `CL_POOL_MAX_BODY`.
- **Opt-in and menu:** a tool declares `CL_WORKERS_MAX` (>= 2) and optionally `CL_WORKERS_DEFAULT`; only then does *Start server* ask
  "How many workers?" (from "One process" up to the maximum) and `--workers N` work. Without the declaration `--workers 2` is refused;
  `--workers 1` always starts one plain process. Workers listen on 127.0.0.1 only; the proxy owns the one public port.
- A command listed in `CL_REQUIRE_CMDS` that is missing from the env is now offered for install, the same way a
  missing R or Python package is (`--install`, or `y` at the terminal; `--yes` alone never installs). Before, it
  only printed a fix line. An entry may be `cmd=condapackage` when the two names differ.
- The server environment moved into one function (`_server_env`) shared by single and pool starts.
- Tests: 55 (pool start/stop, stickiness, spread, a worker stuck on a request, the install offer, the opt-in, the default). The pool tests
  need caddy on PATH or `CL_TEST_CADDY=/path/to/caddy`; without it they are skipped.

## v0.1.3 (2026-11-08)

- Fixed: when a picker with fewer rows followed a longer one (e.g. the banner question
  after the env list), the extra rows of the previous picker stayed on screen. Every
  redraw now clears below its last row.

## v0.1.2 (2026-11-08)

- Logo colour markup: `{r} {g} {b} {y} {m} {c} {d} {B}` pick theme colours inside a logo
  line, and `{/}` returns to the gradient. Widths ignore the markup, and it is removed
  when colour is off. See docs/USAGE.md, section "Logo".

## v0.1.1 (2026-11-08)

Mouse and drawing fixes after the first test in MobaXterm, where a click had to be made
twice and the screen flashed.

- Hovering over a menu row highlights it; a click chooses it on release, over the row
  it was pressed on. The wheel still moves the highlight.
- One full-screen session from the main menu to the last picker. Before, every picker
  left and re-entered it, which flashed and turned mouse reporting off between steps,
  so the release of a click was lost.
- Only changed rows are redrawn, inside synchronized-update codes, and only after an
  event. Before, the whole screen was redrawn every second.
- Reads the X10 and urxvt (1015) mouse encodings besides SGR (1006), waits up to 300 ms
  for the rest of an escape sequence over slow SSH, and discards pending input when
  leaving full-screen mode. `CL_DEBUG_KEYS` now also logs the raw bytes.
- Fixed: the default banner text came out as `DEVELOPMENT {VERSION` (a `}` inside
  `${VAR:=default}`). A test now checks it.

## v0.1 (2026-11-08)

First version.

- Single bash script (bash ≥ 4.4, coreutils): config block plus engine; `init` writes a
  tool's launcher, and `upgrade` swaps the engine while keeping the config.
- Full-screen menu with arrow keys, j/k, 1–9, Home/End/PgUp/PgDn, mouse click and wheel
  (SGR 1006). It falls back to a numbered prompt, or to flags, without a terminal.
- Built-in 5-row block font for logos (vertical gradient), `logo.txt` override,
  Tokyo Night theme with background detection, ASCII fallback, `NO_COLOR`.
- Preflight / Start / Stop / Diagnostics / Help. Every step prints PASS/WARN/FAIL with a
  fix, an `x/y PASS` summary box, and a plain-text report in `run/reports/`.
- Conda: discovery by bash scan plus the frontend list; picker filtered to envs that have
  the interpreter; per-host record per version; creation from the lockfile or
  `environment.yml` with a dry run and y/N; one-call package checks for R and Python
  with version pins; installs only with `--install` or a typed y.
- Processes: `setsid -f` with a self-recorded pid; liveness by pid, uid and start time;
  port fallback; HTTP health check over `/dev/tcp`; group SIGTERM, then SIGKILL; log
  rotation; `flock` per tool and host; records from other hosts reported, never touched.
- Dev banner passed as `CL_BANNER`; defaults to on for `ROLE=dev`.
- `--json` for status, diagnostics, preflight and envs.
- Demo tool and 35 end-to-end tests (36 since v0.1.1).
