"""Daily Lift runner: `python3 -m workout_mcp.daily`.

Started once or twice a morning (launchd, cron or by hand), it asks a model behind any OpenAI-compatible API (oMLX,
LM Studio, Ollama, llama.cpp, vLLM ...) to plan the day's Daily Lift for each configured profile, and saves the plan
through the workout MCP server, which it runs as a child process over stdio.

Per profile:
  1. lock (one run per profile at a time) and the ledger (is this date already handled?);
  2. through the MCP server's read tools: the profile and its write grant, the training overview (backend reachable,
     the trainer's calendar day, whether a workout is in progress), the date's current Daily Lift, recent workouts,
     the movements done before (candidates) and muscle readiness;
  3. the model server is ready (optional health URL, the model is listed, optional load call);
  4. the profile's Daily Lift settings (companion API 2.1 or newer: goal, length, block setup rule, the next day of
     a split), else the runner policy as before; the person's notes for the planner (planner_notes: what they told
     their coach; movements they asked to leave out leave the candidates); then a deterministic brief (with
     settings: the candidates of the day grouped by setup; then the notes) and a capped read-only tool step (the model may call read tools only; the profile is
     fixed by the runner; the write tools are never offered);
  5. the plan step with response_format json_schema (movement ids limited to the candidates, no weight or mode
     fields), checked by the runner's policy and by the server's validate_daily_lift_plan tool, with up to two
     repair rounds;
  6. the runner itself (never the model) saves the plan with create_daily_lift;
  7. the ledger is written atomically, one masked line goes to the JSONL run log, and the exit code says what
     happened.

Any failure keeps whatever the trainer already shows: nothing is saved unless every check passed, an existing Daily
Lift is never replaced or cleared, and nothing is retried in a loop (the next scheduled run starts fresh; the
ledger caps attempts per day). --dry-run does everything except saving and prints the plan.

Exit codes (several profiles: the most serious one):
  0  done: saved, saved before, the date already has a Daily Lift, skipped by policy, or a dry run
  2  bad command line             64  --date outside yesterday .. two weeks ahead
  65 no acceptable plan (invalid after the repair rounds, no candidate movements, or today's attempts used up)
  69 the companion cannot save Daily Lift plans      70  internal error
  75 temporary: another run holds the lock, a workout is in progress (or, with policy.require_known_idle, the
     companion cannot tell), the companion, backend or model is not available, the write budget is used up, or the
     result of a save is unknown (the next run checks)
  78 configuration problem
"""
import argparse
import copy
import datetime as dt
import json
import os
import secrets
import subprocess
import sys
import time
import traceback

from . import __version__, away, dates, oura, planner_notes, setups
from . import gym_day, tiers as tier_store, variety
from . import daily_policy as rules
from .config import PROFILE_KEY
from .daily_config import EXAMPLE, load_settings
from .daily_state import DONE, Ledger, Lock, RunLog, ensure_dir, ref_of, write_debug
from .log import Logger
from .mcp_client import McpClient, McpError, child_environment, default_command
from .model_client import TRANSIENT, ModelError, client_for
from .tools import DATE_FUTURE_DAYS, DATE_PAST_DAYS

PROGRAM = 'workout-mcp-daily'
EXIT_OK, EXIT_USAGE, EXIT_NO_PLAN, EXIT_UNSUPPORTED, EXIT_INTERNAL, EXIT_TEMPORARY, EXIT_CONFIG = (
    0, 64, 65, 69, 70, 75, 78)
OUTCOME_EXIT = {
    'created': EXIT_OK, 'unchanged': EXIT_OK, 'exists': EXIT_OK, 'already_done': EXIT_OK,
    'skipped_trained_today': EXIT_OK, 'dry_run': EXIT_OK, 'away': EXIT_OK,
    'date_outside_window': EXIT_USAGE,
    'invalid_plan': EXIT_NO_PLAN, 'no_candidates': EXIT_NO_PLAN, 'attempts_exhausted': EXIT_NO_PLAN,
    'unsupported': EXIT_UNSUPPORTED,
    'internal_error': EXIT_INTERNAL,
    'locked': EXIT_TEMPORARY, 'busy': EXIT_TEMPORARY, 'companion_unavailable': EXIT_TEMPORARY,
    'backend_unavailable': EXIT_TEMPORARY, 'model_unavailable': EXIT_TEMPORARY, 'deadline': EXIT_TEMPORARY,
    'write_limited': EXIT_TEMPORARY, 'write_unknown': EXIT_TEMPORARY, 'write_failed': EXIT_TEMPORARY,
    'config_error': EXIT_CONFIG,
}
SEVERITY = (EXIT_CONFIG, EXIT_INTERNAL, EXIT_UNSUPPORTED, EXIT_USAGE, EXIT_NO_PLAN, EXIT_TEMPORARY)
NOT_AVAILABLE = 'not available on this server'        # the MCP server's wording for a missing companion feature
# What a refused create_daily_lift means, from the MCP server's wording; the first phrase found decides.
WRITE_ERRORS = (
    ('this server runs read-only', 'config_error'),
    ('may not change profile', 'config_error'),
    ('a workout is in progress', 'busy'),
    ('cannot tell whether a workout is in progress', 'busy'),
    ('fix these problems', 'invalid_plan'),
    ('saving a daily lift is not available', 'unsupported'),
    ('the plan was not saved:', 'invalid_plan'),
    ('already has a daily lift', 'exists'),
    ('cannot be changed now', 'busy'),
    ('did not answer', 'write_unknown'),
    ('may or may not', 'write_unknown'),
    ('allows only a few', 'write_limited'),
    ('that is the limit', 'write_limited'),
    ('refused the plan', 'invalid_plan'),
)
WRITE_REASONS = {
    'config_error': 'the MCP server may not save plans for this profile; nothing was saved',
    'busy': 'a workout is in progress, or the companion cannot tell (policy.require_known_idle); nothing was saved',
    'invalid_plan': 'the plan was refused when saving; nothing was saved',
    'unsupported': 'the companion cannot save Daily Lift plans',
    'exists': 'the date got a Daily Lift in the meantime; it is kept',
    'write_limited': 'the daily write budget is used up; nothing was saved',
}
# Asked one by one when there is no split day, so more than the 50 latest movements are known.
MUSCLE_GROUPS = ('Chest', 'Shoulders', 'Triceps', 'Back', 'Biceps', 'Quads', 'Hamstrings', 'Glutes', 'Calves', 'Abs',
                 'Obliques')
MODEL_RETRY_DELAYS = (2, 5, 10, 20, 30, 60)
CHAT_RETRY_DELAY = 5
NOTIFY_TIMEOUT = 30


class Stop(Exception):
    """Ends one profile's run with an outcome (success included)."""

    def __init__(self, outcome, reason=''):
        super().__init__(outcome)
        self.outcome = outcome
        self.reason = reason


def log_ref(key):
    """A stable reference for a profile in logs: letters only, so log masking never changes it."""
    if not key:
        return 'p-default'
    return 'p-' + ''.join('abcdefghijklmnop'[int(ch, 16)] for ch in ref_of(key)[:8])


class Result:
    def __init__(self, key, dry_run):
        self.key = key
        self.ref = log_ref(key)
        self.dry_run = dry_run
        self.day = None
        self.outcome = 'internal_error'
        self.reason = ''
        self.detail = ''              # raw text for --debug only (may name titles or movements)
        self.notes = []
        self.problems = []
        self.timings = {}
        self.model = {'requests': 0, 'promptTokens': 0, 'completionTokens': 0, 'toolCalls': 0,
                      'toolCallsRefused': 0, 'repairRounds': 0, 'formatWarning': False, 'finishReasons': [],
                      'phases': {}}
        self.candidates = None
        self.server_checked = None
        self.plan = None
        self.plan_sha = None
        self.workout_id = None
        self.write_ledger = False
        self.attempts = None
        self.settings = None          # what decided the plan (PlanRules.log_view)
        self.rules = None             # the PlanRules (their pace times the plan)
        self.setup = None             # gear swaps and arm moves of the plan (setups.changes)
        self.inner_plan = None        # the checked plan as the model made it (before title and server form)
        self.tiers = None             # policy.tiers: both versions and which one is saved (Runner.tier_step)

    @property
    def exit_code(self):
        return OUTCOME_EXIT.get(self.outcome, EXIT_INTERNAL)

    def record(self, run_id, model_id):
        """The run-log line: outcome, timings and counts only (no titles, names, ids, prompts or keys)."""
        return {'v': 1, 'ts': dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat(),
                'runId': run_id, 'runner': __version__, 'date': self.day, 'profile': self.ref,
                'dryRun': self.dry_run, 'outcome': self.outcome, 'exitCode': self.exit_code, 'reason': self.reason,
                'notes': self.notes[:12], 'problems': self.problems[:24], 'timings': self.timings,
                'model': dict(self.model, id=model_id), 'candidates': self.candidates,
                'serverChecked': self.server_checked, 'attempts': self.attempts,
                'plan': dict(rules.plan_shape(self.plan, self.rules), sha256=(self.plan_sha or '')[:16]) if self.plan else None,
                'settings': self.settings, 'setup': self.setup, 'tiers': self.tier_log()}

    def tier_log(self):
        """The run log's view of the tiers: which version was saved and why, without names or numbers."""
        if not self.tiers:
            return None
        numbers = self.tiers.get('oura')
        if numbers is None:
            seen = 'not_set_up'
        elif numbers.get('connected') is False:
            seen = 'not_connected'
        elif numbers.get('error'):
            seen = 'error'
        else:
            seen = 'scores' if numbers.get('day') else 'none_yet'
        return {'chosen': self.tiers['chosen'], 'recommended': self.tiers['recommended'],
                'lower': self.tiers['versions'].get('lower') is not None, 'oura': seen}


def classify_tool_error(text, default):
    """Outcome for an isError tool result, from the MCP server's own wording."""
    low = (text or '').lower()
    if 'not set up correctly' in low or "refused this server's token" in low or 'unknown profile' in low:
        return 'config_error'
    if 'trainer backend behind the companion' in low:
        return 'backend_unavailable'
    if 'not reachable' in low or 'did not answer' in low:
        return 'companion_unavailable'
    if 'too many tool calls' in low:
        return 'companion_unavailable'
    return default


def to_model_tool(definition):
    """An MCP tool definition as an OpenAI-style function tool, without the profile argument (the runner sets it)."""
    schema = json.loads(json.dumps(definition.get('inputSchema') or {'type': 'object', 'properties': {}}))
    (schema.get('properties') or {}).pop('profile', None)
    schema['required'] = [name for name in schema.get('required') or [] if name != 'profile']
    return {'type': 'function', 'function': {'name': definition['name'],
                                             'description': (definition.get('description') or '')[:600],
                                             'parameters': schema}}


def parse_arguments(text):
    if not text:
        return {}
    try:
        value = json.loads(text) if isinstance(text, str) else text
    except (ValueError, RecursionError):
        return None
    return value if isinstance(value, dict) else None


class Runner:
    def __init__(self, settings, args, log, out):
        self.s = settings
        self.policy = settings.policy               # the profile being planned: settings.policy_for(key)
        self.args = args
        self.log = log
        self.out = out
        self.run_id = 'r' + secrets.token_hex(6)
        self.started = time.monotonic()
        self.deadline = self.started + settings.deadline_minutes * 60
        self.state = ensure_dir(settings.state_dir)
        self.runlog = RunLog(self.state)
        self.others = []                    # more people of the same run, once the key says who
        self.mcp = None
        self.mcp_failed = None
        self.model = client_for(settings.model, settings.api_key, log)
        self.model_ready = None
        self.trace = None

    # ------------------------------------------------------------------------------------------ whole run
    def run(self):
        keys = [self.args.profile] if self.args.profile else list(self.s.profiles or [None])
        results = []
        try:
            for key in keys:
                results.append(self.run_profile(key))
            for key in self.others:
                results.append(self.run_profile(key))
        finally:
            if self.mcp is not None:
                self.mcp.close()
                self.mcp = None
        codes = [r.exit_code for r in results]
        return next((code for code in SEVERITY if code in codes), EXIT_OK)

    def run_profile(self, key):
        res = Result(key, self.args.dry_run)
        self.policy = self.s.policy_for(key)
        self.trace = [] if self.args.debug else None
        started = time.monotonic()
        lock = None
        try:
            lock = Lock(os.path.join(self.state, 'locks', ref_of(key or '(default)') + '.lock'))
            if not lock.acquire():
                lock = None
                raise Stop('locked', 'another run for this profile is in progress')
            self.flow(res)
            raise Stop('internal_error', 'the run ended without an outcome')
        except Stop as stop:
            res.outcome, res.reason = stop.outcome, stop.reason
        except McpError as error:
            res.outcome = 'companion_unavailable' if error.kind == 'timeout' else 'internal_error'
            res.reason = 'MCP server: %s' % error.message
        except Exception as error:      # last guard: report, never retry
            res.outcome, res.reason = 'internal_error', 'unexpected %s' % type(error).__name__
            res.detail = traceback.format_exc()[-2000:]
            self.log.error('internal error: %s' % type(error).__name__)
        finally:
            res.timings['totalMs'] = int((time.monotonic() - started) * 1000)
            try:
                self.finish(res)
            finally:
                if lock is not None:
                    lock.release()
        return res

    # ------------------------------------------------------------------------------------------ one profile
    def flow(self, res):
        policy, dry = self.policy, self.args.dry_run
        day = self.args.date or dates.today_in(self.zone()).isoformat()
        res.day = day
        self.check_away(res, day)
        self.check_ledger(res, day)

        mcp = self.ensure_mcp(res)
        needed = ['list_profiles', 'get_training_overview', 'list_workouts', 'find_movements', 'get_daily_lift',
                  'validate_daily_lift_plan'] + ([] if dry else ['create_daily_lift'])
        missing = [name for name in needed if mcp.tool(name) is None]
        if missing:
            raise Stop('config_error', 'the MCP server does not offer %s%s' % (
                ', '.join(missing), ' (is it running read-only?)' if 'create_daily_lift' in missing else ''))

        # Profile and write grant.
        listed = self.tool(res, 'list_profiles', {}).structured or {}
        rows = [p for p in listed.get('profiles') or [] if isinstance(p, dict)]
        key = res.key or listed.get('defaultProfile') or (rows[0]['key'] if len(rows) == 1 else None)
        if key is None:                     # a coach's key: everybody it may plan for, a person added today included
            mine = [p['key'] for p in rows if p.get('canWrite') is True]
            if not mine:
                raise Stop('config_error', 'the MCP server\'s token may not change any profile (no write grant)')
            key, self.others = mine[0], mine[1:]
        row = next((p for p in rows if p.get('key') == key), None)
        if row is None:
            raise Stop('config_error', 'the configured profile is not readable with the MCP server\'s token')
        if res.key is None:
            res.key, res.ref = key, log_ref(key)
            self.check_ledger(res, day)
            self.check_away(res, day)
        if not dry and row.get('canWrite') is not True:
            raise Stop('config_error', 'the MCP server\'s token may not change this profile (no write grant)')

        # Overview: backend reachable, the trainer's calendar day, open workout.
        overview = self.tool(res, 'get_training_overview', {'profile': key, 'days': policy.overview_days},
                             failure='backend_unavailable').structured or {}
        server_today = overview.get('today') if isinstance(overview.get('today'), str) else None
        if server_today and not self.args.date and server_today != day:
            res.notes.append("this computer's date differs from the trainer's calendar; the trainer's date was used")
            day = res.day = server_today
            self.check_ledger(res, day)
            self.check_away(res, day)
        today = dt.date.fromisoformat(server_today or day)
        target = dt.date.fromisoformat(day)
        first, last = today - dt.timedelta(days=DATE_PAST_DAYS), today + dt.timedelta(days=DATE_FUTURE_DAYS)
        if not first <= target <= last:
            raise Stop('date_outside_window', 'the date must be from yesterday to %d days ahead' % DATE_FUTURE_DAYS)

        # The date's current Daily Lift.
        daily = self.tool(res, 'get_daily_lift', {'profile': key, 'date': day}, allow_error=True)
        if daily.is_error:
            if NOT_AVAILABLE not in daily.text:
                raise Stop(classify_tool_error(daily.text, 'companion_unavailable'),
                           'the Daily Lift of the date could not be read')
            if not dry:
                raise Stop('unsupported', 'the companion has no Daily Lift routes, so plans cannot be saved')
            res.notes.append('the companion has no Daily Lift routes; dry run only')
        else:
            status = (daily.structured or {}).get('status')
            if status != 'none':
                res.workout_id = ((daily.structured or {}).get('workout') or {}).get('workoutId')
                if not dry:
                    res.write_ledger = True
                    raise Stop('exists', 'the date already has a Daily Lift (%s); it is kept' % status)
                res.notes.append('the date already has a Daily Lift (%s); the dry run saves nothing' % status)

        # Never during a workout; optionally not after one today.
        open_now = overview.get('openWorkout')
        if open_now is True:
            if not dry:
                raise Stop('busy', 'a workout is in progress on the trainer')
            res.notes.append('a workout is in progress on the trainer')
        elif open_now is None and policy.require_known_idle and not dry:
            raise Stop('busy', 'the companion cannot tell whether a workout is in progress '
                               '(policy.require_known_idle)')
        if policy.skip_if_trained_today and day == (server_today or day) and overview.get('daysSinceLastWorkout') == 0:
            if not dry:
                raise Stop('skipped_trained_today', 'a workout was already done today (policy.skip_if_trained_today)')
            res.notes.append('a workout was already done today')
        # No write left today (the companion's budget, shared with the phone, or the MCP server's own): stop before
        # the model is asked, so no attempt is used.
        if overview.get('writesLeftToday') == 0:
            if not dry:
                raise Stop('write_limited', 'no Daily Lift change is left for today (write budget); the model was '
                                            'not asked')
            res.notes.append('no Daily Lift change is left for today (write budget)')

        # The plan's rules: the profile's Daily Lift settings, else the policy as before.
        res.plan_features = None
        plan_rules = self.plan_rules(res, key, day)
        res.notes.extend(plan_rules.use_features(res.plan_features))
        res.settings = plan_rules.log_view()
        res.rules = plan_rules

        # Deterministic reads for the brief.
        workouts = self.tool(res, 'list_workouts', {'profile': key, 'days': policy.recent_days, 'limit': 20},
                             failure='backend_unavailable').structured or {}
        found = self.tool(res, 'find_movements', {'profile': key, 'doneByProfile': True, 'limit': 50},
                          failure='backend_unavailable').structured or {}
        readiness = self.tool(res, 'get_readiness', {'profile': key}, allow_error=True)
        readiness = readiness.structured if not readiness.is_error else None
        done = [m for m in found.get('movements') or [] if isinstance(m, dict)]
        if found.get('truncated') and (plan_rules.day or variety.on(plan_rules)):
            done = self.more_movements(res, key, plan_rules, done)
        candidates, notes = rules.select_candidates(done, plan_rules, today)
        res.notes.extend(notes)
        candidates, said_lines = self.person_notes(res, key, day, candidates, plan_rules)
        if variety.on(plan_rules) and candidates:
            said = planner_notes.for_date(planner_notes.load(self.state, key), day) if policy.planner_notes else []
            candidates, notes_more, part_lines = variety.shortlist(
                candidates, plan_rules, [t for n in said for t in n.get('prefer') or []])
            res.notes.extend(notes_more)
            said_lines = part_lines + said_lines
        main = rules.main_candidates(candidates)
        res.candidates = len(main)
        if len(main) < policy.min_candidates:
            what = 'movements can be planned'
            if plan_rules.day:
                what = 'movements of a %s day (%s) can be planned' % (plan_rules.day['label'],
                                                                     ', '.join(plan_rules.day['muscleGroups']))
            raise Stop('no_candidates', 'only %d %s (done before with a recorded weight); policy.min_candidates is %d'
                       % (len(main), what, policy.min_candidates))

        # The model. Attempts per date are capped; one counts from the moment the model is asked.
        ledger = None if dry else Ledger(os.path.join(self.state, 'ledger'), key, self.log)
        used = int((ledger.get(day) or {}).get('attempts') or 0) if ledger else 0
        if ledger and used >= policy.max_attempts_per_day:
            res.attempts = used
            raise Stop('attempts_exhausted', 'no attempts left for this date (policy.max_attempts_per_day is %d); '
                                             'the trainer keeps what it shows' % policy.max_attempts_per_day)
        self.ensure_model(res)
        if ledger:
            res.attempts = used + 1
            ledger.put(day, status='running', attempts=res.attempts, runId=self.run_id)
            res.write_ledger = True
        brief = rules.build_brief(day, server_today, overview, workouts, done, candidates, readiness,
                                  policy.recent_days, notes, rules=plan_rules, extra=said_lines)
        offered = [t for t in self.mcp.tools if t['name'] in rules.MODEL_TOOLS and t['name'] not in rules.WRITE_TOOLS
                   and (t.get('annotations') or {}).get('readOnlyHint') is True]
        note, digest = self.tool_step(res, key, offered, brief)
        schemas = (rules.decoding_schema(candidates, plan_rules), rules.plan_schema(candidates, plan_rules))
        plan, checked = self.plan_step(res, key, day, brief, note, digest, candidates, schemas, plan_rules)
        res.plan, res.plan_sha = plan, rules.plan_digest(plan)
        if policy.tiers:
            plan, checked = self.tier_step(res, key, day, candidates, plan_rules, plan, checked)
            res.plan, res.plan_sha = plan, rules.plan_digest(plan)
        if any(c.setup.get('armHeight') for c in candidates):
            res.setup = setups.changes(plan, rules.catalog_of(candidates))

        if dry:
            self.print_plan(res, plan, checked, plan_rules, candidates)
            raise Stop('dry_run', 'dry run: the plan was checked and printed; nothing was saved')
        self.commit(res, key, day, plan)

    def person_notes(self, res, key, day, candidates, plan_rules):
        """The person's notes for the planner that count for the date (policy.planner_notes): the movements they
        asked to leave out leave the candidates (never below the movements a plan needs), and the notes go at the end
        of the brief. Returns (candidates, brief lines)."""
        if not self.policy.planner_notes:
            return candidates, []
        said = planner_notes.for_date(planner_notes.load(self.state, key), day)
        if not said:
            return candidates, []
        need = max(self.policy.min_candidates, plan_rules.movements[0])
        candidates, left, kept = rules.leave_out(candidates, said, need)
        res.notes.append('%d note%s from the person for the planner%s%s' % (
            len(said), '' if len(said) == 1 else 's',
            '; left out: %s' % ', '.join(sorted(set(left))[:6]) if left else '',
            '; not left out (too few movements otherwise): %s' % ', '.join(kept) if kept else ''))
        return candidates, rules.person_note_lines(said, candidates, left, kept, zone=self.zone())

    # ------------------------------------------------------------------------------------------ tiers
    def tier_step(self, res, key, day, candidates, plan_rules, plan, checked):
        """Both versions of the day (policy.tiers). The checked plan is the full one (\"higher\"); the lighter one
        (\"lower\") is cut from it (rules.lower_tier) and checked by the server too. Oura's numbers for the date pick
        the version when the person connected Oura; otherwise policy.default_tier. Returns the (plan as sent, the
        validate answer) of the version to save."""
        policy = self.policy
        versions = {'higher': {'sent': plan, 'checked': checked}, 'lower': None}
        full = rules.estimate_minutes(res.inner_plan, plan_rules) if res.inner_plan is not None else None
        lower_rules = rules.tier_rules(plan_rules, policy.lower_share, full)
        schema = rules.plan_schema(candidates, lower_rules)

        def passes(trial):
            return not rules.policy_problems(trial, candidates, lower_rules, schema)
        light = None
        if res.inner_plan is not None:
            light = rules.lower_tier(res.inner_plan, candidates, plan_rules, lower_rules, check=passes)
        if light is None:
            low, high = lower_rules.duration_min
            res.notes.append(('no lighter version fits %d to %d minutes, so the day has only the full one'
                              % (low, high)) if low <= high else
                             'the full plan is too short for a lighter version, so the day has only the full one')
        else:
            sent = rules.server_plan(rules.title_lower(rules.title_the_plan(light, plan_rules)), lower_rules)
            answer = self.tool(res, 'validate_daily_lift_plan', {'profile': key, 'date': day, 'plan': sent}
                               ).structured or {}
            if answer.get('ok') is True:
                versions['lower'] = {'sent': sent, 'checked': answer}
            else:
                res.notes.append("the trainer's check refused the lighter version (%s)"
                                 % '; '.join(str(e) for e in (answer.get('errors') or ['no reason'])[:2])[:200])
        numbers = self.oura_numbers(res, key, day)
        tier, reason = None, None
        if numbers is not None and numbers.get('connected') and not numbers.get('error'):
            tier, reason = oura.choose_tier(numbers, {'readiness_min': policy.tier_readiness_min,
                                                      'sleep_min': policy.tier_sleep_min})
        chosen = tier or policy.default_tier
        if tier is None:
            if numbers is None:
                why = 'Oura is not set up'
            elif numbers.get('connected') is False:
                why = 'Oura is not connected'
            elif numbers.get('error'):
                why = 'Oura could not be read'
            else:
                why = 'No Oura numbers for today yet'
            reason = why + (', so the full plan' if chosen == 'higher' else ', so the lighter version')
        if chosen == 'lower' and versions['lower'] is None:
            chosen, reason = 'higher', reason + '; there is no lighter version today, so the full plan'
        res.tiers = {'chosen': chosen, 'recommended': tier, 'reason': reason, 'oura': numbers,
                     'versions': versions, 'lower_rules': lower_rules}
        picked = versions[chosen]
        return picked['sent'], picked['checked']

    def oura_numbers(self, res, key, day):
        """The person's Oura numbers for the date (oura.day_numbers plus connected=True); {'connected': False} when
        they did not connect Oura; None without an Oura application (oura_app). Problems become notes."""
        if not getattr(self.s, 'oura_app', None):
            return None
        try:
            conn = oura.Connection(oura.OuraApp.load(self.s.oura_app), key)
            if not conn.connected():
                return {'connected': False}
            return dict(oura.day_numbers(conn, day), connected=True)
        except oura.OuraError as error:
            res.notes.append('Oura: %s' % error.message)
            return {'connected': error.kind not in ('not_configured', 'not_connected'), 'error': error.kind}

    def version_view(self, version, plan_rules):
        if not version:
            return None
        answer = version.get('checked') or {}
        return {'sent': version['sent'], 'minutes': rules.estimate_minutes(version['sent'], plan_rules),
                'trainerMinutes': answer.get('estimatedMin'), 'sets': answer.get('workingSets')}

    # ------------------------------------------------------------------------------------------ helpers
    def plan_rules(self, res, key, day):
        """PlanRules for the date: the profile's Daily Lift settings through get_daily_lift_settings (companion API
        2.1 or newer) with the goal profile they pick; else (an older companion, policy.follow_settings off) the
        policy, exactly as before. Settings that exist but cannot be read now stop the run (temporary): the plan
        would not follow them."""
        policy = self.policy
        if not policy.follow_settings:
            return rules.PlanRules.from_policy(policy)
        if self.mcp.tool('get_daily_lift_settings') is None:
            res.notes.append('the MCP server has no Daily Lift settings tool; the runner policy decides the plan')
            return rules.PlanRules.from_policy(policy)
        answer = self.tool(res, 'get_daily_lift_settings', {'profile': key, 'date': day}, allow_error=True)
        if answer.is_error:
            if NOT_AVAILABLE in answer.text:
                res.notes.append('the companion has no Daily Lift settings (older than 2.1); the runner policy '
                                 'decides the plan')
                return rules.PlanRules.from_policy(policy)
            raise Stop(classify_tool_error(answer.text, 'companion_unavailable'),
                       'the Daily Lift settings could not be read')
        listed = (answer.structured or {}).get('planFeatures')
        res.plan_features = [f for f in listed if isinstance(f, str)] if isinstance(listed, list) else None
        effective, why = rules.read_settings(answer.structured)
        if effective is None:
            res.notes.append('the Daily Lift settings could not be used (%s); the runner policy decides the plan'
                             % why)
            return rules.PlanRules.from_policy(policy)
        return rules.PlanRules.from_settings(policy, self.s.goals, effective)

    def more_movements(self, res, key, plan_rules, done):
        """The day's movements beyond the 50 most recent: one find_movements call per muscle group of the day (and
        the core groups for a finisher), merged without repeats."""
        out, seen = list(done), {m.get('movementId') for m in done}
        if plan_rules.day:
            groups = list(plan_rules.day['muscleGroups']) + (list(rules.CORE_GROUPS) if plan_rules.finisher else [])
        else:
            groups = MUSCLE_GROUPS
        for group in groups:
            more = self.tool(res, 'find_movements', {'profile': key, 'doneByProfile': True, 'muscleGroup': group,
                                                     'limit': 50}, failure='backend_unavailable').structured or {}
            for item in more.get('movements') or []:
                if isinstance(item, dict) and item.get('movementId') not in seen:
                    seen.add(item.get('movementId'))
                    out.append(item)
        return out

    def zone(self):
        return dates.zone_named(self.s.time_zone) or dates.system_zone()

    def check_deadline(self):
        if time.monotonic() > self.deadline:
            raise Stop('deadline', 'the run took longer than deadline_minutes (%s)' % self.s.deadline_minutes)

    def check_away(self, res, day):
        """Use a separate gym plan while the person is away (away.py: the phone app's plane button, through the coach)."""
        if not res.key:
            return
        record = away.load(self.state, res.key)
        if away.covers(record, day):
            gym_day.today(self.state, res.key, day, record, persist=not self.args.dry_run)
            raise Stop('away', 'away until %s; gym plan for the phone' % record['back'])

    def check_ledger(self, res, day):
        if self.args.dry_run or not res.key:
            return
        ledger = Ledger(os.path.join(self.state, 'ledger'), res.key, self.log)
        entry = ledger.get(day)
        res.notes.extend(ledger.notes)
        if not entry:
            return
        if entry.get('status') in DONE:
            res.workout_id = entry.get('workoutId')
            raise Stop('already_done', 'this date was already handled (%s)' % entry['status'])

    def ensure_mcp(self, res):
        if self.mcp is not None:
            return self.mcp
        if self.mcp_failed:
            raise Stop(*self.mcp_failed)
        cfg = self.s.mcp
        if cfg.command:
            command = list(cfg.command) + (['--config', cfg.config] if cfg.config else [])
        else:
            command = default_command(cfg.config)
        env = dict(cfg.env or {})
        env['WORKOUT_MCP_REQUIRE_KNOWN_IDLE'] = '1' if self.s.policy.require_known_idle else '0'
        client = McpClient(command, child_environment(env, add_package_path=not cfg.command), self.log,
                           cwd=cfg.cwd, protocol=cfg.protocol, start_timeout=cfg.start_timeout_s,
                           call_timeout=cfg.call_timeout_s)
        started = time.monotonic()
        try:
            client.start()
        except McpError as error:
            outcome = 'companion_unavailable' if error.kind == 'timeout' else 'config_error'
            self.mcp_failed = (outcome, 'the MCP server could not be started (%s)' % error.message)
            if self.trace is not None:
                self.trace.append({'mcpStderr': list(client.stderr_tail)[-40:]})
            raise Stop(*self.mcp_failed)
        res.timings['mcpStartMs'] = int((time.monotonic() - started) * 1000)
        self.log.info('MCP server ready (%s protocol, %d tools)' % (client.era, len(client.tools)))
        self.mcp = client
        return client

    def tool(self, res, name, arguments, failure='companion_unavailable', allow_error=False):
        """Call one MCP tool for the runner itself. isError -> Stop(failure) unless allow_error."""
        self.check_deadline()
        result = self.mcp.call_tool(name, arguments)
        timings = res.timings.setdefault('toolsMs', {})
        timings[name] = timings.get(name, 0) + int(result.elapsed_ms)
        if self.trace is not None:
            self.trace.append({'tool': name, 'arguments': arguments, 'isError': result.is_error,
                               'text': result.text[:4000]})
        if result.is_error and not allow_error:
            res.detail = result.text[:500]
            self.log.debug('tool %s refused: %s' % (name, result.text[:300]))
            raise Stop(classify_tool_error(result.text, failure), 'the %s tool failed' % name)
        return result

    def ensure_model(self, res):
        if self.model_ready is True:
            return
        if isinstance(self.model_ready, Stop):
            raise Stop(self.model_ready.outcome, self.model_ready.reason)
        cfg = self.s.model
        started = time.monotonic()
        budget_end = min(started + cfg.wait_minutes * 60, self.deadline)
        tries, stop = 0, None
        while stop is None:
            try:
                if cfg.health_url:
                    self.model.health()
                ids = self.model.list_models()
                if ids is not None and cfg.model not in ids:
                    stop = Stop('config_error', 'the model server does not list the configured model (it lists %d)'
                                % len(ids))
                    break
                if cfg.load_endpoint:
                    load_started = time.monotonic()
                    loaded = self.model.load()
                    res.timings['modelLoadMs'] = int((time.monotonic() - load_started) * 1000)
                    if not loaded:
                        res.notes.append('the model server has no load route; the model loads on first use')
                self.model_ready = True
                res.timings['modelReadyMs'] = int((time.monotonic() - started) * 1000)
                return
            except ModelError as error:
                res.detail = error.detail or ''
                if error.kind == 'auth':
                    stop = Stop('config_error', 'the model server refused the API key (HTTP %s)' % error.status)
                elif error.kind == 'not_found':
                    stop = Stop('config_error', 'the model server does not know the configured model')
                elif error.kind not in TRANSIENT:
                    stop = Stop('model_unavailable', 'the model server answered with an error (%s)' % error.kind)
                else:
                    delay = MODEL_RETRY_DELAYS[min(tries, len(MODEL_RETRY_DELAYS) - 1)]
                    tries += 1
                    if time.monotonic() + delay > budget_end:
                        stop = Stop('model_unavailable', 'the model server was not ready (%s) within model.'
                                    'wait_minutes (%s)' % (error.kind, cfg.wait_minutes))
                    else:
                        self.log.info('model server not ready (%s); trying again in %d s' % (error.kind, delay))
                        time.sleep(delay)
        res.timings['modelReadyMs'] = int((time.monotonic() - started) * 1000)
        self.model_ready = stop
        raise Stop(stop.outcome, stop.reason)

    def chat(self, res, phase, payload):
        """One model request with token accounting; Stop on failure (a timeout is never retried)."""
        cfg = self.s.model
        retries = 0
        while True:
            self.check_deadline()
            timeout = max(1.0, min(float(cfg.request_timeout_s), self.deadline - time.monotonic()))
            try:
                reply = self.model.chat(payload, timeout=timeout)
                break
            except ModelError as error:
                res.detail = error.detail or ''
                if self.trace is not None:
                    self.trace.append({'phase': phase, 'request': payload, 'error': error.kind,
                                       'detail': error.detail})
                if error.kind == 'auth':
                    raise Stop('config_error', 'the model server refused the API key (HTTP %s)' % error.status)
                if error.kind == 'not_found':
                    raise Stop('config_error', 'the model server does not know the configured model')
                if error.kind == 'bad_request' and phase == 'tools':
                    raise Stop('config_error', 'the model server refused the tool request (HTTP %s); if it has no '
                                               'tool calling, set model.max_tool_calls to 0' % error.status)
                if error.kind == 'bad_request':
                    raise Stop('config_error', 'the model server refused the request (HTTP %s); check '
                                               'model.structured_output, max_tokens and extra_body' % error.status)
                if error.kind == 'timeout':
                    raise Stop('model_unavailable', 'the model did not answer within %.0f s' % timeout)
                if error.kind in ('unreachable', 'busy', 'rate_limited', 'server') and retries < cfg.chat_retries \
                        and time.monotonic() + CHAT_RETRY_DELAY < self.deadline:
                    retries += 1
                    self.log.info('model request failed (%s); trying once more' % error.kind)
                    time.sleep(CHAT_RETRY_DELAY)
                    continue
                raise Stop('model_unavailable', 'the model request failed (%s)' % error.kind)
        stats = res.model
        stats['requests'] += 1
        stats['promptTokens'] += reply.prompt_tokens
        stats['completionTokens'] += reply.completion_tokens
        stats['finishReasons'].append(reply.finish_reason or 'unknown')
        phase_stats = stats['phases'].setdefault(phase, {'requests': 0, 'promptTokens': 0, 'completionTokens': 0,
                                                         'ms': 0})
        phase_stats['requests'] += 1
        phase_stats['promptTokens'] += reply.prompt_tokens
        phase_stats['completionTokens'] += reply.completion_tokens
        phase_stats['ms'] += int(reply.elapsed_ms)
        if reply.reasoning_chars:
            phase_stats['reasoningChars'] = phase_stats.get('reasoningChars', 0) + reply.reasoning_chars
        if phase != 'tools' and reply.warning:
            stats['formatWarning'] = True
        if self.trace is not None:
            self.trace.append({'phase': phase, 'request': payload,
                               'reply': {'content': reply.content, 'toolCalls': reply.tool_calls,
                                         'finishReason': reply.finish_reason, 'promptTokens': reply.prompt_tokens,
                                         'completionTokens': reply.completion_tokens,
                                         'ms': int(reply.elapsed_ms), 'warningHeader': reply.warning}})
        self.log.info('model %s request: %d prompt + %d completion tokens, %.1f s' % (
            phase, reply.prompt_tokens, reply.completion_tokens, reply.elapsed_ms / 1000.0))
        return reply

    def base_payload(self, max_tokens):
        cfg = self.s.model
        payload = {'max_tokens': max_tokens, 'temperature': cfg.temperature}
        if cfg.seed is not None:
            payload['seed'] = cfg.seed
        return payload

    # ------------------------------------------------------------------------------------------ model steps
    def tool_step(self, res, key, offered, brief):
        """The capped read-only step: the model may call read tools for this profile only. (note, digest)."""
        cfg = self.s.model
        limit = cfg.max_tool_calls
        if limit == 0 or not offered:
            return '', []
        started = time.monotonic()
        tools = [to_model_tool(t) for t in offered]
        allowed = set(t['function']['name'] for t in tools)
        messages = [{'role': 'system', 'content': rules.SYSTEM_TOOLS},
                    {'role': 'user', 'content': brief + rules.ASK_TOOLS.format(calls=limit)}]
        digest, calls, refused, note = [], 0, 0, ''
        for _turn in range(limit + 1):
            if time.monotonic() - started > cfg.tool_phase_s:
                res.notes.append('the read-only step reached model.tool_phase_s')
                break
            payload = dict(self.base_payload(cfg.tool_max_tokens), messages=messages, tools=tools,
                           tool_choice='auto')
            reply = self.chat(res, 'tools', payload)
            if not reply.tool_calls:
                note = (reply.content or '').strip()[:1500]
                break
            messages.append({'role': 'assistant', 'content': reply.content or '',
                             'tool_calls': [{'id': c['id'], 'type': 'function',
                                             'function': {'name': c['name'], 'arguments': c['arguments'] or '{}'}}
                                            for c in reply.tool_calls]})
            for call in reply.tool_calls:
                arguments = parse_arguments(call['arguments'])
                if call['name'] not in allowed:
                    text = 'Not allowed: this step may only read, with these tools: %s.' % ', '.join(sorted(allowed))
                    refused += 1
                elif calls >= limit:
                    text = 'Not run: the limit of %d tool calls is used up.' % limit
                    refused += 1
                elif arguments is None:
                    text = 'Not run: the arguments must be one JSON object.'
                    refused += 1
                else:
                    arguments = dict((k, v) for k, v in arguments.items() if k != 'profile')
                    arguments['profile'] = key
                    calls += 1
                    self.check_deadline()
                    result = self.mcp.call_tool(call['name'], arguments)
                    text = result.text[:cfg.tool_result_chars]
                    digest.append((call['name'], arguments, text))
                    if self.trace is not None:
                        self.trace.append({'modelTool': call['name'], 'arguments': arguments,
                                           'isError': result.is_error, 'chars': len(result.text)})
                messages.append({'role': 'tool', 'tool_call_id': call['id'], 'content': text})
            if calls >= limit:
                break
        res.model['toolCalls'] = calls
        res.model['toolCallsRefused'] = refused
        res.timings['toolStepMs'] = int((time.monotonic() - started) * 1000)
        return note, digest

    def plan_step(self, res, key, day, brief, note, digest, candidates, schemas, plan_rules):
        """Plan, check (runner policy + the server's validate tool), repair up to model.repair_rounds times.
        schemas: (the schema the model decodes with, the schema the answer is checked against). Returns (plan as
        sent to the server, the validate tool's answer); Stop('invalid_plan') otherwise."""
        cfg = self.s.model
        decode, schema = schemas
        started = time.monotonic()
        user = brief
        if note:
            user += '\n\nYour notes from the read-only step:\n' + note
        if digest:
            user += '\n\nWhat the read-only tools returned:\n' + rules.tool_digest(digest, cfg.tool_result_chars)
        user += rules.ASK_PLAN.format(day=day)
        if cfg.structured_output != 'json_schema':
            user += '\n\nThe answer must match this JSON schema:\n' + json.dumps(decode, separators=(',', ':'))
        base = [{'role': 'system', 'content': rules.system_plan(plan_rules)}, {'role': 'user', 'content': user}]
        messages = list(base)
        form = rules.response_format(decode, cfg.structured_output)
        for attempt in range(cfg.repair_rounds + 1):
            payload = dict(self.base_payload(cfg.max_tokens), messages=messages)
            if form:
                payload['response_format'] = form
            reply = self.chat(res, 'plan' if attempt == 0 else 'repair', payload)
            problems = []
            if reply.finish_reason == 'length':
                problems.append(('cut_off', 'the answer was cut off before it ended; write a shorter plan'))
            plan, why = rules.extract_plan(reply.content)
            if plan is None:
                problems.append(('json', why))
            elif not problems:
                problems = rules.policy_problems(plan, candidates, plan_rules, schema)
                only_rounds = problems and all(code == 'duration' for code, _ in problems) and rules.fit_length(
                    plan, candidates, plan_rules,
                    check=lambda p: not rules.policy_problems(p, candidates, plan_rules, schema)) is not None
                if problems and not only_rounds and all(code in variety.MENDABLE for code, _ in problems):
                    mended = self.mend(plan, candidates, plan_rules, schema)
                    if mended is None and attempt == cfg.repair_rounds:
                        # The last try: one movement more per part, when the length cannot be reached otherwise.
                        looser = copy.copy(plan_rules)
                        looser.part_extra = 1
                        mended = self.mend(plan, candidates, looser, schema)
                    if mended is not None:
                        res.problems.extend(code for code, _ in problems)
                        res.model['mended'] = res.model.get('mended', 0) + 1
                        before = {i['movementId'] for b in plan['blocks'] for i in b['items']}
                        after = {i['movementId'] for b in mended['blocks'] for i in b['items']}
                        res.notes.append('variety: the plan was completed in code (%d movements added, %d taken out)'
                                         % (len(after - before), len(before - after)))
                        plan, problems = mended, []
                judge = plan_rules
                if attempt == cfg.repair_rounds and any(code == 'variety' for code, _ in problems):
                    # The last try: a sound plan with less variety is better than a day without one.
                    judge = copy.copy(plan_rules)
                    judge.variety = False
                    hard = [p for p in problems if p[0] != 'variety']
                    if all(code == 'duration' for code, _ in hard):
                        res.notes.append('variety: accepted on the last try although %s' % '; '.join(
                            m for c, m in problems if c == 'variety')[:400])
                    problems = hard
                if problems and all(code == 'duration' for code, _ in problems):
                    # Only the length is off: change block rounds (within the goal) before asking the model again.
                    def passes(trial):
                        return not rules.policy_problems(trial, candidates, judge, schema)
                    fitted = rules.fit_length(plan, candidates, plan_rules, check=passes)
                    if fitted is not None and passes(fitted):
                        res.problems.extend(code for code, _ in problems)
                        res.model['lengthFits'] = res.model.get('lengthFits', 0) + 1
                        dropped = (sum(len(b['items']) for b in plan['blocks'])
                                   - sum(len(b['items']) for b in fitted['blocks']))
                        res.notes.append('the plan was %d minutes, so %sblock rounds were changed to fit %d to %d '
                                         'minutes' % (rules.estimate_minutes(plan, plan_rules),
                                                      ('%d movement%s taken out and ' % (
                                                          dropped, ' was' if dropped == 1 else 's were'))
                                                      if dropped else '',
                                                      plan_rules.duration_min[0], plan_rules.duration_min[1]))
                        plan, problems = fitted, []
            if not problems:
                sent = rules.server_plan(rules.title_the_plan(plan, plan_rules), plan_rules)
                check_started = time.monotonic()
                checked = self.tool(res, 'validate_daily_lift_plan', {'profile': key, 'date': day, 'plan': sent})
                res.timings['validateMs'] = res.timings.get('validateMs', 0) + int(
                    (time.monotonic() - check_started) * 1000)
                answer = checked.structured or {}
                res.server_checked = answer.get('serverChecked')
                if answer.get('ok') is True:
                    res.timings['planStepMs'] = int((time.monotonic() - started) * 1000)
                    res.inner_plan = plan
                    return sent, answer
                problems = [('server', e) for e in answer.get('errors') or ['the plan was refused']]
            res.problems.extend(code for code, _ in problems)
            if self.trace is not None:
                self.trace.append({'planProblems': [m for _, m in problems]})
            if attempt == cfg.repair_rounds:
                break
            res.model['repairRounds'] += 1
            listed = '\n'.join('%d) %s' % (n, m) for n, (_, m) in enumerate(problems[:12], 1))
            messages = base + [{'role': 'assistant', 'content': (reply.content or '')[:6000]},
                               {'role': 'user', 'content': rules.ASK_REPAIR.format(problems=listed)}]
        res.timings['planStepMs'] = int((time.monotonic() - started) * 1000)
        raise Stop('invalid_plan', 'the model did not produce an acceptable plan in %d tries; nothing was saved'
                   % (cfg.repair_rounds + 1))

    @staticmethod
    def mend(plan, candidates, plan_rules, schema):
        """variety.mend with its block rounds fitted to the length, or None when a rule still fails."""
        def passes(trial):
            return not rules.policy_problems(trial, candidates, plan_rules, schema)
        mended = variety.mend(plan, candidates, plan_rules, lambda p: rules.estimate_minutes(p, plan_rules))
        if mended is None:
            return None
        if passes(mended):
            return mended
        fitted = rules.fit_length(mended, candidates, plan_rules, check=passes)
        return fitted if fitted is not None and passes(fitted) else None

    def commit(self, res, key, day, plan):
        """Save the checked plan. The runner does this itself; the model never sees a write tool."""
        started = time.monotonic()
        try:
            result = self.tool(res, 'create_daily_lift', {'profile': key, 'date': day, 'plan': plan},
                               allow_error=True)
        except McpError as error:          # e.g. no answer within mcp.call_timeout_s: the save may have happened
            result, outcome = None, 'write_unknown'
            res.detail = error.message
        res.timings['commitMs'] = int((time.monotonic() - started) * 1000)
        if result is not None and not result.is_error:
            out = result.structured or {}
            res.workout_id = out.get('workoutId')
            if out.get('result') == 'unchanged':
                raise Stop('unchanged', 'the same plan was already saved for this date')
            raise Stop('created', 'saved as the Daily Lift; the trainer picks the weights')
        if result is not None:
            res.detail = result.text[:500]
            low = result.text.lower()
            outcome = next((o for phrase, o in WRITE_ERRORS if phrase in low), 'write_failed')
            if outcome in WRITE_REASONS:
                raise Stop(outcome, WRITE_REASONS[outcome])
        # The save may or may not have happened: look before deciding.
        try:
            again = self.tool(res, 'get_daily_lift', {'profile': key, 'date': day}, allow_error=True)
        except (Stop, McpError):
            again = None
        if again is not None and not again.is_error and (again.structured or {}).get('status') not in (None, 'none'):
            res.workout_id = ((again.structured or {}).get('workout') or {}).get('workoutId')
            raise Stop('exists', 'saving reported a problem, but the date now has a Daily Lift; it is kept')
        raise Stop(outcome, 'saving failed; the trainer keeps what it shows' if outcome == 'write_failed' else
                   'the save may not have happened; the next run checks the date first')

    # ------------------------------------------------------------------------------------------ output
    def print_plan(self, res, plan, checked, plan_rules, candidates):
        names = {}
        for movement in checked.get('movements') or []:
            if isinstance(movement, dict) and movement.get('movementId'):
                names[movement['movementId']] = movement.get('name')
        document = {'dryRun': True, 'profile': res.key, 'date': res.day, 'outcome': 'dry_run', 'plan': plan,
                    'estimatedMin': rules.estimate_minutes(plan, plan_rules),
                    'trainerShowsMin': checked.get('estimatedMin'), 'workingSets': checked.get('workingSets'),
                    'serverChecked': checked.get('serverChecked'), 'warnings': checked.get('warnings') or [],
                    'movementNames': names, 'notes': res.notes}
        document['settings'] = dict(plan_rules.log_view(),
                                    dayReason=(plan_rules.day or {}).get('reason') if plan_rules.day else None)
        used = {i['movementId'] for b in plan['blocks'] for i in b['items']}
        document['movementSetups'] = {c.movement_id: dict(c.setup, primaryGroup=c.primary, coreFinisher=c.finisher)
                                      for c in candidates if c.movement_id in used}
        document['setupChanges'] = res.setup
        if res.tiers:
            document['tiers'] = {'chosen': res.tiers['chosen'], 'recommended': res.tiers['recommended'],
                                 'reason': res.tiers['reason'], 'oura': res.tiers['oura'],
                                 'lowerRange': res.tiers['lower_rules'].duration_min,
                                 'versions': {t: self.version_view(v, plan_rules)
                                              for t, v in res.tiers['versions'].items()}}
        self.out.write(json.dumps(document, indent=2, ensure_ascii=False) + '\n')
        self.out.flush()

    def finish(self, res):
        if res.write_ledger and not res.dry_run and res.key and res.day:
            try:
                fields = {'status': res.outcome, 'runId': self.run_id}
                if res.outcome == 'write_limited' and res.attempts:
                    # The budget refused the save before it reached the trainer: give the attempt back.
                    res.attempts -= 1
                    fields['attempts'] = res.attempts
                if res.workout_id:
                    fields['workoutId'] = res.workout_id
                if res.plan_sha and res.outcome in ('created', 'unchanged'):
                    fields['planSha256'] = res.plan_sha
                Ledger(os.path.join(self.state, 'ledger'), res.key, self.log).put(res.day, **fields)
            except OSError as error:
                self.log.error('the ledger could not be written (%s)' % type(error).__name__)
        if (res.tiers and not res.dry_run and res.key and res.day and res.workout_id
                and res.outcome in ('created', 'unchanged')):
            try:
                t = res.tiers
                tier_store.save(self.state, res.key, res.day, tier_store.new_record(
                    res.key, res.day, t['chosen'], t['recommended'], t['reason'], t['oura'],
                    {tier: self.version_view(v, res.rules) for tier, v in t['versions'].items()}, res.workout_id))
            except OSError as error:
                self.log.error('the tier file could not be written (%s)' % type(error).__name__)
        try:
            self.runlog.append(res.record(self.run_id, self.s.model.model))
        except OSError as error:
            self.log.error('the run log could not be written (%s)' % type(error).__name__)
        if self.trace is not None:
            try:
                path = write_debug(os.path.join(self.state, 'debug'), '%s-%s.json' % (self.run_id, res.ref),
                                   {'runId': self.run_id, 'profile': res.key, 'date': res.day,
                                    'outcome': res.outcome, 'reason': res.reason, 'detail': res.detail,
                                    'steps': self.trace},
                                   secrets=[self.s.api_key])
                self.log.info('debug file written: %s' % os.path.basename(path))
            except OSError as error:
                self.log.error('the debug file could not be written (%s)' % type(error).__name__)
        shape = rules.plan_shape(res.plan, res.rules) if res.plan else None
        line = '%s: profile %s, %s: %s' % (PROGRAM, res.ref, res.day or '?', res.outcome)
        if shape and res.outcome in ('created', 'unchanged', 'dry_run'):
            line += ' (%d working sets, about %d min)' % (shape['workingSets'], shape['estimatedMin'])
        line += ' - %s [exit %d]' % (res.reason, res.exit_code)
        if res.exit_code == EXIT_OK:
            self.log.info(line)
        else:
            self.log.warn(line)
        if not res.dry_run:
            self.out.write(self.log.scrub(line) + '\n')
        elif res.outcome != 'dry_run':
            self.out.write(json.dumps({'dryRun': True, 'profile': res.key, 'date': res.day, 'outcome': res.outcome,
                                       'exitCode': res.exit_code, 'reason': res.reason, 'notes': res.notes},
                                      indent=2, ensure_ascii=False) + '\n')
        self.out.flush()
        self.notify(res)

    def notify(self, res):
        if not self.s.notify_command:
            return
        env = dict(os.environ)
        env.update({'WORKOUT_MCP_DAILY_OUTCOME': res.outcome, 'WORKOUT_MCP_DAILY_EXIT': str(res.exit_code),
                    'WORKOUT_MCP_DAILY_DATE': res.day or '', 'WORKOUT_MCP_DAILY_PROFILE': res.ref,
                    'WORKOUT_MCP_DAILY_DRY_RUN': '1' if res.dry_run else '0',
                    'WORKOUT_MCP_DAILY_MESSAGE': self.log.scrub(res.reason)[:200]})
        try:
            subprocess.run(self.s.notify_command, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=NOTIFY_TIMEOUT, check=False)
        except (OSError, subprocess.SubprocessError) as error:
            self.log.warn('notify_command failed (%s)' % type(error).__name__)


# ------------------------------------------------------------------------------------------------ --check
def check(settings, log, out):
    out.write('%s %s\n' % (PROGRAM, __version__))
    for key, value in settings.describe().items():
        if key != 'problems':
            out.write('  %-17s %s\n' % (key, json.dumps(value, ensure_ascii=False, default=str)))
    code = EXIT_OK
    model = client_for(settings.model, settings.api_key, log)
    try:
        if settings.model.health_url:
            model.health()
            out.write('Model server health: ok\n')
        ids = model.list_models()
        if ids is None:
            out.write('Model list: this server has no /models route\n')
        elif settings.model.model in ids:
            out.write('Model list: the configured model is listed\n')
        else:
            out.write('Model list: the configured model is NOT listed (the server lists %d)\n' % len(ids))
            code = EXIT_CONFIG
    except ModelError as error:
        out.write('Model server: FAILED (%s: %s)\n' % (error.kind, error.message))
        code = EXIT_CONFIG if error.kind == 'auth' else EXIT_TEMPORARY
    cfg = settings.mcp
    command = (list(cfg.command) + (['--config', cfg.config] if cfg.config else [])) if cfg.command \
        else default_command(cfg.config)
    client = McpClient(command, child_environment(cfg.env, add_package_path=not cfg.command), log, cwd=cfg.cwd,
                       protocol=cfg.protocol, start_timeout=cfg.start_timeout_s, call_timeout=cfg.call_timeout_s)
    try:
        client.start()
        names = sorted(t['name'] for t in client.tools)
        out.write('MCP server: ok (%s protocol, %d tools; write tools %s)\n' % (
            client.era, len(names), 'offered' if 'create_daily_lift' in names else 'NOT offered'))
        result = client.call_tool('list_profiles', {})
        if result.is_error:
            out.write('Profiles: FAILED (%s)\n' % log.scrub(result.text)[:300])
            code = code or EXIT_TEMPORARY
        else:
            rows = {p['key']: p for p in (result.structured or {}).get('profiles') or []}
            keys = settings.profiles or [(result.structured or {}).get('defaultProfile')]
            if keys == [None]:
                keys = [key for key, row in rows.items() if row.get('canWrite')]
                if not keys:
                    out.write('Profiles: %d readable and none may be changed\n' % len(rows))
                    code = EXIT_CONFIG
            for key in keys:
                row = rows.get(key)
                state = 'not readable' if row is None else ('readable and writable' if row.get('canWrite')
                                                              else 'readable, NOT writable')
                out.write('Profile %s (log reference %s): %s\n' % (key, log_ref(key), state))
                if row is None:
                    code = EXIT_CONFIG
    except McpError as error:
        out.write('MCP server: FAILED (%s)\n' % error.message)
        code = EXIT_CONFIG
    finally:
        client.close()
    return code


# ------------------------------------------------------------------------------------------------ command line
def _day(text):
    try:
        return dates.parse_day(text).isoformat()
    except ValueError as error:
        raise argparse.ArgumentTypeError(str(error))


def _profile(text):
    if not PROFILE_KEY.match(text or ''):
        raise argparse.ArgumentTypeError('a profile key is 1-64 letters, digits, "-" or "_"')
    return text


def build_parser():
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description='Plan the Daily Lift with a local model and save it through the workout MCP server. Plans '
                    'never set weights or training modes; any failure keeps what the trainer already shows.')
    parser.add_argument('--config', metavar='PATH',
                        help='runner settings (default: $WORKOUT_MCP_DAILY_CONFIG, else '
                             '~/.config/workout-mcp/daily.json)')
    parser.add_argument('--profile', metavar='KEY', type=_profile,
                        help='plan only this profile (default: the profiles in the settings)')
    parser.add_argument('--date', metavar='YYYY-MM-DD', type=_day,
                        help="plan this date instead of today (yesterday to two weeks ahead, the trainer's calendar)")
    parser.add_argument('--dry-run', action='store_true', help='plan and check, print the plan, save nothing')
    parser.add_argument('--debug', action='store_true',
                        help='also write the prompts and model answers to a debug file in the state folder')
    parser.add_argument('--quiet', action='store_true', help='log errors only')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--check', action='store_true',
                      help='check the settings, the model server and the MCP server, then exit (plans nothing)')
    mode.add_argument('--example-config', action='store_true', help='print an example settings file, then exit')
    mode.add_argument('--version', action='store_true', help='print the version, then exit')
    return parser


def main(argv=None, out=None):
    out = out or sys.stdout
    args = build_parser().parse_args(argv)
    if args.version:
        out.write('%s %s\n' % (PROGRAM, __version__))
        return EXIT_OK
    if args.example_config:
        out.write(json.dumps(EXAMPLE, indent=2) + '\n')
        return EXIT_OK
    settings = load_settings(args.config)
    level = 'error' if args.quiet else ('debug' if args.debug else settings.log_level)
    log = Logger(level, name=PROGRAM)
    if settings.api_key:
        log.add_secret(settings.api_key)
    if settings.problems:
        for problem in settings.problems:
            log.error('settings: %s' % problem)
        return EXIT_CONFIG
    if args.check:
        return check(settings, log, out)
    try:
        runner = Runner(settings, args, log, out)
    except OSError as error:
        log.error('settings: the state folder cannot be used (%s)' % type(error).__name__)
        return EXIT_CONFIG
    try:
        return runner.run()
    except KeyboardInterrupt:
        return 130


if __name__ == '__main__':
    sys.exit(main())
