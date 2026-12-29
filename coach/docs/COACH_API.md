# Coach service API (v1)

The coach is the local AI coach for the home gym. The coach service runs on the computer that runs the local model and the
Daily Lift runner. It reads the trainer through the companion API (the same token and tools as the Daily Lift runner),
reads Oura scores for people who connected their Oura account, and answers in the phone app: the morning plan, how
the last workout went, and a conversation.

- Listens on loopback (`listen`, default `127.0.0.1:8748`) under a path (`path_prefix`, default `/coach`). Every route
  below works with and without the prefix.
- Phones ask their home server, at `<server>/coach/v1/...`, with the sign-in they have there. The server passes a route
  of a person on when that phone may act as that person, with `Authorization: Bearer <server key>`. A coach that gets
  another key answers 403, and the phone then hears that the coach doesn't accept this home's key. `/v1/me` of the home
  server says whether there is a coach: `"coach": {"name": "Coach", "path": "/coach"}`.
- Without a home server in front, `tailscale serve` can mount it for phones directly; it adds `Tailscale-User-Login`, which
  must be in `allowed_logins`. (`allow_unauthenticated_loopback: true` is for development on one machine only.)
- Profiles are the home server's profile keys.
- Every answer is JSON (`application/json; charset=utf-8`) except the two Oura browser pages. Errors are
  `{"error": "plain sentence"}` with 400 (bad request), 403, 404 (unknown profile or route), 409 (cannot do it now,
  e.g. the workout started), 502 (the trainer or Oura answered badly) or 503 (`{"error", "retryAfter"}`: the model or
  the trainer is not reachable right now).
- Times are ISO 8601 UTC (`2032-12-11T13:05:00Z`); dates are the trainer's calendar day (`2032-12-11`).

## Routes

### `GET /v1/status`

```json
{"ok": true, "version": "1.0.0", "name": "Coach", "model": {"reachable": true}, "oura": {"configured": true},
 "notices": {"configured": true},
 "profiles": [{"key": "profile-a", "name": "Alex"}, {"key": "profile-b", "name": "Sam"}]}
```

`notices.configured`: the service has a `notify_command` for morning notices (see Morning notices below).

### `GET /v1/profiles/{p}/today`

What the coach says about today. Answers at once; text the coach still has to write is marked pending (`briefPending`,
`lastWorkout.reportPending`) and is written in the background: ask again after a few seconds while anything is
pending (about every 3 s, for up to a minute).

```json
{
  "date": "2032-12-11",
  "profile": {"key": "profile-a", "name": "Alex"},
  "plan": {
    "status": "planned",
    "workoutId": "6b1d…",
    "title": "Daily Lift: Legs — Squat & Hinge",
    "minutes": 66,
    "trainerMinutes": 66,
    "sets": 23,
    "blocks": [
      {"rounds": 4, "items": [
        {"name": "Goblet Squat", "reps": 10, "modes": ["Warm-up", "Chains", "Spotter"]},
        {"name": "Deadlift", "reps": 10, "modes": ["Eccentric", "Spotter"]}]}
    ]
  },
  "tier": {
    "current": "higher",
    "recommended": "higher",
    "reason": "Readiness 90 and sleep 80, so the full plan.",
    "canSwitch": true,
    "alternate": {"tier": "lower", "minutes": 44, "sets": 15}
  },
  "oura": {"connected": true, "day": "2032-12-11", "readiness": 90, "sleep": 80, "hrv": 60, "restingHr": 60,
           "resilience": "solid", "temperature": 0.1},
  "brief": {"text": "Legs, full plan today\n\nRecovered, so go full.\n- Ease into the goblet squats",
            "at": "2032-12-11T13:05:00Z", "headline": "Legs, full plan today", "line": "Recovered, so go full.",
            "tips": ["Ease into the goblet squats"]},
  "briefPending": false,
  "lastWorkout": {
    "activityId": "f3e…", "title": "Daily Lift: Push — Chest, Shoulders & Triceps", "date": "2032-12-10",
    "minutes": 60, "volumeLb": 16000, "sets": 21,
    "report": {"text": "Strong push day\n\nThe bench went up.\n\nNext time: Keep the press where it is.",
               "at": "2032-12-10T21:50:00Z", "headline": "Strong push day", "line": "The bench went up.",
               "next": "Keep the press where it is."},
    "reportPending": false,
    "stats": {"minutes": 60, "volumeLb": 16000, "sets": 21, "reps": 210},
    "compare": {"minutes": 55, "volumeLb": 15000, "sets": 21, "reps": 200, "date": "2032-12-04",
                "title": "Daily Lift: Push — Chest & Back"},
    "standouts": [{"name": "Bench Press", "kind": "up", "text": "50 lb, up from 48"},
                  {"name": "Overhead Press", "kind": "faded", "text": "30 to 26 lb across the sets"}]
  },
  "notes": [
    {"id": "n_3f9a1c2e", "text": "Knees sore after lunges; keep knee-heavy work light.", "avoid": ["lunges"],
     "prefer": [], "from": "2032-12-12", "until": "2032-12-18", "at": "2032-12-11T23:05:00Z"}
  ],
  "away": null
}
```

- `plan` is null when the day has no Daily Lift yet. `plan.status`: `planned`, `in_progress`, `completed`.
  `plan.minutes` is the length at the person's own pace; `trainerMinutes` is what the trainer shows.
  `modes` are display words: `Warm-up`, `Burnout`, `Drop set`, `Eccentric`, `Chains`, `Spotter`.
- `tier` is null when the day's plan has no tiers (made by hand, on the phone, or before tiers existed).
  `current` and `recommended` are `higher` or `lower`; `recommended` is null without Oura numbers for the day.
  `canSwitch` is false once the workout started or was done, or without a saved alternate.
- `oura` is `{"connected": false}` for a person who has not connected Oura, and `{"connected": true, "day": null}`
  while today's scores are not in yet (the ring syncs after waking). Missing numbers are null.
- `brief` / `lastWorkout.report` are null while pending or when the model is offline (`briefPending` false then).
  Both are short by design, for a phone: `headline` (a few words), one `line`, and the brief's `tips` (0–2, a few
  words each) or the report's `next` (what to do next time, or missing). `text` joins them, for apps that show text
  only. A brief or report written before the short form has `text` and `at` only; a report like that is
  written again in the short form while the workout is recent (the old one shows meanwhile, `reportPending` true).
  The brief is written again when the day's version or recommendation changes (Oura scores arriving later).
- `lastWorkout.stats` are the workout's figures; `compare` the last workout of the same kind (null for a first);
  `standouts` up to three movements worth a look, from the numbers alone, best news first: `kind` is `up` (heavier
  than last time), `faded` (lighter across its sets, not a drop set or burnout), `down` (lighter than last time) or
  `held` (the same weight every set). The three come with a short report and are missing on older ones.
- `notes` are the person's notes for the planner that have not expired, newest first (see Notes below).
- `away` is the person's time away (see Away below), today or coming, or null.

### Morning notices

With `notify_command` set (a program and its arguments, as a list), the service sends each person one morning notice
with today's plan once the day is settled: from `notify_from_hour` (default 6) until the end of `tier_check_hours`,
once Oura has today's scores, or at `notify_wait_hour` (default 8) without them, after the brief is written (or right
away when the model is offline). If the version changes later that morning (Oura scores arriving after the notice),
one update follows, unless the person switched the version themselves. Nothing is sent once the workout started.

The program gets one notice as JSON on standard input and exits 0 when it was delivered; a non-zero exit is logged
(its last line of standard error) and tried again on the next check (every `tier_check_minutes`). The `id` is the
same for every try of one notice, so the program can make delivery happen once.

```json
{"id": "profile-a-2032-12-11-morning", "profile": "profile-a", "name": "Alex", "kind": "morning",
 "date": "2032-12-11", "title": "Legs, full plan today", "body": "Recovered, so go full.\n66 min · 23 sets · full plan"}
```

`kind` is `morning` or `update` (title "Now the lighter version" / "Now the full version", body the reason).
What was sent is kept per person in `notices.json` (14 days). `workout-mcp-coach --notices` runs the morning check
and sends what is due once, then exits.

### `POST /v1/profiles/{p}/today/tier`

Body `{"tier": "lower"}` or `{"tier": "higher"}`. Puts that version of today's plan on the trainer (it replaces the
other one) and answers with the new `today`. 409 when the workout started, the day has no saved alternate, or the day's
plan was changed somewhere else; 503 when the trainer is not reachable.

### `GET /v1/profiles/{p}/chat?limit=50`

```json
{"messages": [
  {"id": "m_01", "role": "user", "text": "Is today too much after yesterday?", "at": "2032-12-11T13:10:00Z",
   "action": null},
  {"id": "m_02", "role": "coach", "text": "Your readiness is 62, so I'd take the lighter version.\n- …",
   "at": "2032-12-11T13:10:06Z",
   "action": {"type": "switch_tier", "tier": "lower", "label": "Switch to the lighter version"},
   "noted": null, "forgot": []}
]}
```

Oldest first, at most `limit` (1–200, default 50). `role` is `user` or `coach`. `action` is a suggestion the app shows
as a button under that message; tapping it calls the route the action names (`switch_tier` → `POST …/today/tier`).
The coach never changes the trainer on its own from a chat message. During a trip an explicit edit updates the phone plan for this profile and day. Read today again after sending a message.

A `coach` message may also carry `noted` (the note for the planner it saved from that message, shaped like an entry
of `notes`, or null) and `forgot` (`[{"id", "text"}]`, notes it removed because the person took them back). Messages
saved before notes existed have neither; treat a missing field as null / empty.

### `POST /v1/profiles/{p}/chat`

Body `{"text": "…"}` (1–1000 characters). The coach answers from today's plan, the Oura numbers, the recent workouts,
the person's Daily Lift settings and their current notes, in one or two short sentences (up to about 90 words with a
few bullets when a list is asked for; replies are cut at a sentence end past 600 characters). Can take up to about
30 seconds. Answers
`{"reply": {message}, "messages": [the whole thread, as GET]}`; 503 when the model is offline.

### `DELETE /v1/profiles/{p}/chat`

Clears the conversation. 204. The notes stay (they have their own route).

### Notes for the planner

Each person has their own conversation and their own notes; nothing one person says reaches the other's plans.
When a person tells the coach something that should shape their coming workouts (how a workout felt, soreness, movements
they want less or more of), the coach saves a note for the Daily Lift runner, which reads it when it plans that person's
next Daily Lifts:
- `text` goes into the plan brief as the person's own feedback. The planner follows it within its rules (length,
  sets, rests, modes, splits); it never overrides them, and the trainer still picks the weights.
- `avoid` terms leave matching movements out of the candidates ("lunges" leaves out "Reverse Lunge"), but never so
  many that too few movements remain; then they stay and the brief says so. `prefer` terms are named to the planner
  as wanted, without forcing them in.
- `from` is the first Daily Lift date the note counts for: today's when today has no Daily Lift yet, else tomorrow's.
  `until` is the last (inclusive): 1 day for the next workout only, about a week for most feedback, at most 60 days
  for a lasting preference. A note always reaches tomorrow's Daily Lift (one that starts today may otherwise never be
  used, for example when it is said in the evening of a day without a Daily Lift). At most 8 notes count for one
  date, newest first.
- The morning brief may say how the plan follows the notes the planner had when it made the plan.
- The runner's `policy.planner_notes` (default true) turns this off; the notes are kept.

### `GET /v1/profiles/{p}/notes`

`{"notes": [note, …]}`: the same list as `today.notes` (answers without the trainer).

### `DELETE /v1/profiles/{p}/notes/{id}`

Removes one of the person's notes; the next Daily Lift no longer reads it. 204; 404 for an id that is not one of
theirs.

### Away

A trip is per profile. On each date from departure through the day before return, the runner makes a gym plan for the phone. No trainer assignment or morning notification is sent. Existing trainer plans stay intact. Today returns the gym workout in plan with kind "gym", title, equipment, minutes, sets and blocks. There is no trainer workout ID or alternate tier. A rest day has status "rest" and no blocks. Today also works before the runner executes. A same-day tier supplies the focus and time when available. Other days rotate muscle groups.

The chat can revise equipment, focus, length, reps, sets, rests, exclusions and substitutions. For example, ask for dumbbells only, then ask for 20 minutes. The second edit retains the first one. Each profile has a separate owner-only file under gym-days for that date. Tomorrow starts with normal gym equipment. Ending a trip immediately returns the standard trainer view. The morning of the return date uses the usual planner.

`{"from": "2032-12-11", "back": "2032-12-18", "away": true, "days": 7}`: `from` the first day away, `back` the day
plans start again, `away` whether it has started, `days` until `back`. Over (null) from the morning of `back`.

### `GET /v1/profiles/{p}/away`

`{"away": away | null}`.

### `PUT /v1/profiles/{p}/away`

Body `{"back": "YYYY-MM-DD"}`, optionally `"from"` (default today) for leaving later. Replaces an earlier time away.
Answers `{"away": away}`. 400 when `back` is not after `from`, `from` is in the past, or it is over 90 days.

### `DELETE /v1/profiles/{p}/away`

Back early: 204 (also when there was none). The next morning's run plans as usual.

### `GET /v1/profiles/{p}/oura`

```json
{"configured": true, "connected": false,
 "connectURL": "https://<host>/coach/v1/oura/connect?profile=profile-b", "latest": null}
```

`configured` is false until the Oura API application is set up on the service; `connectURL` is null then.
`latest` has the same fields as `today.oura`.

### `POST /v1/profiles/{p}/oura/connect`

`{"url": "https://cloud.ouraring.com/oauth/authorize?…"}`: the page where this person signs in at Oura, good for one sign-in.
The app opens it in a browser. Oura sends the browser back to `/v1/oura/callback`, which the home server lets through without
a sign-in: the coach knows the person by the one-time `state` in the address. 409 when Oura isn't set up.

### `GET /v1/oura/connect?profile={p}` (browser)

Sends the browser to Oura's sign-in and consent page. The person signs in with their own Oura account. Oura then sends
the browser back to `GET /v1/oura/callback`, which saves the connection and shows a short page ("Oura is connected for
Sam. You can close this page.").

A person may use an Oura API application of their own. In that case the service's Oura application file names it
under `profiles`, and their sign-in and token refreshes go through it. See the README, "Coach service".

### `POST /v1/profiles/{p}/oura/disconnect`

Forgets that person's Oura connection on the service. 204.

### Workout cards (Home Gym build 70)

POST chat with {"text":"Make today leg day","cards":"1"} to request a preview. A workout reply includes
workout {id,day,plan}. Its plan uses the Today fields with kind gym or tonal, restSec, equipment and, on
items, optional imageAssetId, loadHint and basis. The preview never writes to the trainer. A follow-up
replaces the pending card. Images are related catalog references. Gym trial loads use the median displayed
weights of at least two recent working sets. Avoid uncertain units, warm-ups, drops, burnouts and eccentric
sets. Spotter or Chains use a separate, reduced fallback. Cap and round down after choosing the load unit.
These numbers never enter a machine plan.

POST /v1/profiles/{p}/today/add with {"id":"<card id>"} to accept. Only the current profile's latest
draft for the same local date, trip and base selection is eligible. Repeating an accepted ID reads Today.
A stale draft returns 409. The service validates Tonal movements against recorded history, checks the
current assignment and uses the existing guarded create or replace path. A gym workout overrides the
phone view for that day without writing to the trainer or changing the vacation schedule. Today returns
plan.cardId. Clearing chat discards a pending draft and keeps the accepted plan. Older clients omit cards.

### Custom workouts

"Create a custom push workout", "an extra arms workout", "not my daily" make a Tonal preview with `custom: true`. It
never becomes the Daily Lift (today/add answers 409). `POST /v1/profiles/{p}/custom/add` with {"id":"<card id>"} saves
the latest Tonal preview, custom or not, to the profile's Custom workouts and answers {id, workoutId, title}. A repeated
ID returns the same answer. The chat message's card then carries `savedWorkoutId`. "Save it" in chat does the same. Each
save counts toward the companion's five changes per profile and day; it is refused while a workout is open. Clients
that send "cards":"2" get the card; "cards":"1" (build 70 and 71) gets a custom draft as text and saves with "save it".

### Length corrections

Tonal drafts use the selected profile’s effective duration range unless the user specifies another time.
Explicit targets take priority over quoted times, including ranges with an omitted unit in a correction.
Relative edits use the preceding estimate. Rounds are balanced across eligible movements, keeping the
equipment, rest and rep constraints. The trainer gets the same pace-based duration as the preview when
it supports durationSec. If the constraints cannot meet a requested time, the coach replies without
replacing the pending draft. An identical workout does not generate another Add button. There is no
migration of saved workouts, profile settings or chat.
