# Changelog

## 0.2.0 (unreleased)

Daily Lift settings and coherent blocks, for companion API 2.1 (older companions keep the 0.1.0 behaviour).

- New read tool `get_daily_lift_settings`: the profile's split and the next day of its rotation, goal, workout length
  and block setup rule for a date, passed through from the companion. There is no tool that changes settings; they
  are changed in the phone app.
- `find_movements`, `get_movement_history` and `get_workout` report each movement's `armHeight` and `armAngle`
  (`high`, `middle`, `low` or null) when the companion's catalog has them.
- `validate_daily_lift_plan` and `create_daily_lift` apply the profile's block setup rule before asking the
  companion: with `same`, every movement of a block uses the same accessory, arm height and arm angle; with
  `same_gear`, the same accessory. Problems name the block, its movements and their setups. `validate_daily_lift_plan`
  also returns `blockSetup`, `blockSetups[]` (each block's setup and whether it mixes) and `setupChanges` (gear swaps
  and arm moves in the order the sets run).
- Runner: reads the settings through the new tool. The goal picks a goal profile (`goals.strength`, `goals.muscle`,
  `goals.endurance`: reps, rest, movements per block, rounds, movements and sets), the length replaces
  `policy.duration_min`, the next day limits the candidates to movements whose primary muscle group is one of the
  day's groups and is named in the title. The brief groups candidates by setup, the plan schema allows one setup
  group per block, and the runner's own check gives precise repair messages (setup, per-block, finisher, rounds,
  compounds first, length with how many sets to add or remove). A plan whose only problem is its length gets its
  block rounds changed (within the goal) before the model is asked again.
- Runner: muscle and endurance plans on split days may end with a short core block (at most 2 movements, 6 sets).
- Runner: the run log and the dry run record what decided the plan (settings or policy, goal, day, length, block
  setup) and the plan's gear swaps and arm moves.
- Runner: `policy.follow_settings` (default `true`); `false`, or a companion older than 2.1, plans by the policy as
  before. Settings that cannot be read because the companion or backend is down stop the run (exit 75).

## 0.1.0 (unreleased)

First version.

- MCP server over stdio, standard library only, Python 3.9 or newer.
- Both MCP eras: the current per-request `_meta` protocol with `server/discover`, and the `initialize` handshake for
  earlier protocol versions.
- Read tools: `list_profiles`, `get_training_overview`, `list_workouts`, `get_workout`, `get_movement_history`,
  `find_movements`, `get_readiness`, `get_daily_lift`.
- Plan tools: `validate_daily_lift_plan` (saves nothing), `create_daily_lift` and `clear_daily_lift` (need a write
  grant; hidden in read-only mode).
- Plans never carry weights or training modes; local plan checks mirror the companion's rules and the companion's dry
  run is used when available.
- Weights labelled with their basis (`displayed`, `as-recorded`); provenance passed through for readiness and
  streaks.
- Works with companions that lack the newer routes; missing features are reported as not available.
- Configuration from environment variables or a JSON file; token files must be owner-only.
- Masked logs on stderr; no network traffic except to the configured companion.
- Daily Lift runner, `python3 -m workout_mcp.daily`: plans the day's Daily Lift with any OpenAI-compatible model
  server and saves it through the MCP server (a child process over stdio). Per-profile lock and ledger, read-only
  tool step with a call cap, `json_schema` plan step limited to familiar movements, runner policy plus the server's
  plan check, up to two repair rounds, save by the runner only, masked JSONL run log, sysexits-style exit codes,
  `--dry-run`, `--check`, `--debug`. Any failure keeps what the trainer shows.
- `examples/launchd/` template for running it every morning on macOS (not loaded automatically).

Review fixes before release:

- Writes check "not during a workout" right before writing, with `/v1/status` read fresh. An unknown state (the
  companion reports `openWorkout: null` or cannot be asked) refuses changes to today's Daily Lift unless
  `require_known_idle` / `WORKOUT_MCP_REQUIRE_KNOWN_IDLE` is turned off; the runner passes its
  `policy.require_known_idle` to the server it starts.
- The save sends `If-None-Match: *`; a 412 is reported as "already has a Daily Lift" (nothing changed).
- A write the companion refused outright gives its unit of the per-process write budget back;
  `get_training_overview` reports `writesLeftToday` (the smaller of this server's and the companion's remaining
  budget); the runner stops before asking the model when it is 0, and a save the budget refused does not use one of
  the day's attempts.
- Plans: on-machine movements with rep counting are required whether or not `familiar_movements_only` is on (turning
  it off drops only the recorded-weight rule); text refuses line/paragraph separators and `scheme:` links
  (`javascript:`, `data:`, `mailto:`, `tel:` ...).
- Deeply nested JSON (stdio input, companion and model replies) is a parse error, not a crash.
- A backend outage behind the companion is named as such (runner outcome `backend_unavailable`).
- 412 and 421 companion answers are mapped; tests no longer leave folders in the system temp folder.
