# Companion API used by Workout MCP

Workout MCP talks only to a companion API under `/v1`. This page lists every route and field it reads, what it does
when a route is missing, and how errors are mapped. Values shown are placeholders.

## Requests

- Base URL from the configuration; every path below is appended to it.
- Headers: `Accept: application/json`, `User-Agent: workout-mcp/<version>`, `Connection: close`,
  `Authorization: Bearer <token>` when a token is configured, `Content-Type: application/json` on requests with a
  body, and `If-None-Match: *` on the Daily Lift save. No `Origin` header is ever sent, no cookies are kept, proxies
  are not used and redirects are not followed. `Host` is the host of the configured URL, so a companion that checks
  `Host` must list that name (for example in its `listen.allowed_hosts`).
- Replies larger than 8 MB are refused.
- Read timeout `timeout_s` (default 20 s); write timeout `write_timeout_s` (default 30 s).

## Routes

| Route | Used for | Needed |
|---|---|---|
| `GET /v1/health` | `--check` | yes |
| `GET /v1/me` | profiles the token can read and write | yes |
| `GET /v1/movements` | movement catalog (cached 6 hours) | yes |
| `GET /v1/profiles/{profile}/summary` | streak and all-time totals in the overview | yes |
| `GET /v1/profiles/{profile}/activities?limit=&offset=` | workout list, overview | yes |
| `GET /v1/profiles/{profile}/activities/{activityId}` | `get_workout` | yes |
| `GET /v1/profiles/{profile}/movements` | per-movement stats: plannable movements, recent movements (cached 2 minutes) | yes |
| `GET /v1/profiles/{profile}/movements/{movementId}?limit=` | `get_movement_history` | yes |
| `GET /v1/profiles/{profile}/custom-workouts/{workoutId}` | blocks of an assigned Daily Lift | optional |
| `GET /v1/status` | calendar day and zone, open workout, write budget, Daily Lift support (cached 20 s; read fresh right before every write) | optional |
| `GET /v1/profiles/{profile}/readiness` | `get_readiness`, overview | optional |
| `GET /v1/profiles/{profile}/preferences` | overview (whitelisted fields only) | optional |
| `GET /v1/profiles/{profile}/daily-lift?from=&to=` | `get_daily_lift`, pre-checks of the write tools | optional |
| `GET /v1/profiles/{profile}/daily-lift/settings?date=` | `get_daily_lift_settings`, the block setup rule of the plan tools (cached 1 minute); API 2.1 | optional |
| `POST /v1/profiles/{profile}/daily-lift/{date}/validate` | companion dry run of a plan (changes nothing) | optional |
| `POST /v1/profiles/{profile}/daily-lift/{date}` | `create_daily_lift` | optional |
| `DELETE /v1/profiles/{profile}/daily-lift/{date}` | `clear_daily_lift` | optional |

Workout MCP never calls any other route. In particular it never calls routes that set or suggest weights.

## Fields read

Only these fields are read; everything else in a reply is ignored. Lists may come as `items[]` or as a bare array.

- `/v1/me`: `profiles[] {key, canWrite}` (plus `name` only when `expose_profile_labels` is on), `apiVersion`
  (falls back to `version`).
- `/v1/movements`: `items[] {id, name, shortName, family, muscleGroups[], bodyRegion, accessory, onMachine,
  countReps, twoSided, generic, armHeight, armAngle}`. The arm fields (API 2.1: `high`, `middle`, `low` or null) are
  passed on only when the catalog has them, and their presence switches the block setup check on.
- `/summary`: `streak {currentWeeks, maxWeeks}`, `totals {workouts, durationSec, volumeLb, avgWorkoutsPerWeek}`,
  `provenance.streak`.
- `/activities`: `items[] {id, start, title, workoutType, targetArea, durationSec, volumeLb, reps, source}`, `total`.
- `/activities/{activityId}`: `start, title, workoutType, targetArea, durationSec, volumeLb, reps, calories, source`;
  `movements[] {movementId, name, block, reps, topWeightLb, volumeLb, offMachine, units {accessory, twoSided,
  weightBasis}, sets[]}`.
- Sets (in activities and movement sessions): `reps, durationSec, weightLb, warmUp`, the mode flags, and
  `units {displayedLb, repsPerSide}`.
- `/movements`: `items[] {movementId, name, totalSets, lastPerformed, best1RMLb, latest1RMLb}`.
- `/movements/{movementId}`: `stat {name, totalSets, lastPerformed, best1RMLb, best1RMDate, latest1RMLb}`,
  `movement {name, accessory, twoSided, countReps, onMachine}`, `sessions[] {date, topWeightLb, reps, volumeLb,
  sets[]}`.
- `/v1/status`: `calendar {date, timeZone}`, `profiles[] {key, openWorkout, writeBudget {remaining}}`,
  `backend {dailyLiftRoutes}`, and (2.2) `companion {dailyLiftFeatures}`: `"modes"` when Daily Lift plans may carry
  `warmUpSet`, `lastSet`, `eccentric`, `chains` and `spotter`, `"durationSec"` when they may carry a planned length
  (both need trainer backend v125). Without the list neither is sent. `openWorkout` `null` (or a missing route)
  means unknown: today's Daily Lift is then not changed unless `require_known_idle` is off.
- `/v1/movements` (2.x): `disabledModes[]` per movement (`eccentric`, `chains`, `spotter`, `burnout`, `dropSets`, ...);
  a plan never sets a mode the movement turns off.
- `/readiness`: `muscles[] {muscle, readiness}`, `basis`, `workoutsInWindow`, `window {hours}`, `frozenAt`,
  `asOf`, `provenance`.
- `/preferences`: `level`, `primaryGoal {name}`, `goals[] {name}`, `workoutsPerWeek`, `durationMinSec`,
  `durationMaxSec`. Nothing else from preferences is passed on.
- `/daily-lift`: `items[] {date, workoutId, title, durationSec, assignedAt, status, activityId, provenance}`.
- `/custom-workouts/{workoutId}`: `title`, `durationSec`, `blocks[] {rounds, items[] {movementId, name, reps,
  seconds, restSec}}`.
- `/daily-lift/{date}/validate`: `ok`, `errors[]`, `summary`, `workoutId`, `sameAsEarlier`.
- `/daily-lift/settings`: `profile`, `settings`, `effective {date, goal, goalSource, tonalGoal, minMinutes,
  maxMinutes, lengthSource, blockSetup, nextDay {type, label, muscleGroups, reason}}`, `options`, `updatedAt`; passed
  through by `get_daily_lift_settings`. Workout MCP never calls the settings `PUT`.
- `POST /daily-lift/{date}`: `workoutId`, `title`, `durationSec`, `workingSets`, `result`.

### Weights

When a set carries `units.displayedLb`, that number is used and labelled `weightBasis: displayed`. Otherwise the raw
`weightLb` is used unchanged and labelled `as-recorded`. Workout MCP never multiplies or halves a weight to guess
what the trainer displayed. `repsPerSide` is passed on only when the companion reports it.

## Writes

`create_daily_lift` sends the normalised plan from the local check (explicit rounds and rest times) with a
`provenance` field added at the top level:

```json
{
  "title": "...",
  "blocks": [{"rounds": 1, "restSec": 30, "items": [{"movementId": "...", "reps": 10, "restSec": 30}]}],
  "provenance": {"source": "workout-mcp"}
}
```

The dry run (`POST .../validate`) receives the same plan without `provenance`. Neither ever contains weights or
modes. Before writing, the server reads the date's current assignment: if a different workout is assigned it refuses
without writing; if the companion's dry run reports the same plan it returns `unchanged` without writing. Right
before the write it reads `/v1/status` again (not from the cache) and refuses when a workout is in progress, or, for
today's date with `require_known_idle` on, when the companion cannot tell. The save carries `If-None-Match: *`: a
companion that supports it answers 412 instead of replacing a Daily Lift saved in the meantime by another client.

`clear_daily_lift` reads the assignment first and sends nothing when there is none; it makes the same in-progress
check before deleting.

## Older companions

A companion without the optional routes still works for reading:

| Missing | Effect |
|---|---|
| `/v1/status` | today comes from `time_zone` or the system zone; open workouts cannot be detected |
| `/readiness`, `/preferences` | left out of the overview with a note; `get_readiness` says "not available on this server" |
| display units | weights are labelled `as-recorded` |
| Daily Lift routes | `get_daily_lift` and the write tools say "not available on this server"; plans are checked locally only |
| Daily Lift settings and arm fields (API 2.1) | `get_daily_lift_settings` says "not available on this server"; no block setup check; the runner plans by its policy |

## Error mapping

| Companion reply | Meaning in Workout MCP |
|---|---|
| 401 | the token was refused |
| 403 | the token may not read or change this profile (or the companion refuses requests from web pages) |
| 421 | the companion does not answer for the configured host name (add it to the companion's allowed hosts) |
| 404 with "Unknown path", "Unknown route" or "turned off" | not available on this server |
| other 404 | the id was not found |
| 405, 501 | not available on this server |
| 409 | the Daily Lift cannot be changed now (for example a workout is in progress) |
| 412 | the date got another Daily Lift in the meantime; nothing was changed |
| 429 | the companion's write budget is used up |
| other 4xx | the request was refused; the companion's `error` and `errors[]` are shown to the model |
| 3xx, a reply that is not JSON, a reply over the size limit | bad reply |
| 502-504 naming the backend | the trainer backend behind the companion is not available |
| other 5xx, timeouts, refused connections | the companion is not reachable or failed |

A write that times out is reported as "may or may not have been saved"; the model is told to check with
`get_daily_lift` before trying again. Such a write keeps its unit of this server's write budget; a write the companion
refused outright (any 4xx) gives it back.
