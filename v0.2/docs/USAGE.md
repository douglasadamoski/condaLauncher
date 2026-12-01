# condaLauncher v0.2: usage

## Adding it to a tool

```bash
v0.2/condaLauncher.sh init /path/to/tool
```

`init` looks at the newest `v*` folder. It recognises `app.R`/`server.R` as Shiny, and a
Python file containing Flask, FastAPI, uvicorn, http.server, streamlit or Dash as Python.
It also reads `deploy/version.env` for a port and `environment.yml` for the env name.
It asks for the name, short name, kind, entry file, port, env and description, then writes
`/path/to/tool/launch-<short>.sh`. Afterwards:

1. Fill `CL_REQUIRE_R` or `CL_REQUIRE_PY` in the config block.
2. Optionally add a `cl_tool_env()` hook (see TOOL_CONTRACT.md).
3. Add `run/` and `*/deploy/launcher.local` to the tool's `.gitignore`.
4. Run it and choose **Preflight**.

Expected tool layout:

```
my-tool/
  launch-mytool.sh            the launcher (config block + engine)
  logo.txt                    optional; overrides the logo in the config
  v0.1/  v0.2/ ...            one complete copy of the app per version
    app.R | server.py         CL_ENTRY: must exist for the folder to be launchable
    deploy/version.env        optional: ROLE=prod|dev PORT= BANNER= BIND= (+ any keys)
    deploy/environment.yml    optional: env to create
    deploy/<env>.lock.txt     optional: explicit lockfile (preferred for creating)
  run/                        created by the launcher; never commit
```

## Menu

| Key | Action |
|---|---|
| ↑ ↓, j k, mouse wheel, moving the mouse over a row | move the highlight |
| Enter, left click | choose (the click runs on release, over the row it was pressed on) |
| 1–9 | run that entry directly |
| Home End PgUp PgDn | jump |
| space, a | toggle, toggle all (Stop checklist) |
| q, Esc | back / exit |

The screen is redrawn only where it changed, and the launcher stays in one full-screen
session from the main menu through the last picker, so nothing flashes between steps.
Mouse reports in SGR (1006), X10 and urxvt (1015) encodings are all understood. To see
exactly what a terminal sends, run with `CL_DEBUG_KEYS=/path/keys.txt`: one line per
key or mouse event, with the raw bytes.

To select text while the menu is open, hold Shift (PuTTY, MobaXterm, xterm) or Alt
(VS Code) while dragging. To turn mouse capture off, pass `--no-mouse`, or set
`LAUNCHER_MOUSE=0` or `MOUSE=0` in site.env; `CL_MOUSE_HOVER=0` keeps clicks but stops
hover tracking. In tmux, clicks reach the menu only with
`set -g mouse on`.

After an action the launcher exits and leaves its summary on screen; servers keep running.

## Data check and download (0.2.2)

Optional, for tools that need data on disk. The tool sets `CL_DATA_CMD` (see TOOL_CONTRACT.md); then:

- **Menu:** "Data check and download" (before Help). It prints the status table, then asks "Fetch only what is missing now?" (default no).
- **CLI:** `launch-x.sh data [--version V] [--dry-run] [--yes] [--env E] [--only IDS] [--store DIR] [-- more tool flags]`
  (aliases `setup`, `fetch`). `--dry-run` changes nothing (needs `CL_DATA_DRYRUN_FLAG`), `--yes` fetches without asking. With neither, at a
  terminal: status, then the question; without a terminal: status, then the exact command to fetch. The tool's command is what
  guarantees that existing, verified data is never downloaded again; the launcher does not wrap it in anything else.
- **Start:** when a preflight check tagged `DATA` fails, `start` (and the menu's Start) asks "Required data is missing. Run the data check
  and download now? [y/N]". Yes: it runs the command, checks again and continues starting. No terminal: it prints
  `./launch-x.sh data --version V --yes` and fails as before. `start --yes` never downloads by itself; add `--fetch-missing` and it
  runs the data command, re-checks and goes on. If the data command fails, its exit status is shown and the start stays failed.
  `preflight` only prints the command.

## Commands and flags

```
launch-x.sh                         menu
launch-x.sh start [--version V] [--env NAME|PATH] [--banner on|off|TEXT]
                  [--port N] [--local | --bind ADDR] [--timeout S] [--yes] [--workers N]
launch-x.sh stop  [--version V | --all] [--force] [--yes]
launch-x.sh preflight [--version V] [--env E] [--json] [--install]
launch-x.sh start|preflight ... [--set VAR=VALUE]... [--ask | --no-ask]     tool settings (CL_ASK, see "Tool settings")
launch-x.sh status [--json]         diagnostics printed once (also lists tool settings as set / not set)
launch-x.sh diagnostics             live table: r refresh, l logs, q exit
launch-x.sh logs [--version V] [-f]
launch-x.sh envs [--json]
launch-x.sh data [--version V] [--dry-run] [--yes] [--env E] [--only IDS] [--store DIR]   alias: setup, fetch (needs CL_DATA_CMD)
launch-x.sh start ... [--fetch-missing]   with --yes: run the data command by itself when required data is missing
launch-x.sh upgrade /path/to/new/condaLauncher.sh
launch-x.sh help
any: --no-mouse --ascii --no-color --theme night|day
```

Without a terminal (cron, `ssh host cmd`, CI), missing choices are taken from the
records: last started version, env recorded for this host, banner by role. If there is
no record, the launcher stops and names the flag to pass. `--yes` accepts defaults. It
**never** installs packages; only `--install`, or a `y` typed at the terminal, does that.

## Pool mode: several workers behind one port

A server that does one thing at a time (a Shiny app building a zip) freezes every other user while it
works. `start --workers N` (N >= 2), or `WORKERS=N` in a version's `version.env`, starts N copies on
loopback ports and a Caddy proxy on the normal port, so bookmarks do not change:

```
launch-x.sh start --version v0.9.4 --workers 4
```

- **A tool opts in.** Set `CL_WORKERS_MAX` (2 or more) in its config block, after checking TOOL_CONTRACT.md; the
  default 0 means "not supported", and `--workers 2` is then refused. `CL_WORKERS_DEFAULT` is what you get when
  nobody chooses (0 or 1 = one plain process).
- **The menu asks.** For a tool that opted in, *Start server* adds a question after the banner: "How many workers?",
  from "One process" up to `CL_WORKERS_MAX`, with the default pre-selected. It is skipped with `--workers`, `--yes`
  or without a terminal, which use `--workers`, else `WORKERS=` in `version.env`, else `CL_WORKERS_DEFAULT`.
- **Ports:** one public port (the tool's usual one, on the bind address you chose) and N worker ports on
  127.0.0.1 only, taken from PORT+10 upward (first free). Only the public port is reachable from the network;
  it is the only one to open in a firewall. Several versions or pools on one host do not collide (each worker
  takes the first free port).
- A browser is pinned to one worker by a cookie (not by IP: a lab can share one address). A new browser
  goes to the worker with the fewest open requests, so a worker busy with a long request is avoided.
- Health checks are passive only. An active check would mark a busy worker dead and reroute its users
  to a worker that does not know their session.
- The proxy gets the usual state file (so `status`, `stop --version V` and `--all` work as before);
  each worker has `run/<version>~wN@<host>.state` and `.log`. `stop` takes the proxy and its workers.
- The proxy comes from the env (`CL_POOL_PROXY`, conda-forge `caddy`); if it is missing, preflight fails and
  offers to install it. The Caddy file is regenerated at every start into `run/<version>@<host>.Caddyfile`.
- One user on a busy worker still waits for their own work, and so does anyone pinned to that worker
  before it got busy. The pool prevents *new* users and users on other workers from being blocked.
- The tool must not share scratch space between workers; see TOOL_CONTRACT.md ("Running as one of several workers").

## Tool settings: the launcher asks for them (0.2.0)

A tool that needs a value from the person starting it (an e-mail address for an API, a key) declares it in
the config block instead of hoping it is in the environment:

```bash
CL_ASK=(
  "NCBI_EMAIL|Contact e-mail for NCBI (required by NCBI Entrez)|required|plain|email"
  "NCBI_API_KEY|NCBI API key (optional; raises the rate limit)|optional|secret|"
)
```

One entry is `VAR|prompt text|required/optional|plain/secret|validator`. The prompt text may not contain `|`.
Validators: `email` (name@domain.tld), or empty for none. An unknown validator is a config error.

**Where a value comes from**, first hit wins: 1. the process environment (`export VAR=...`); 2. `--set VAR=VALUE`
(repeatable; visible in `ps`, so prefer the environment for secrets); 3. `VAR=` in the version's `version.env`;
4. the answer remembered on this host, in `<site dir>/<tool>.answers.env` (default
`~/.config/condaLauncher/`, or `$CL_ANSWERS_DIR`), mode 600, never inside the tool folder or git. A remembered
empty value means "do not ask again" for an optional setting.

**At a terminal** (`start`, `preflight`; not with `--yes`, `--json`, `--no-ask`, `CL_NO_TTY`) the launcher asks for every
unresolved setting, or for all of them with `--ask`. The current value is the default (Enter keeps it; `-` clears an
optional one); a secret is never echoed and its default is shown masked (`ab***yz`); a value is validated and asked
again when wrong; then it offers to remember it (default yes).

**Without a terminal** it uses what resolves. A missing *required* setting makes the check FAIL, with one line naming
the three ways to supply it (`export VAR=...`, `--set VAR=VALUE`, or run interactively); a missing optional one is only a note.

The resolved values are exported into the server's environment before `cl_tool_env` runs, so a hook that reads
`${NCBI_EMAIL:-...}` works unchanged. Secrets never appear in logs, state files, reports, `--json` output or `status`
(only `set` / `not set`, with the source). `status` lists every setting that way.

### The port is a built-in setting

Every tool has one, without declaring it. Each version ships its preset (`PORT=` in `version.env`, the role ports, or the
default). Order, first hit wins: `--port N`, `--set PORT=N`, the port remembered for this version on this host, the preset.
At a terminal, `start` asks `Port for <version> [preset 8775]:`; the preset (or the remembered port) is already typed into the line: Enter keeps it, edit it to change it. The answer
must be 1-65535 (below 1024 gets a warning), and a busy port is refused and asked again. A port that differs from the
preset can be remembered for that version (default **no**, so the preset stays the default). Without a terminal, with
`--yes` or `--no-ask`, it never prompts: preset, remembered port or flag. The final port is shown in the `Start` line, polled
by the health check, written to the state file and shown by `status`. Remembered ports are stored as `PORT__<version>=N` in the
same answers file as the other settings.

## Start, step by step

1. **Version**: the last one started on this host is preselected; broken folders are
   dimmed with the reason.
2. **Conda env**: only envs with the interpreter (`Rscript` or `python`) are listed. The
   preselection is the env recorded for this version on this host, else the name in
   `environment.yml`. The last row creates a new env: from the lockfile when there is a
   linux-64 one, otherwise from `environment.yml` with a dry run first, then y/N.
3. **Dev banner**: yes by default for `ROLE=dev`, no for prod. The text is
   `version.env BANNER`, else `CL_BANNER_TEMPLATE` (`{VERSION} {TOOL} {HOST} {DATE}`).
   When the tool sets both `CL_PORT_PROD` and `CL_PORT_DEV` (0.1.5), this answer also picks the port: no
   banner = production = `CL_PORT_PROD`, banner = development = `CL_PORT_DEV`. `PORT=` in `version.env` is then
   ignored (preflight warns), `--port` still overrides, and a busy role port never falls back onto the other one.
4. **Checks**: version folder, version.env, package manager, interpreter, every declared
   package (full load, version pins), commands, files, run folder, not already running,
   port (a busy port moves to the next free one with a WARN; `--port` never moves),
   bind address.
5. **Launch** via `setsid -f`. The process records its own pid, which is also its
   process group and session. The env is used by calling its interpreter directly, with
   `PATH`, `LANG`, `JAVA_HOME`, `GDAL_DATA`, `PROJ_DATA` and `GSETTINGS_SCHEMA_DIR` set;
   no `conda activate` and no `conda run`.
6. **Health**: an HTTP GET over bash `/dev/tcp` (no curl) until 2xx/3xx. If the process
   dies or the timeout expires, the last 10 log lines are shown.
7. **Ready card**: local and LAN URLs (clickable where the terminal supports it), log,
   stop command. A QR code is shown when `qrencode` is installed.

## Files written

| File | Content |
|---|---|
| `run/<version>@<host>.state` | pid, start time, port, bind, env, banner, role, log, command (parsed, never sourced) |
| `run/<version>@<host>.log` | server output; the last `CL_LOG_KEEP` (5) kept as `.1`…`.5` |
| `run/reports/*.log` | every Preflight/Start/Stop report, plain text, newest 20 kept |
| `run/last@<host>` | last version started here |
| `<version>/deploy/launcher.local` | `<host>.prefix=<env path>` and `default.name=` |

Several hosts may share the folder (NFS): records carry the host name, and records from
other hosts are shown and probed over the network, but never stopped.

## Configuration reference (config block)

| Variable | Default | Meaning |
|---|---|---|
| `CL_TOOL_NAME`, `CL_TOOL_SHORT`, `CL_DESCRIPTION` | | identity, help text |
| `CL_LOGO_TEXT` / `CL_LOGO` | short name | text for the built-in block font / pasted art |
| `CL_KIND` | python | shiny, python or custom |
| `CL_INTERPRETER` | Rscript for shiny, else python | binary looked up in `<env>/bin` |
| `CL_ENTRY` | | file that makes a version folder launchable |
| `CL_CMD` | per kind | bash array; placeholders `{INTERP} {PORT} {BIND} {VDIR} {PREFIX} {VERSION} {ENTRY}` |
| `CL_HEALTH_PATH` | / | path probed for HTTP 2xx/3xx |
| `CL_PORT_DEFAULT`, `CL_BIND_DEFAULT` | 8780, 0.0.0.0 | when version.env has no PORT/BIND (port + version index) |
| `CL_PORT_PROD`, `CL_PORT_DEV` | | set both and the banner answer picks the port: off = prod, on = dev (0.1.5). Before the banner is chosen (status, preflight) the version's ROLE decides |
| `CL_ENV_NAME`, `CL_ENV_YML`, `CL_ENV_LOCK` | | env name; files searched in the version folder, then the tool root |
| `CL_REQUIRE_R` | | `shiny bslib>=0.5 DT` |
| `CL_REQUIRE_PY` | | `import[:dist][op version]`, e.g. `yaml:pyyaml sklearn:scikit-learn>=1.3` |
| `CL_REQUIRE_FILES`, `CL_REQUIRE_CMDS` | | must exist in the version folder / on PATH in the env. A command may be written `cmd=pkg` when its conda package has another name. A missing command is offered for install exactly like a missing package (`--install`, or a `y` at the terminal; `--yes` alone never installs) |
| `CL_START_TIMEOUT`, `CL_STOP_TIMEOUT` | 60, 10 | seconds |
| `CL_WORKERS_MAX`, `CL_WORKERS_DEFAULT` | 0, 0 | the tool supports pool mode up to this many workers (0 = no); workers used when nobody chooses |
| `CL_POOL_PROXY`, `CL_POOL_COOKIE`, `CL_POOL_TIMEOUT`, `CL_POOL_MAX_BODY` | `caddy`, `clw`, `30m`, `2GB` | pool mode: proxy command (must be in the env), stickiness cookie, proxy read/write timeout, largest upload |
| `CL_BANNER_TEMPLATE` | `DEVELOPMENT {VERSION} — not for real experiments` | |
| `CL_VERSION_GLOB`, `CL_VERSION_ENV`, `CL_ENV_RECORD` | `v*`, `deploy/version.env`, `deploy/launcher.local` | |
| `CL_PORT_SCAN`, `CL_LOG_KEEP`, `CL_LOG_WARN_MB`, `CL_REPORT_KEEP` | 50, 5, 50, 20 | |
| `CL_ASK` | | array of settings to ask for (see "Tool settings"); `CL_ANSWERS_DIR` (environment) moves the store of remembered answers |
| `CL_DATA_CMD`, `CL_DATA_LABEL`, `CL_DATA_DRYRUN_FLAG`, `CL_DATA_YES_FLAG` | unset, `Data check and download`, empty, empty | the tool's data command (array; placeholders `{VDIR} {VERSION} {ENV} {TOOL} {HOST}`), menu label, its report-only flag, its fetch-without-asking flag (see "Data check and download") |
| `cl_tool_env()` | | optional hook: export the tool's own variables |

## Site settings (never in a repo)

`~/.config/condaLauncher/site.env`, or the file named by `$CL_SITE_FILE`. Format is
key=value; the file is parsed, never sourced. See `site.env.example`.

## Upgrading a tool's launcher

```bash
./launch-mytool.sh upgrade /path/to/condaLauncher/v0.2/condaLauncher.sh
```

The text between `# >>> condaLauncher config >>>` and `# <<< condaLauncher config <<<`
is kept, and everything else is replaced. The result is syntax-checked before it replaces
the old file, and a `.bak` copy is left.

## Logo

The logo comes from, in this order:
1. `logo.txt` beside the launcher
2. `CL_LOGO` in the config block
3. `CL_LOGO_TEXT` drawn in the built-in block font

The logo should be plain text, 4–7 lines and at most about 70 columns, using only
single-width characters. Each line is coloured with the theme's vertical gradient. Within
a line, colour markup picks theme colours for parts of it: `{r}` red, `{g}` green, `{b}`
blue, `{y}` yellow, `{m}` magenta, `{c}` cyan, `{d}` dim, `{B}` bold, and `{/}` returns to
the gradient. Widths are measured without the markup, and without colour the markup is
dropped. Example (from the qPCR launcher):

```
██║▄▄ ██║ ...  {d}╌╌╌╌╌╌{r}█{d}╌╌╌╌{g}▄▀{d}╌╌╌{b}▄▄▀{d}╌╌╌╌╌╌╌ Ct{/}
```

## Look

Tokyo Night theme: Night on dark terminals, Day on light ones, detected by asking the
terminal for its background colour (dark when there is no answer, and always in tmux).
Override it with `--theme`, or `THEME`/`BACKGROUND` in site.env. Truecolor is used when
`COLORTERM=truecolor`, otherwise 256 or 16 colours. `NO_COLOR` is respected. Symbols
switch to ASCII when the locale is not UTF-8 (or with `--ascii`).
