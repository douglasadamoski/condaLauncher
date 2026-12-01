# What a tool needs to provide

condaLauncher starts any command that serves HTTP on a port. A tool qualifies when:

1. **Each version is a folder** matching `CL_VERSION_GLOB` (default `v*`) next to the
   launcher, containing `CL_ENTRY`.
2. **It listens on the port and address it is given.** The command line is `CL_CMD`, with
   `{PORT}` and `{BIND}` replaced. The working directory is the version folder.
3. **It answers HTTP** on `CL_HEALTH_PATH` (default `/`) with a 2xx or 3xx once ready.
4. **It exits on SIGTERM** within `CL_STOP_TIMEOUT` seconds. Worker processes it starts
   stay in its process group and are stopped with it. A child that calls `setsid`
   itself escapes, so don't do that.
5. **It writes logs to stdout/stderr.** They go to `run/<version>@<host>.log`.

## Variables the tool receives

| Variable | Example |
|---|---|
| `CL_BANNER` | `DEVELOPMENT v0.2`, or empty for no banner |
| `CL_ROLE` | `dev` / `prod` / empty, from version.env |
| `CL_VERSION` | `v0.2` |
| `CL_PORT`, `CL_BIND` | `8782`, `0.0.0.0` |
| `CL_VDIR` | absolute path of the version folder |
| `CL_ENV_PREFIX` | the conda env in use |
| `CL_TOOL`, `CL_HOST` | tool name, short host name |
| `CL_POOL` | `1` in a pool worker (`start --workers N`), `0` otherwise |

Other `version.env` keys are available to the `cl_tool_env()` hook as `V_<KEY>`. Use the
hook when the tool already reads its own variable names:

```bash
cl_tool_env() {
  export MYTOOL_BANNER="$CL_BANNER" MYTOOL_FEATURE_X="${V_FEATURE_X:-on}"
  export TMPDIR="$CL_VDIR/data/tmp"; mkdir -p "$TMPDIR"
}
```

## Settings the launcher asks for

If the tool needs a value only the person starting it knows, declare it with `CL_ASK` in the launcher config block
(`"VAR|prompt|required/optional|plain/secret|email-or-empty"`, see USAGE.md, "Tool settings"). The tool then simply
reads `VAR` from its environment, set before `cl_tool_env()` runs. Keep a clear message for the case where it is
absent anyway (the tool started by hand). Do not read the launcher's answers file; it is private to the host and may change.
Never print a secret setting in logs or error pages.

## Extra preflight checks (`cl_tool_checks`)

For a check a static `CL_REQUIRE_FILES` cannot express, define `cl_tool_checks()` in the launcher config block. It runs during
`preflight`/`start` (section "Files") with `CL_VDIR` set to the version folder, and prints one line per check:
`PASS|name|detail`, `WARN|name|detail|fix` or `FAIL|name|detail|fix`. A `FAIL` stops `start` like any other failed check.
Example (every file the built page references must exist; a partial copy otherwise gives a blank page):

```bash
cl_tool_checks() {
  local html="$CL_VDIR/data/static/index.html" missing="" a
  for a in $(grep -oE '(src|href)="/assets/[^"]+"' "$html" 2>/dev/null | cut -d'"' -f2); do
    [ -e "$CL_VDIR/data/static$a" ] || missing="$missing ${a#/assets/}"
  done
  if [ -z "$missing" ]; then echo "PASS|web assets|all files index.html references are present"
  else echo "FAIL|web assets|missing:$missing|copy data/static/ again from where it was built"; fi
}
```

### Marking a failure as "missing data" (`DATA`)

A `FAIL` line may carry a fifth field, the literal `DATA`: `FAIL|name|detail|fix|DATA`. It tells the launcher the failure is data
the tool's `CL_DATA_CMD` can fetch (next section), so `start` can offer to run it. Lines with four fields, or any other fifth value,
behave exactly as before, and a tool without `CL_DATA_CMD` ignores the tag.

## Companion processes (`cl_tool_after_start`, `cl_tool_after_stop`)

A tool that runs something beside its server (an MCP server, a worker) can start and stop it from the same `start` / `stop` call
(menu or command line). Define either or both functions in the launcher config block:

```bash
cl_tool_after_start() { local version="$1" vdir="$2" port="$3" bind="$4"; ...; }   # after the server is healthy, before the "Stop:" line
cl_tool_after_stop()  { local version="$1" vdir="$2" port="$3"; ...; }             # after the server is stopped (also for a stale record)
```

`CL_VDIR` is set too. The engine's helpers (`out`, `ask_interactive`, `ask_yn`, `_ask_line prompt 0 "pre-typed default"`) are usable.
A non-zero return never fails the start or the stop. The hooks run in a subshell that has the launcher's lock handle closed, so a process they spawn does not keep the tool locked. `ask_interactive` is false with `--yes`, `--no-ask` or without a terminal:
decide the default there.

## Data check and download (`CL_DATA_CMD`)

For tools that need data on disk, set in the config block (USAGE.md has the flags and the menu):

```bash
CL_DATA_CMD=(bash '{VDIR}/deploy/fetch-all.sh' --env '{ENV}')   # run inside the version folder
CL_DATA_DRYRUN_FLAG="--dry-run"    # report only; leave empty if the command has no such mode
CL_DATA_YES_FLAG="--yes"           # fetch without asking; leave empty if there is none
CL_DATA_LABEL="Data check and download"
```

The command's contract: **idempotent**. It reports what is present, fetches only what is missing or stale, never downloads again what
is verified, and exits 0 when everything needed is in place. The launcher adds only the dry-run / yes flag, `--only` / `--store`
when the person gave them, and anything after `--`. Placeholders: `{VDIR}`, `{VERSION}`, `{ENV}` (the `--env` name, else
`CL_ENV_NAME`), `{TOOL}`, `{HOST}`. It runs with `CL_VDIR`, `CL_VERSION`, `CL_TOOL`, `CL_HOST` in its environment and the terminal as
its stdin, so it may ask its own questions.

## Running as one of several workers

`start --workers N` (N >= 2) starts N copies of the tool on loopback ports (first free ports from
PORT+10, in `CL_PORT`) and a proxy on the public port. The proxy sticks each browser to one worker
by cookie, and sends a new browser to the worker with the fewest open requests. For a tool that
blocks while it works (a Shiny app exporting a file), this keeps everyone else responsive.

To opt in, set `CL_WORKERS_MAX` (and optionally `CL_WORKERS_DEFAULT`) in the launcher config block; the menu then asks how many workers.
What the tool must do:
- Serve a normal page at `CL_HEALTH_PATH` on `CL_PORT` and bind to `CL_BIND` (always 127.0.0.1 for a worker).
- **Not share scratch space between workers.** When `CL_POOL=1`, put temp files in a folder named after
  `CL_PORT` (`$CL_VDIR/data/tmp/w$CL_PORT`), or two workers will delete each other's files.
- Keep a session on one process: no state shared between workers except files it writes itself.
- Build links to itself from the browser's address, not from a fixed port (the public port differs
  from the worker's).

## Showing the dev banner

**R / Shiny**
```r
banner <- Sys.getenv("CL_BANNER")
ui <- fluidPage(
  if (nzchar(banner)) div(banner, style = "background:#b3261e;color:#fff;padding:6px 12px;font-weight:bold"),
  ...
)
```

**Flask**
```python
import os
BANNER = os.environ.get("CL_BANNER", "")
@app.context_processor
def banner(): return {"dev_banner": BANNER}
# template: {% if dev_banner %}<div class="dev-banner">{{ dev_banner }}</div>{% endif %}
```

**FastAPI / Starlette**
```python
BANNER = os.environ.get("CL_BANNER", "")
# pass BANNER into your template context, or expose GET /api/banner for a SPA
```

**Static site / SPA**: serve `/banner.json` from the server using `CL_BANNER`, or have
the server inject it into `index.html` at start-up.

Keep the bar unmissable: a full-width coloured band at the very top of every page. A dev
server that looks like production is how real work ends up on the wrong server.
