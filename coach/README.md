# Workout MCP

An [MCP](https://modelcontextprotocol.io) server that lets an AI model read your strength-training history from a
self-hosted home-gym companion API and, if you allow it, save a planned workout as the day's Daily Lift.

It is meant for local models (oMLX, LM Studio, Ollama-based clients, Codex-style CLIs) as much as for desktop
assistants. Outputs are compact, labelled with units, and sized for small context windows.

- Python 3.9 or newer, standard library only. Nothing to compile, no dependencies.
- Runs over stdio: your MCP client starts `python3 -m workout_mcp --stdio`.
- Talks to exactly one place: the companion API URL you configure.
- Comes with a Daily Lift runner, `python3 -m workout_mcp.daily`, that plans each morning's workout with a local
  model and saves it (see [Daily Lift runner](#daily-lift-runner)).

## What it can do

| Tool | What it does | Changes anything? |
|---|---|---|
| `list_profiles` | Profiles the token can read, and which ones it may change | No |
| `get_training_overview` | Recent weeks at a glance: workouts, minutes, volume, streak, recent movements, readiness | No |
| `list_workouts` | Completed workouts, newest first | No |
| `get_workout` | One workout with every movement and set | No |
| `get_movement_history` | Recent sessions of one movement, plus best and latest estimated one-rep max | No |
| `find_movements` | Search the movement catalog; with `doneByProfile` shows which movements a plan may use | No |
| `get_readiness` | Estimated muscle readiness, with how it was estimated | No |
| `get_daily_lift` | The Daily Lift assigned for a date: none, planned or completed | No |
| `get_daily_lift_settings` | The profile's Daily Lift settings for a date: split and next day, goal, length, block setup rule (companion API 2.1) | No |
| `validate_daily_lift_plan` | Checks a plan and estimates its length. Saves nothing | No |
| `create_daily_lift` | Saves a plan as a new custom workout and assigns it to a date | Yes |
| `clear_daily_lift` | Removes the Daily Lift assignment for a date (the workout stays in the library) | Yes |

A typical conversation: the model calls `get_training_overview`, looks up candidate movements with
`find_movements` (`doneByProfile: true`), drafts a plan, checks it with `validate_daily_lift_plan`, fixes what the
check reports, and only then calls `create_daily_lift`.

## Safety

**Plans never set weights.** A plan holds only movement ids, reps or seconds, rounds and rest times. Any field that
looks like a load or a mode (weights, percentages, eccentric, chains, burnout, spotter, drop sets, warm-up,
progressive, calibration and similar) is refused before anything is sent. The trainer picks loads itself, the same
way it does for any other workout.

**Training modes only through the plan's mode fields, and only where the companion takes them.** With companion API
2.2 (on trainer backend v125), `/v1/status` lists `companion.dailyLiftFeatures`; with `"modes"` in it an item may
carry the trainer's own modes the way its coached programs use them: `warmUpSet` (the movement's first round is a
warm-up set, which the trainer loads at 60 percent of the working weight; the block needs 2 or more rounds),
`lastSet` (`"burnout"` or `"dropSet"` on the movement's last set; the trainer never spots that set),
`eccentric` or `chains` (every set, never both) and `spotter` (every set but a burnout or drop set). A mode the
catalog turns off for a movement (`disabledModes`, also shown by `find_movements`) is refused. With `"durationSec"`
listed, a plan may say how long the trainer shows it (`durationSec`, from the builder estimate minus 60 s up to the
same plan at 240 s per set plus 60 s). Without the feature these fields are refused with a message saying so. The
weights stay the trainer's: the starting weight of a warm-up set is its usual weight at 60 percent, and warm-up sets
never set a new starting weight.

Other protections:

- **Read-only unless the token allows writes.** Write tools work only for profiles the companion token has a write
  grant for. Set `read_only` (or `WORKOUT_MCP_READ_ONLY=1`) to hide the write tools completely.
- **On-machine, rep-counted movements only; familiar ones by default.** A plan may use only catalog movements that
  are used on the machine with rep counting (always). With `familiar_movements_only` (the default) they must also be
  movements the profile has already done with a recorded weight, so the trainer has a starting point for every set.
  Turning `familiar_movements_only` off widens what may be planned: on-machine, rep-counted movements the profile has
  never done become allowed, and the trainer picks their first load on its own.
- **No silent replacement.** If the date already has a different Daily Lift, `create_daily_lift` changes nothing and
  says so; the model must call `clear_daily_lift` first. Saving the same plan twice is a no-op. The save is sent with
  `If-None-Match: *`, so a Daily Lift another client saved in the meantime is not replaced either (companions that
  know the header answer 412; older ones ignore it).
- **Not during a workout.** Right before every write the server asks the companion again (never from its cache)
  whether a workout is in progress for that profile. If one is, nothing is written, for any date. If the companion
  cannot tell (it reports `openWorkout: null`, as companions in front of backends without an open-workout flag do, or
  it cannot be asked), today's Daily Lift is not changed; other dates can still be planned. `require_known_idle:
  false` (or `WORKOUT_MCP_REQUIRE_KNOWN_IDLE=0`) allows changing today's Daily Lift when the state is unknown; the
  backend's own Daily Lift routes then still refuse to change a day whose assigned workout is in progress, but
  nothing stops a change while some other workout runs.
- **Limits.** Dates must be within yesterday to two weeks ahead (in the trainer's time zone). Writes per profile per
  day are capped by this server (`max_writes_per_profile_per_day`, default 5, counted per server process) on top of
  the companion's own budget (which the phone's Daily Lift changes share); a write the companion refuses outright
  does not count against this server's cap. `get_training_overview` reports `writesLeftToday`. Tool calls are rate
  limited per server process (`max_calls_per_minute`, default 120); that limit protects this process only, not the
  companion, which other clients can call at any rate.
- **Two checks.** Every plan is checked here first and, when the companion supports it, by the companion's own dry run
  before saving.

## Privacy: where your data goes

- The server connects only to the companion URL in your configuration. There is no telemetry, no update check and no
  other network traffic. Proxy environment variables are ignored and redirects are not followed.
- Tool results go to whatever model your MCP client uses. **If your client uses a hosted model, your training data is
  sent to that model's provider.** Use a local model to keep everything on your own machines.
- The model sees training data only: profile keys, workouts, sets, weights, movement names from your catalog,
  readiness, and a short whitelist of preferences (level, goals, workouts per week, workout length). Names, email
  addresses and account details from the companion are not passed on. Profile display names are hidden unless you set
  `expose_profile_labels`.
- Logs go to stderr only. Tokens, authorization headers, email addresses, ids and long numbers are masked.

## Install

No installation is needed; run it from the folder:

```sh
cd /path/to/workout-mcp
python3 -m workout_mcp --version
```

Or install it so the `workout-mcp` command is on your path:

```sh
pipx install /path/to/workout-mcp        # or: python3 -m pip install --user /path/to/workout-mcp
workout-mcp --version
```

## Configure

You need the companion API's base URL and a client token from the companion's administrator. Settings come from
environment variables, then a JSON config file. Environment variables win.

| Environment variable | Meaning |
|---|---|
| `WORKOUT_MCP_URL` | Companion base URL, for example `https://trainer.example.org` or `http://127.0.0.1:8801` |
| `WORKOUT_MCP_TOKEN_FILE` | Path to a file holding the client token (recommended) |
| `WORKOUT_MCP_TOKEN` | The client token itself (prefer the token file) |
| `WORKOUT_MCP_PROFILE` | Default profile key when the token can read several profiles |
| `WORKOUT_MCP_TIME_ZONE` | IANA zone for "today", for example `Europe/Berlin` |
| `WORKOUT_MCP_READ_ONLY` | `1` hides the write tools |
| `WORKOUT_MCP_REQUIRE_KNOWN_IDLE` | `0` allows changing today's Daily Lift when the companion cannot tell whether a workout is in progress (default `1`) |
| `WORKOUT_MCP_LOG` | `quiet`, `error`, `info` (default) or `debug` |
| `WORKOUT_MCP_CONFIG` | Path of the config file |

The config file defaults to `~/.config/workout-mcp/config.json` (`$XDG_CONFIG_HOME` is honoured; on Windows
`%APPDATA%\workout-mcp\config.json`). Example:

```json
{
  "companion_url": "https://trainer.example.org",
  "token_file": "~/.config/workout-mcp/token",
  "default_profile": "profile-person1",
  "read_only": false
}
```

| Setting | Default | Meaning |
|---|---|---|
| `companion_url` | none | Base URL; a trailing `/v1` is removed. Plain `http` is accepted only for loopback addresses |
| `token_file` | none | File holding the token; it must be readable by you only (`chmod 600`) |
| `token` | none | Token inline; then the config file itself must be `chmod 600` |
| `default_profile` | none | Profile used when a tool call names none and several are readable |
| `time_zone` | from the companion, else the system | Zone for "today" and for local workout times |
| `read_only` | `false` | Hide `create_daily_lift` and `clear_daily_lift` |
| `require_known_idle` | `true` | Change today's Daily Lift only when the companion says no workout is in progress |
| `familiar_movements_only` | `true` | Plans may use only movements the profile has done with a recorded weight; `false` drops only that rule (on-machine with rep counting stays required) |
| `expose_profile_labels` | `false` | Show profile display names to the model |
| `timeout_s` | `20` | Read timeout in seconds (1 to 120) |
| `write_timeout_s` | `30` | Write timeout in seconds (1 to 300) |
| `allow_insecure_http` | `false` | Allow plain `http` to non-loopback hosts (not recommended) |
| `ca_file` | none | Extra CA bundle for a companion behind a private certificate authority |
| `max_calls_per_minute` | `120` | Tool-call rate limit of this server process |
| `max_writes_per_profile_per_day` | `5` | Write budget per profile per day of this server process |
| `log_level` | `info` | `quiet`, `error`, `info` or `debug` |

Token sources, first match wins: `WORKOUT_MCP_TOKEN`, `WORKOUT_MCP_TOKEN_FILE`, `token_file`, `token`. A file that
holds a token and can be read by other users is refused.

Check the setup before adding the server to a client:

```sh
WORKOUT_MCP_URL=https://trainer.example.org WORKOUT_MCP_TOKEN_FILE=~/.config/workout-mcp/token \
  python3 -m workout_mcp --check
```

It prints the resolved settings (never the token), the companion's health and API version, and which profiles are
readable and writable.

## Connect a client

Every client starts the same command. Replace `/path/to/workout-mcp` and the URL with your own values. If you
installed with pipx, you can use the `workout-mcp` command with the argument `--stdio` instead of `python3 -m
workout_mcp --stdio`.

### Claude Desktop

`claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "workout": {
      "command": "python3",
      "args": ["-m", "workout_mcp", "--stdio"],
      "env": {
        "PYTHONPATH": "/path/to/workout-mcp",
        "WORKOUT_MCP_URL": "https://trainer.example.org",
        "WORKOUT_MCP_TOKEN_FILE": "/path/to/token"
      }
    }
  }
}
```

### LM Studio

`mcp.json` (Program tab, Install, Edit `mcp.json`) uses the same `mcpServers` shape as above.

### oMLX

An oMLX MCP config file (passed with `--mcp-config`) accepts the same `mcpServers` shape, or its own form:

```json
{
  "servers": {
    "workout": {
      "transport": "stdio",
      "command": "python3",
      "args": ["-m", "workout_mcp", "--stdio"],
      "env": {
        "PYTHONPATH": "/path/to/workout-mcp",
        "WORKOUT_MCP_URL": "https://trainer.example.org",
        "WORKOUT_MCP_TOKEN_FILE": "/path/to/token"
      },
      "timeout": 60
    }
  }
}
```

### Codex CLI and Codex-based CLIs

`config.toml`:

```toml
[mcp_servers.workout]
command = "python3"
args = ["-m", "workout_mcp", "--stdio"]
cwd = "/path/to/workout-mcp"
env = { WORKOUT_MCP_URL = "https://trainer.example.org", WORKOUT_MCP_TOKEN_FILE = "/path/to/token" }
default_tools_approval_mode = "writes"   # ask before the two write tools; reads run without prompts
```

To give a client the read tools only, set `WORKOUT_MCP_READ_ONLY = "1"` in `env`, or list the read tools in
`enabled_tools`.

### Goose

`~/.config/goose/config.yaml`:

```yaml
extensions:
  workout:
    name: workout
    type: stdio
    cmd: python3
    args: ["-m", "workout_mcp", "--stdio"]
    envs:
      PYTHONPATH: /path/to/workout-mcp
      WORKOUT_MCP_URL: https://trainer.example.org
      WORKOUT_MCP_TOKEN_FILE: /path/to/token
    enabled: true
    timeout: 300
```

Client config formats change between releases; if a field is not accepted, check that client's own MCP
documentation. The server side is the same for all of them.

## Tool reference

Every tool takes an optional `profile` (a key from `list_profiles`). It can be left out when the token reads exactly
one profile or `default_profile` is set. Arguments are checked strictly: unknown fields are refused with the list of
allowed ones. Dates are `YYYY-MM-DD` in the trainer's time zone; times are local `HH:MM`.

| Tool | Arguments | Main output fields |
|---|---|---|
| `list_profiles` | none | `profiles[] {key, canWrite}`, `defaultProfile`, `companionApiVersion`, `readOnlyMode` |
| `get_training_overview` | `days` 7 to 90 (28) | `totals`, `weeks[]`, `byTargetArea`, `recentWorkouts[]`, `recentMovements[]`, `streak`, `readiness`, `preferences`, `openWorkout` (true, false, or null = unknown), `writesLeftToday`, `notes[]` |
| `list_workouts` | `days` 1 to 90 (14), `limit` 1 to 50 (20) | `workouts[] {activityId, date, time, title, type, targetArea, durationMin, volumeLb, source}`, `truncated` |
| `get_workout` | `activityId` | `weightBasis`, `movements[] {movementId, name, accessory, armHeight, armAngle, topWeightLb, workingSets, totalReps, volumeLb, sets[]}` |
| `get_movement_history` | `movementId`, `limit` 1 to 20 (8) | `armHeight`, `armAngle`, `stats {totalSets, best1RMLb, latest1RMLb}`, `sessions[] {date, topWeightLb, sets, reps, volumeLb}` |
| `find_movements` | `query`, `muscleGroup`, `bodyRegion`, `accessory`, `onMachine`, `doneByProfile`, `limit` 1 to 50 (20) | `movements[] {movementId, name, muscleGroups, accessory, armHeight, armAngle, onMachine, countReps, canPlan}` |
| `get_readiness` | none | `muscles[] {muscle, readiness}`, `lowest[]`, `provenance {basis, windowHours, frozenAt}` |
| `get_daily_lift` | `date` (today) | `status` none, planned or completed; `workout {workoutId, title, durationMin, blocks[]}` |
| `get_daily_lift_settings` | `date` (today) | `settings {split, goal, length, blockSetup}`, `effective {date, goal, goalSource, minMinutes, maxMinutes, lengthSource, blockSetup, nextDay}`, `options`, `updatedAt` |
| `validate_daily_lift_plan` | `plan`, `date` (optional) | `ok`, `errors[]`, `warnings[]`, `estimatedMin`, `workingSets`, `serverChecked`, `plan` (normalised), `blockSetup`, `blockSetups[] {block, accessory, armHeight, armAngle, mixed}`, `setupChanges {gearSwaps, armMoves, ...}` |
| `create_daily_lift` | `plan`, `date` (today) | `result` created or unchanged, `workoutId`, `estimatedMin`, `workingSets` |
| `clear_daily_lift` | `date` (today) | `result` cleared or nothing_to_clear |

Run `python3 -m workout_mcp --print-tools` for the full input and output schemas.

### Plan format

```json
{
  "title": "Plan title, one line, at most 60 characters",
  "description": "Optional, at most 300 characters, no links",
  "blocks": [
    {
      "rounds": 3,
      "restSec": 45,
      "items": [
        {"movementId": "<movementId from find_movements>", "reps": 10},
        {"movementId": "<another movementId>", "seconds": 40, "restSec": 60}
      ]
    }
  ]
}
```

- 1 to 8 blocks; each block has 1 to 12 items and repeats them `rounds` times (1 to 5, default 1).
- Each item has `reps` (1 to 30) or `seconds` (10 to 120), never both. Either way the movement must be used on the
  machine with rep counting (a timed item is a timed set of such a movement).
- `restSec` (0 to 180) is the rest after each item: the item's own value, else the block's, else 30.
- At most 60 working sets in total. Plans estimated at over 90 minutes get a warning.
- Titles and descriptions are plain text: no web addresses or `scheme:` links (`javascript:`, `data:`, `mailto:`,
  `tel:` ...), no control, invisible or line/paragraph-separator characters (descriptions may hold line breaks).
- With companion API 2.1 the profile's block setup rule applies: under `same` (the default) every movement of a block
  uses the same accessory, arm height and arm angle; under `same_gear` the same accessory; `any` has no rule. A
  movement without an arm position in the catalog must be alone in its block. `get_daily_lift_settings` says which
  rule a profile has; `find_movements` shows each movement's setup.
- With companion API 2.2 (`planFeatures` in `get_daily_lift_settings` and `validate_daily_lift_plan`; on trainer
  backend v125) an item may also carry `"warmUpSet": true`, `"lastSet": "burnout"` or `"dropSet"`,
  `"eccentric": true` or `"chains": true`, and `"spotter": true` (see Safety), and the plan a `"durationSec"`.
  For example `{"movementId": "<id>", "reps": 10, "warmUpSet": true, "lastSet": "burnout"}` in a 4-round
  block is one warm-up set, two working sets and a last set to failure.

### Units and provenance

- Weights are pounds. `weightBasis` says what a weight means:
  - `displayed`: the weight the trainer displayed for the set (per handle, or the whole bar for a bar movement).
  - `as-recorded`: the number exactly as the trainer stored it, from an older companion that does not report
    display units. For some accessories older rows count both motors; nothing is converted or guessed.
  - `mixed`: a mix of the two.
- `volumeLb` counts every motor in use, as the trainer records it.
- Readiness and streaks carry `provenance` (how they were estimated, over which window, or when a value was frozen),
  so a model can tell a fresh estimate from an old snapshot.

## Errors

- Problems with the tool call itself or with the companion (bad arguments, unknown ids, the companion being down, a
  refused plan) come back as a normal tool result with `isError: true` and one readable sentence, so the model can fix
  its call and try again.
- Protocol problems (malformed JSON, unknown methods, unknown tools, unsupported protocol versions) are JSON-RPC
  errors.
- Features an older companion lacks are reported as "not available on this server" instead of failing.

## Protocol support

- Transport: stdio, newline-delimited JSON-RPC 2.0. Nothing but protocol messages is written to stdout.
- Current MCP (`2026-07-28`): per-request `_meta`, `server/discover`, cache hints on `tools/list`.
- Earlier MCP (`2025-11-25`, `2025-06-18`, `2025-03-26`, `2024-11-05`) through `initialize`: older versions get the
  fields they understand (no `structuredContent`, titles or output schemas before `2025-06-18`; no annotations before
  `2025-03-26`).
- Tools only (no resources or prompts). Every tool result carries `structuredContent` and exactly one text block with
  the same JSON. Tool annotations mark the read tools read-only and `clear_daily_lift` destructive.
- Requests are handled concurrently; `notifications/cancelled` drops the reply of a running call.
- Lenient on purpose, for small models and simple clients: integer and boolean arguments sent as text (`"14"`,
  `"true"`) or as whole floats (`14.0`) are converted before they are checked, and an object or list sent as JSON text
  is decoded; `params: null` counts as no params; JSON-RPC batches are accepted in every protocol version (the
  `2025-06-18` revision dropped batches; this server still answers them, at most 100 messages each). A line nested
  more than 64 levels deep is a parse error.
- Small caches, per process: `/v1/me` 60 s, the movement catalog 6 h, a profile's movement statistics 2 min,
  `/v1/status` 20 s. The write tools read `/v1/status` fresh before writing and forget it afterwards; the companion
  checks the token's grants again on every write, so a grant removed within the 60 s is still enforced there.

## Companion API

The server needs the companion's `/v1` read routes. A companion that also offers status, readiness, preferences,
display units and the Daily Lift routes unlocks the rest. See [docs/COMPANION_API.md](docs/COMPANION_API.md) for the
exact routes and fields used.

## Daily Lift runner

`python3 -m workout_mcp.daily` plans the day's Daily Lift with a model you run yourself and saves it through this MCP
server, with no chat client involved. It is meant to be started once or twice every morning (launchd, cron, a
scheduled task) and to do nothing when there is nothing to do.

What one run does, per profile:

1. Takes a per-profile lock and reads its ledger: a date that is already handled ends the run at once.
2. Starts the MCP server as a child process over stdio and reads, with read tools only: the profile and its write
   grant, the training overview (the companion and the trainer backend answer, the trainer's calendar date, whether a
   workout is in progress), the date's Daily Lift, the recent workouts, the movements done before and muscle
   readiness.
3. Stops without asking the model when the date already has a Daily Lift (it is kept, never replaced), when a
   workout is in progress (or the companion cannot tell, see `policy.require_known_idle`), when no Daily Lift change
   is left for today (`writesLeftToday` is 0), or when too few movements can be planned.
4. Reads the profile's Daily Lift settings with `get_daily_lift_settings` (companion API 2.1; see "Settings and
   goals"), then checks the model server: optional health URL, the model is listed by `GET /models`, optional load
   call.
5. Gives the model a short brief (recent workouts, days since each muscle group was trained, readiness, the candidate
   movements), then a capped read-only step in which the model may look up details with the read tools. The runner
   fixes the profile of every call, and the write tools are never offered.
6. Asks for the plan with `response_format: json_schema`. The schema allows only the candidate movement ids
   (movements the profile has done with a recorded weight, on the machine, rep-counted) and has no field for weights.
   With `policy.modes` (and a companion that takes modes) every item must also say `warmUpSet`, `lastSet`,
   `eccentric`, `chains` and `spotter`; otherwise there are no mode fields. Under a block setup rule each block may
   only use the movements of one setup group.
7. Checks the answer with its own policy (length, sets, movements, plain text, and with settings the goal's ranges and
   the block setup rule) and with `validate_daily_lift_plan`; up to two repair rounds send the problems back to the
   model. A plan whose only problem is its length first gets its block rounds changed within the goal's rounds.
8. Saves the plan with `create_daily_lift`. The runner calls the write tool itself; the model cannot.
9. Writes the ledger atomically, appends one line to the run log and exits with a code that says what happened.

**Any failure keeps what the trainer already shows.** Nothing is saved unless every check passed, an existing Daily
Lift is never replaced or cleared, and nothing is retried in a loop: a failed run ends, and the next scheduled run
starts fresh, with at most `max_attempts_per_day` model attempts per date. Plans never carry weights or training
modes, so the trainer's own starting-weight logic decides every load.

### Try it

```sh
python3 -m workout_mcp.daily --example-config > ~/.config/workout-mcp/daily.json   # then edit it
python3 -m workout_mcp.daily --check      # settings, model server, MCP server, profiles; plans nothing
python3 -m workout_mcp.daily --dry-run    # plans and checks, prints the plan as JSON, saves nothing
python3 -m workout_mcp.daily              # plans and saves
```

More options: `--profile KEY` (one profile), `--date YYYY-MM-DD` (yesterday to two weeks ahead, the trainer's
calendar), `--debug` (also keeps the prompts and answers, see below), `--quiet`, `--version`.

### Runner settings

The settings file is `--config PATH`, else `$WORKOUT_MCP_DAILY_CONFIG`, else `daily.json` next to the server's
`config.json` (`~/.config/workout-mcp/daily.json`). `--example-config` prints a starting point:

```json
{
  "model": {
    "base_url": "http://127.0.0.1:8000/v1",
    "model": "<model id, as listed by GET /v1/models>",
    "api_key_file": "~/.config/workout-mcp/model-api-key",
    "request_timeout_s": 600,
    "extra_body": {}
  },
  "mcp": {
    "env": {
      "WORKOUT_MCP_URL": "https://trainer.example.org",
      "WORKOUT_MCP_TOKEN_FILE": "~/.config/workout-mcp/token"
    }
  },
  "profiles": ["profile-a"],
  "policy": {"duration_min": [20, 45], "max_sets": 30}
}
```

The file holds no secrets. The model server's API key comes from `model.api_key_file` (a file only you can read,
`chmod 600`) or from the environment variable named in `model.api_key_env`; it is sent only to `base_url`, never to
the health URL. The companion token stays in the MCP server's token file (`WORKOUT_MCP_TOKEN_FILE` in `mcp.env`);
`WORKOUT_MCP_TOKEN` itself is refused in this file. Unknown settings are errors, and keys that start with `_` are
comments.

| Setting | Default | Meaning |
|---|---|---|
| `model.provider` | `openai` | `openai`: any server with the OpenAI chat interface, at home or hosted. `anthropic`: Claude, through Anthropic's own library (`pip install anthropic`); then leave out `base_url`, and set `model.model` to a Claude model such as `claude-opus-5-6` |
| `model.effort` | `default` | Claude only: how much it thinks before it answers, `low` to `max` |
| `model.base_url` | required | OpenAI-compatible API, for example `http://127.0.0.1:1234/v1`. Plain `http` only to this computer unless `model.allow_insecure_http` |
| `model.model` | required | Model id as `GET /v1/models` lists it |
| `model.api_key_file`, `model.api_key_env` | none | Where the API key comes from (at most one of them) |
| `model.health_url` | none | A health URL to check first (no key is sent to it). Any 2xx answer counts as ready, plain text included, unless its JSON `status` says otherwise (for example `{"status": "loading"}`) |
| `model.load_endpoint` | `false` | Call `POST {base_url}/models/{model}/load` first (servers that load models on request) |
| `model.wait_minutes` | `20` | How long to wait for a model server that is still starting |
| `model.extra_body` | none | Extra request fields, for example `{"chat_template_kwargs": {"enable_thinking": false}}` |
| `model.structured_output` | `json_schema` | `json_object` or `none` for servers without schema-constrained output; the schema then goes into the prompt |
| `model.request_timeout_s` | `600` | Per model request; a timeout is never retried |
| `model.chat_retries` | `1` | Retries after a refused connection or a busy answer |
| `model.max_tokens`, `model.tool_max_tokens` | `2048`, `1024` | Answer limits for the plan and the read-only step |
| `model.temperature`, `model.seed` | `0.3`, none | Sampling |
| `model.max_tool_calls` | `6` | Read-only tool calls the model may make; `0` skips that step |
| `model.tool_phase_s`, `model.tool_result_chars` | `300`, `6000` | Time and text budget of the read-only step |
| `model.repair_rounds` | `2` | `0` to `2` |
| `model.ca_file` | none | Extra CA bundle for an https model server with a private certificate authority |
| `mcp.env` | none | Environment for the MCP server, for example `WORKOUT_MCP_URL` and `WORKOUT_MCP_TOKEN_FILE` |
| `mcp.config` | none | The MCP server's own settings file (passed as `--config`) |
| `mcp.command`, `mcp.cwd` | this package | Another command to start the MCP server, and its folder |
| `mcp.protocol` | `auto` | `modern`, `legacy` or `auto` (modern first) |
| `mcp.start_timeout_s`, `mcp.call_timeout_s` | `30`, `120` | MCP server start and per-call limits |
| `profiles` | the token's only or default profile, else everybody it may change | Profile keys to plan, in this order |
| `time_zone` | this computer's | Used only until the trainer's calendar date is known |
| `state_dir` | per-user state folder | Locks, ledger, run log and debug files |
| `deadline_minutes` | `45` | The whole run stops after this |
| `notify_command` | none | A command (list of words) run after each profile with `WORKOUT_MCP_DAILY_OUTCOME`, `_EXIT`, `_DATE`, `_PROFILE` (the log reference), `_DRY_RUN` and `_MESSAGE` in its environment |
| `log_level` | `info` | `quiet`, `error`, `info` or `debug` |

The policy can only tighten the plan rules; weights cannot be switched on, and training modes only as the plan's
mode fields (`policy.modes`).

| Policy setting | Default | Meaning |
|---|---|---|
| `policy.duration_min` | `[20, 60]` | Allowed estimated length in minutes (each set: setup plus time per rep, plus rests) |
| `policy.max_sets` | `60` | Working sets per plan |
| `policy.reps` | `[3, 20]` | Reps per set |
| `policy.rest_s` | `[0, 180]` | Rest after a set, in seconds |
| `policy.max_rounds` | `5` | Rounds per block |
| `policy.blocks` | `[1, 8]` | Blocks per plan |
| `policy.max_items_per_block` | `6` | Sets per round of a block |
| `policy.movements` | `[3, 10]` | Different movements per plan |
| `policy.max_sets_per_movement` | `8` | Sets of one movement |
| `policy.candidate_days` | `90` | Movements done within this many days are candidates (older ones only when too few) |
| `policy.min_candidates`, `policy.max_candidates` | `3`, `40` | Fewer candidates than the minimum: no plan (exit 65) |
| `policy.overview_days`, `policy.recent_days` | `28`, `14` | What the brief covers |
| `policy.skip_if_trained_today` | `true` | No plan for today once a workout was done today |
| `policy.require_known_idle` | `true` | Save only when the companion says no workout is in progress. A companion that cannot tell (`openWorkout: null`) makes every run wait (exit 75); `false` saves without that check, and the runner starts its MCP server with the same setting (`WORKOUT_MCP_REQUIRE_KNOWN_IDLE`, which `mcp.env` may not set) |
| `policy.max_attempts_per_day` | `2` | Model attempts per date; a run whose save the write budget refused does not use one |
| `policy.rest_worked_days` | `1` | With no split day, a muscle group that was the primary group of a movement done this many days back (today included) rests: its movements are left out unless too few others would be left (fewer than twice the plan's fewest movements); core groups never rest; `0` turns it off |
| `policy.title_prefix` | `"Daily Lift"` | Put in front of every saved title: "Daily Lift: Push — Chest, Shoulders & Triceps" (the day is added when the model's title lacks it); `""` for none. The model is asked for a title short enough to fit 60 characters |
| `policy.rest_max_s` | `180` | Most seconds of rest after any set |
| `policy.rests_per_block` | `12` | Most movements per block with a rest after them; the others get `restSec` 0, so their next set follows straight away. When this or `rest_max_s` limits anything, every rest is 0 to the cap (the goal's lowest rest no longer applies) and the prompt's set budget assumes the shorter rests, so the length comes from more sets and blocks |
| `policy.set_seconds` | `20` | The time model: seconds every set takes besides its reps (getting to it, setting up, the breather before it). `20` is the trainer builder's own figure; a person's real pace is usually far slower, and a plan sized at 20 s fills its length with rests |
| `policy.rep_seconds` | `4` | Seconds per rep in the time model (the builder's figure is 4) |
| `policy.modes` | `false` | Plans use the trainer's modes (warm-up first sets, burnout or drop-set last sets, eccentric, chains, spotter) the way its coached programs do. Only when the companion lists `"modes"` in `dailyLiftFeatures` (2.2 on backend v125); otherwise the run plans without modes and says so in its notes. A plan with no mode at all is sent back to the model once |
| `policy.max_drop_sets` | `1` | Drop sets per plan with `policy.modes` (`0`: none) |
| `policy.send_duration` | `false` | Send the plan's length at this pace (`set_seconds`, `rep_seconds`; kept inside the server's range) as `durationSec`, so the trainer shows a real length instead of the builder estimate. Needs `"durationSec"` in `dailyLiftFeatures` |
| `policy.follow_settings` | `true` | Plan by the profile's Daily Lift settings when the companion has them (API 2.1); `false` plans by this policy alone |

### Settings and goals

With companion API 2.1 the person's Daily Lift settings (changed in the phone app) decide the plan, and the runner
reads them through `get_daily_lift_settings` at the start of each run:

- **Goal.** `strength`, `muscle` or `endurance` (a profile set to follow its trainer goal gets the mapped one). The
  goal picks a goal profile, which replaces `policy.reps`, `rest_s`, `max_rounds`, `max_items_per_block`, `movements`
  and `max_sets`:

  | Goal profile | Reps (most sets) | Rest | Movements per block | Rounds | Movements | Sets at most | Notes |
  |---|---|---|---|---|---|---|---|
  | `strength` | 3-6 | 120-180 s | 1-2 | 3-5 | 3-6 | 30 | compound movements first |
  | `muscle` | 6-15 (8-12) | 45-90 s | 2-3 | 3-4 | 4-8 | 40 | may end with a core block |
  | `endurance` | 12-20 | 0-45 s | 3-6 | 2-4 | 5-12 | 60 | may end with a core block |

  `goals.<goal>` in the settings file changes a profile (`reps`, `typical_reps`, `rest_s`, `items_per_block`,
  `rounds`, `movements` as `[fewest, most]`; `max_sets`; `core_finisher`, `compounds_first` as `true`/`false`); every
  value stays inside the plan rules. The fewest movements per block applies only when the block's setup group has that
  many.
- **Length.** The effective `minMinutes`-`maxMinutes` replaces `policy.duration_min`.
- **Day.** With a split, the companion names the next day of the rotation (for example push). Only movements whose
  primary muscle group (the first one the catalog lists) is one of the day's groups are candidates, and the title
  names the day (`Push: ...` unless the model's title already does). Muscle and endurance plans on a split day without core may end with one short core
  block (at most 2 movements and 6 sets).
- **Block setup.** The brief lists the candidates in setup groups (accessory, arm height, arm angle), each block must
  stay inside one group under `same` (or one accessory under `same_gear`), and the model is asked to order the blocks
  so that the setup changes as few times as possible.

A companion older than 2.1 has no settings: the run log notes it and the policy decides as before. When the settings
cannot be read because the companion or the backend is not available, the run stops (exit 75) instead of planning by
other rules.

### Two versions of each day, and Oura

With `policy.tiers` on, every Daily Lift gets a second, lighter version cut from the checked plan: every movement
stays, in its order, no drop sets, eccentric or chains, at most one burnout (warm-up sets and spotter stay), fewer
rounds and, when that is not enough, fewer blocks from the end (core finisher blocks first, never the first block).
It takes about `lower_share` (0.7) of the full plan's minutes and is always shorter; the server checks it too. A full
plan too short for a lighter version keeps only itself (the run log notes it).

Which version goes on the trainer: with `oura_app` set and the person's Oura account connected (through the coach
service below), the day's Oura scores decide (readiness under `tier_readiness_min`, 70, or sleep under
`tier_sleep_min`, 60, or a "limited" resilience: the lighter one); otherwise `default_tier` (`higher`). Both
versions are kept in `<state_dir>/tiers/<profile ref>/<date>.json` so the coach service can switch between them.

### One person's settings

`profile_policy` changes policy settings for one profile, on top of `policy`, for example a household where one
person moves between sets faster:

```json
"profile_policy": {"profile-b": {"set_seconds": 70, "rep_seconds": 2}}
```

Every policy setting but `require_known_idle` (which the MCP server applies to every profile) can be set this way.

### What each person told their coach

The coach service (below) saves notes for the planner from each person's own conversation, one owner-only file per
profile in `<state_dir>/notes/<profile ref>.json` (`workout_mcp/planner_notes.py`). When the runner plans a date it
reads that profile's notes that count for the date (at most 8, newest first):
- the movements a note's `avoid` terms name leave the candidates ("lunges" matches "Reverse Lunge"), unless fewer than
  `min_candidates` (or the plan's least movements) would remain; then they stay and the brief says so;
- the notes go at the end of the brief as the person's own feedback, with the candidates their `prefer` terms name.
  The plan rules still decide; a note never overrides them.

One profile's notes never reach another profile's plan. `policy.planner_notes: false` turns this off (the notes are
kept). Without notes nothing changes.

### Exit codes

| Code | Meaning |
|---|---|
| `0` | Saved, saved before, the date already has a Daily Lift, skipped by policy, or a dry run |
| `2` | Bad command line |
| `64` | `--date` outside yesterday to two weeks ahead |
| `65` | No acceptable plan: still invalid after the repair rounds, too few candidate movements, or no attempts left for the date |
| `69` | The companion has no Daily Lift routes, so nothing can be saved (`--dry-run` still works) |
| `70` | Internal error |
| `75` | Temporary, try later: another run holds the lock, a workout is in progress or its state is unknown, the companion, backend or model is not available, the deadline passed, the write budget is used up, or the result of a save is unknown (the next run checks the date first) |
| `78` | Settings problem, including a refused API key, a model the server does not list, or a profile without a write grant |

With several profiles the most serious code wins. A dry run prints one JSON document per profile: the plan with
movement names (with settings also `settings`, each planned movement's setup in `movementSetups` and the plan's
`setupChanges`), or the outcome and the reason.

### What it keeps

Everything lives in `state_dir` (macOS `~/Library/Application Support/workout-mcp/daily`, Linux
`$XDG_STATE_HOME/workout-mcp/daily` or `~/.local/state/workout-mcp/daily`), owner-only: the folder `0700`, files
`0600`.

- `ledger/<hash>.json`: per date, the outcome, the attempts and the saved workout id (file names are hashes of the
  profile key). Rewritten atomically; entries older than 60 days are dropped.
- `runs.jsonl`: one line per profile run with the outcome, exit code, reason, timings, token counts, problem codes,
  the plan's shape (blocks, sets, minutes), what decided it (`settings`: settings or policy, goal, day type, length,
  block setup) and its `setup` changes (gear swaps and arm moves). No prompts, titles, movement names or ids, keys or
  tokens; the profile appears as a log reference (`p-` and eight letters). Rotated at 1 MB.
- `debug/` (only with `--debug`): the prompts and the answers of a run, which contain training data. The newest 20
  are kept.
- `locks/`: one lock file per profile; the lock is released when the run ends, even after a crash.

### Schedule it

On macOS, `examples/launchd/workout-mcp-daily.plist` is a template. Replace the `@...@` placeholders, save it as
`~/Library/LaunchAgents/<label>.plist`, try the same command by hand with `--dry-run`, then load it:

```sh
plutil -lint ~/Library/LaunchAgents/<label>.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/<label>.plist   # start using it
launchctl bootout gui/$(id -u)/<label>                                   # stop using it
```

It starts the runner twice each morning; the second start does nothing when the first one succeeded. If the
computer is asleep at a start time, launchd starts the run after it wakes. On Linux, a systemd timer or a cron entry
that runs the same command works the same way.

### Model servers

Any server with the OpenAI chat completions API works: oMLX, LM Studio, Ollama (`/v1`), llama.cpp's
`llama-server`, vLLM.

- Schema-constrained output (`json_schema`) is requested; every answer is checked anyway. When a server answers with
  a `Warning` header (some say so when they did not apply the schema), the run log records `formatWarning`.
- Reasoning models: turn reasoning off through `extra_body` when the server allows it, or raise `max_tokens`.
  `<think>` blocks and code fences around the JSON are removed before it is read.
- `load_endpoint` is for servers that load models with `POST /v1/models/{model}/load`; others load the model on the
  first request, and `wait_minutes` and `request_timeout_s` cover a slow first answer.
- Servers or models without tool calling: set `model.max_tool_calls` to `0`. The plan step then works from the brief
  alone; a server that refuses the tool request (HTTP 400) ends the run with a settings error that says so.
- The runner sends nothing anywhere but the model server and the MCP server it starts. Proxy environment variables
  are ignored and redirects are not followed, so prompts and the key cannot be sent elsewhere.

## Coach service

`python3 -m workout_mcp.service --config coach.json` is a small HTTP service for a phone app: the morning brief on
today's Daily Lift, a report on each finished workout, a chat about workouts and today's plan (all written by the same
local model as the runner), the day's Oura scores, and switching today's Daily Lift between its two versions (one
companion write, refused once the workout started or when the day's Daily Lift was changed elsewhere). In the morning
it re-checks a day that was planned before the Oura scores were in and switches to the version they point to
(`auto_switch`), never after a person picked one. Each person has their own conversation; what they say that should
shape coming workouts becomes a note for the runner (above), which they can see and remove in the app. The routes
are in `docs/COACH_API.md`.

The coach's words are short by design, for a phone: the brief is a headline, one line and up to two tips; a workout's
report is a headline, one line and what to do next time, with the workout's figures against the last one like it and
up to three movements worth a look (heavier, faded across the sets, lighter, held steady), worked out from the numbers
rather than written by the model. Chat answers are one or two sentences unless a list is asked for.

- It reads the runner's settings file (`daily_config`) for the model, the MCP environment, the state folder, the tier
  rule and `oura_app`; `mcp_env` changes the MCP environment for the service (for example its own token file, which
  needs read and write on its profiles to switch versions).
- Who may ask: the home server, which checks the phone first and proves itself with the key in `server_key_file` (an
  owner-only file with one line; `manage_gym.py coach` in the server makes it). Without the home server's coach setting it
  also works behind `tailscale serve` (`tailscale serve --bg --set-path /coach http://127.0.0.1:8748/coach`): then every
  request must carry a `Tailscale-User-Login` listed in `allowed_logins`.
- `listen` is this computer only. When the home server runs on another one, let `tailscale serve` take it there, with the
  command above, and give the server `https://<this computer>.<your tailnet>.ts.net/coach`. The server's computer has to
  find that name. Where Tailscale's DNS is switched off, one line in its `/etc/hosts` does it: the `100.…` address of
  this computer and the name.
- `name` is what the coach calls itself. Empty (the default): what the home server's settings say, or "Coach".
- `profiles` limits whom it coaches. Empty (the default): everybody its token may read, as the home server names them. A
  person added there is known here within five minutes.
- Oura: register an API application at https://cloud.ouraring.com/oauth/applications with the redirect URI
  `<public_url>/v1/oura/callback`, save its client secret in an owner-only file and point an owner-only application
  file at it (`oura.OuraApp.load`: `client_id`, `client_secret_file`, `redirect_uri`, `token_dir`, `scopes`). Each
  person then connects their own Oura account from the app (Oura's sign-in page, OAuth with PKCE); their tokens stay
  in `token_dir`, owner-only.
- A person who already has an Oura application of their own (from another tool they connected Oura to) can keep it:
  add it under `"profiles": {"<key>": {"client_id": ..., "client_secret_file": ...}}` in the application file, and
  that person signs in and refreshes with it. Their existing connection can come along too: save it as
  `token_dir/<key>.json` (`access_token`, `refresh_token`, `expires_at` in epoch seconds, owner-only). The first read
  refreshes it. Oura refresh tokens work only once, so after that the other tool's copy stops working. A new sign-in
  through the coach needs `<public_url>/v1/oura/callback` added to that application's redirect URIs.
- Morning notices (optional): `notify_command` is a program (and its arguments) that delivers one notice, given as
  JSON on standard input, to the person's phone however your household does that (a push service, a message, a
  shared database the phone watches). Once each person's day is settled (Oura's scores in, or `notify_wait_hour`
  without them, from `notify_from_hour` on) the service sends one notice with today's plan and version, and one update
  if the version changes later that morning. Exit 0 means delivered; anything else is retried on the next check. The
  notice's `id` stays the same across tries. Details in `docs/COACH_API.md`.
- Away (vacation): `PUT /v1/profiles/{p}/away {"back": "YYYY-MM-DD"}` pauses that person's Daily Lift and morning
  notices until the morning they are back; `DELETE` ends it early. The runner reads it from `<state_dir>/away/`, so it
  works whether or not the coach service is running. Details in `docs/COACH_API.md`.
- `examples/coach.example.json` and `examples/launchd/workout-mcp-coach.plist` are templates. `--check` shows what the
  service reaches; `--tier-check` runs the morning re-check once; `--notices` runs it and sends any morning notice
  that is due, once.

## Development

```sh
python3 -B -m unittest discover -s tests -t .
```

The tests use synthetic data and a fake companion on a loopback port; they need no network access and no real
trainer. `tests/test_py39.py` also runs the files under Python 3.9 when one is installed (set
`WORKOUT_MCP_TEST_PY39` to choose the interpreter).

`tests/live_smoke.py` is an optional read-only check against a real companion. It prints only statuses, timings and
counts, and never calls the write tools:

```sh
WORKOUT_MCP_URL=http://127.0.0.1:8801 WORKOUT_MCP_TOKEN_FILE=/path/to/token python3 -B tests/live_smoke.py
```

## Licence

Not chosen yet; see [LICENSE](LICENSE).
