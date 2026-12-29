"""Settings of the Daily Lift runner (`python3 -m workout_mcp.daily`): one JSON file, checked strictly.

The file is --config PATH, else $WORKOUT_MCP_DAILY_CONFIG, else <user config folder>/workout-mcp/daily.json. It holds
no secrets. The model's API key comes from a file only its owner can read (`model.api_key_file`) or from the
environment variable named in `model.api_key_env`; the companion token stays in the MCP server's own settings (a
token file), which the runner passes on through `mcp.env` or `mcp.config`.

Unknown settings, wrong types and values outside the limits are problems, and the runner does nothing until they are
fixed. Keys that start with "_" are ignored, so they can hold comments.

The policy can only tighten the rules every plan follows anyway (plans.py). Weights and training modes cannot be
switched on: the runner's plans never carry them.

Goal profiles (`goals.strength`, `goals.muscle`, `goals.endurance`) shape plans when the companion API has Daily Lift
settings (version 2.1 or newer, read through get_daily_lift_settings): the profile's goal picks one, which then
replaces policy.reps, rest_s, max_rounds, max_items_per_block, movements and max_sets, and the profile's length
replaces policy.duration_min. Each value stays inside the plan rules. Without those settings (an older companion, or
policy.follow_settings false) the policy values apply as before.
"""
import importlib.util
import json
import os
import re
import stat
import sys
import urllib.parse

from . import plans
from .config import PROFILE_KEY, default_config_path, is_loopback_host, owner_only, zone_problem

ENV_CONFIG = 'WORKOUT_MCP_DAILY_CONFIG'
CONFIG_NAME = 'daily.json'
MAX_CONFIG_BYTES = 64 * 1024
MAX_KEY_BYTES = 4096
MAX_PROFILES = 10
KEY_TEXT = re.compile(r'^[\x21-\x7e]{4,4096}$')          # one header-safe line: printable ASCII, no spaces
ENV_NAME = re.compile(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$')
LOG_LEVELS = ('quiet', 'error', 'info', 'debug')
# chat request fields the runner sets itself; extra_body may not replace them
RESERVED_BODY_KEYS = ('model', 'messages', 'tools', 'tool_choice', 'response_format', 'stream', 'max_tokens',
                      'max_completion_tokens', 'temperature', 'n', 'functions', 'function_call', 'parallel_tool_calls')
SECRET_ENV = ('WORKOUT_MCP_TOKEN',)
# Settings of the MCP server the runner sets itself, so both sides follow one policy.
RUNNER_ENV = {'WORKOUT_MCP_REQUIRE_KNOWN_IDLE': 'policy.require_known_idle'}

# setting: (kind, default, low, high). Kinds: int, num, bool, text, url, path, envname, strlist, strmap, obj,
# pair (two whole numbers low..high, first <= second), choice (high holds the options), label (one line of at most
# `high` characters; may be empty).
MODEL_SPEC = {
    # openai: any server with an OpenAI-compatible API, at home or hosted. anthropic: Claude (claude_client).
    'provider': ('choice', 'openai', None, ('openai', 'anthropic')),
    # How much the model thinks before it answers (provider anthropic only).
    'effort': ('choice', 'default', None, ('default', 'low', 'medium', 'high', 'xhigh', 'max')),
    'base_url': ('url', None, None, None),
    'model': ('text', None, None, None),
    'api_key_file': ('path', None, None, None),
    'api_key_env': ('envname', None, None, None),
    'request_timeout_s': ('num', 600, 5, 3600),
    'temperature': ('num', 0.3, 0, 2),
    'max_tokens': ('int', 2048, 256, 32768),
    'tool_max_tokens': ('int', 1024, 128, 32768),
    'seed': ('int', None, 0, 2 ** 31 - 1),
    'max_tool_calls': ('int', 6, 0, 20),
    'tool_phase_s': ('num', 300, 10, 3600),
    'tool_result_chars': ('int', 6000, 500, 50000),
    'repair_rounds': ('int', 2, 0, 2),
    'health_url': ('url', None, None, None),
    'load_endpoint': ('bool', False, None, None),
    'load_timeout_s': ('num', 900, 10, 3600),
    'wait_minutes': ('num', 20, 0, 120),
    'chat_retries': ('int', 1, 0, 3),
    'structured_output': ('choice', 'json_schema', None, ('json_schema', 'json_object', 'none')),
    'extra_body': ('obj', None, None, None),
    'allow_insecure_http': ('bool', False, None, None),
    'ca_file': ('path', None, None, None),
}
MCP_SPEC = {
    'command': ('strlist', None, None, None),
    'config': ('path', None, None, None),
    'env': ('strmap', None, None, None),
    'cwd': ('path', None, None, None),
    'protocol': ('choice', 'auto', None, ('auto', 'modern', 'legacy')),
    'start_timeout_s': ('num', 30, 1, 300),
    'call_timeout_s': ('num', 120, 5, 900),
}
POLICY_SPEC = {
    'duration_min': ('pair', [20, 60], 5, 180),
    'max_sets': ('int', plans.MAX_WORKING_SETS, 1, plans.MAX_WORKING_SETS),
    'reps': ('pair', [3, 20], plans.REPS[0], plans.REPS[1]),
    'rest_s': ('pair', [plans.REST[0], plans.REST[1]], plans.REST[0], plans.REST[1]),
    'max_rounds': ('int', plans.ROUNDS[1], plans.ROUNDS[0], plans.ROUNDS[1]),
    'blocks': ('pair', [plans.BLOCKS[0], plans.BLOCKS[1]], plans.BLOCKS[0], plans.BLOCKS[1]),
    'max_items_per_block': ('int', 6, plans.ITEMS[0], plans.ITEMS[1]),
    'movements': ('pair', [3, 10], 1, 30),
    'max_sets_per_movement': ('int', 8, 1, plans.MAX_WORKING_SETS),
    'candidate_days': ('int', 90, 7, 3650),
    # Variety (variety.py; with Daily Lift settings only): movements done in the last repeat_days rest, the others
    # done in the last rotation_days take turns, and a plan spreads over the parts of the day's muscle area.
    'variety': ('bool', True, None, None),
    'repeat_days': ('int', 14, 0, 60),
    'rotation_days': ('int', 400, 30, 3650),
    'min_candidates': ('int', 3, 1, 50),
    'max_candidates': ('int', 40, 3, 100),
    'overview_days': ('int', 28, 7, 90),
    'recent_days': ('int', 14, 1, 90),
    'skip_if_trained_today': ('bool', True, None, None),
    'require_known_idle': ('bool', True, None, None),
    'max_attempts_per_day': ('int', 2, 1, 10),
    'follow_settings': ('bool', True, None, None),
    # With no split day: movements whose primary muscle group was worked this many days before the plan are left
    # out (0 = off); see daily_policy.rest_worked_groups.
    'rest_worked_days': ('int', 1, 0, 7),
    # Put in front of every saved title ("Daily Lift: Push — ..."); "" for none. See daily_policy.title_the_plan.
    'title_prefix': ('label', 'Daily Lift', None, 30),
    # Most seconds of rest after any set, and most movements per block with a rest after them (the others rest
    # 0). The defaults limit nothing; see daily_policy.PlanRules._limit_rests.
    'rest_max_s': ('int', plans.REST[1], plans.REST[0], plans.REST[1]),
    'rests_per_block': ('int', plans.ITEMS[1], 0, plans.ITEMS[1]),
    # The planner's pace: seconds a set takes besides its reps and its rest (getting to it, setting up, the
    # trainer's own pauses, the person's own breather) and seconds per rep. The defaults are the companion
    # builder's formula (what the trainer shows); a person's own pace comes from their recorded workouts.
    'set_seconds': ('int', plans.SETUP_SECONDS, 5, 300),
    'rep_seconds': ('num', plans.SECONDS_PER_REP, 0.5, 10),
    # The trainer's modes in plans (warm-up first sets, burnout or drop-set last sets, eccentric, chains, spotter),
    # only when the companion API takes them (planFeatures "modes": companion 2.2 on backend v125).
    'modes': ('bool', False, None, None),
    'max_drop_sets': ('int', 1, 0, 6),
    # Send the plan's length at this pace (durationSec) so the trainer shows it; needs planFeatures "durationSec".
    'send_duration': ('bool', False, None, None),
    # Two versions of every Daily Lift: the planned one ("higher") and a lighter one cut from it ("lower": the
    # same movements, lower_share of the length, no drop sets, eccentric or chains, one burnout at most). Oura's
    # numbers for the day pick the version (readiness under tier_readiness_min or sleep under tier_sleep_min:
    # lower) when the person connected Oura (oura_app); otherwise default_tier. See daily_policy.lower_tier.
    'tiers': ('bool', False, None, None),
    # What the person told their coach (planner_notes, written by the coach service) goes into their brief.
    'planner_notes': ('bool', True, None, None),
    'lower_share': ('num', 0.7, 0.3, 0.95),
    'tier_readiness_min': ('int', 70, 1, 100),
    'tier_sleep_min': ('int', 60, 1, 100),
    'default_tier': ('choice', 'higher', None, ('higher', 'lower')),
}
GOALS = ('strength', 'muscle', 'endurance')
# One goal profile. reps and rest_s bound every set; typical_reps is what the prompt asks for most; items_per_block
# is [fewest, most] movements per block (the fewest only when the block's setup group has that many movements);
# rounds [fewest, most] per block; movements [fewest, most] different ones; core_finisher allows a short core block at
# the end of a split day; compounds_first asks for compound movements (several muscle groups) in the first block.
GOAL_SPEC = {
    'reps': ('pair', None, plans.REPS[0], plans.REPS[1]),
    'typical_reps': ('pair', None, plans.REPS[0], plans.REPS[1]),
    'rest_s': ('pair', None, plans.REST[0], plans.REST[1]),
    'items_per_block': ('pair', None, plans.ITEMS[0], plans.ITEMS[1]),
    'rounds': ('pair', None, plans.ROUNDS[0], plans.ROUNDS[1]),
    'movements': ('pair', None, 1, 30),
    'max_sets': ('int', None, 1, plans.MAX_WORKING_SETS),
    'core_finisher': ('bool', None, None, None),
    'compounds_first': ('bool', None, None, None),
}
GOAL_DEFAULTS = {
    'strength': {'reps': [3, 6], 'typical_reps': [3, 6], 'rest_s': [120, 180], 'items_per_block': [1, 2],
                 'rounds': [3, 5], 'movements': [3, 6], 'max_sets': 30, 'core_finisher': False,
                 'compounds_first': True},
    'muscle': {'reps': [6, 15], 'typical_reps': [8, 12], 'rest_s': [45, 90], 'items_per_block': [2, 3],
               'rounds': [3, 4], 'movements': [4, 8], 'max_sets': 40, 'core_finisher': True,
               'compounds_first': False},
    'endurance': {'reps': [12, 20], 'typical_reps': [12, 20], 'rest_s': [0, 45], 'items_per_block': [3, 6],
                  'rounds': [2, 4], 'movements': [5, 12], 'max_sets': 60, 'core_finisher': True,
                  'compounds_first': False},
}
TOP_SPEC = {
    'profiles': ('profiles', None, None, None),
    'time_zone': ('zone', None, None, None),
    'state_dir': ('path', None, None, None),
    'deadline_minutes': ('num', 45, 1, 240),
    'notify_command': ('strlist', None, None, None),
    'log_level': ('choice', 'info', None, LOG_LEVELS),
    # The Oura application file (oura.OuraApp.load); people connect their own Oura accounts through the coach
    # service. Without it Oura is not read.
    'oura_app': ('path', None, None, None),
    # Policy changes for one profile: {"<profile>": {"set_seconds": 70, ...}} on top of `policy` (any policy
    # setting but require_known_idle). For people whose pace or wishes differ; see Settings.policy_for.
    'profile_policy': ('obj', None, None, None),
}
SECTIONS = {'model': MODEL_SPEC, 'mcp': MCP_SPEC, 'policy': POLICY_SPEC}

EXAMPLE = {
    '_comment': 'Daily Lift runner settings. Replace the placeholders; the README section "Daily Lift runner" '
                'explains every setting.',
    'model': {
        'base_url': 'http://127.0.0.1:8000/v1',
        'model': '<model id, as listed by GET /v1/models>',
        'api_key_file': '~/.config/workout-mcp/model-api-key',
        'request_timeout_s': 600,
        'extra_body': {},
    },
    'mcp': {
        'env': {'WORKOUT_MCP_URL': 'https://trainer.example.org',
                'WORKOUT_MCP_TOKEN_FILE': '~/.config/workout-mcp/token'},
    },
    'profiles': ['profile-a'],
    'policy': {'duration_min': [20, 45], 'max_sets': 30},
}


class Section:
    """Attribute access to one checked settings section."""

    def __init__(self, values):
        self.__dict__.update(values)

    def as_dict(self):
        return dict(self.__dict__)


class Settings:
    """Resolved runner settings. `problems` lists everything that must be fixed before a run."""

    def __init__(self):
        self.path = None
        self.problems = []
        self.model = Section(defaults(MODEL_SPEC))
        self.mcp = Section(defaults(MCP_SPEC))
        self.policy = Section(defaults(POLICY_SPEC))
        self.goals = {goal: Section(json.loads(json.dumps(GOAL_DEFAULTS[goal]))) for goal in GOALS}
        for key, value in defaults(TOP_SPEC).items():
            setattr(self, key, value)
        self.state_dir = default_state_dir()
        self.api_key = None
        self.api_key_source = None

    def policy_for(self, key):
        """The policy for one profile: `policy` with that profile's profile_policy changes."""
        return (getattr(self, 'profile_policies', None) or {}).get(key) or self.policy

    def describe(self):
        """Settings for display (`--check`); the API key itself never appears."""
        model = self.model.as_dict()
        return {
            'config_file': self.path,
            'model': model,
            'api_key': ('set (from %s)' % self.api_key_source) if self.api_key else 'not set',
            'mcp': dict(self.mcp.as_dict(), env=sorted((self.mcp.env or {}).keys())),
            'profiles': self.profiles,
            'time_zone': self.time_zone or "(the trainer's calendar, else this computer's zone)",
            'state_dir': self.state_dir,
            'deadline_minutes': self.deadline_minutes,
            'notify_command': bool(self.notify_command),
            'policy': self.policy.as_dict(),
            'goals': {goal: section.as_dict() for goal, section in self.goals.items()},
            'problems': list(self.problems),
        }


def defaults(spec):
    return {key: (list(entry[1]) if isinstance(entry[1], list) else entry[1]) for key, entry in spec.items()}


def default_daily_config_path(environ=None):
    return os.path.join(os.path.dirname(default_config_path(environ)), CONFIG_NAME)


def default_state_dir(environ=None):
    env = os.environ if environ is None else environ
    home = os.path.expanduser('~')
    if sys.platform == 'darwin':
        base = os.path.join(home, 'Library', 'Application Support')
    elif os.name == 'nt':
        base = env.get('LOCALAPPDATA') or os.path.join(home, 'AppData', 'Local')
    else:
        base = env.get('XDG_STATE_HOME') or os.path.join(home, '.local', 'state')
    return os.path.join(base, 'workout-mcp', 'daily')


def url_problem(where, url, allow_insecure_http):
    """None when `url` is a usable http(s) URL for the model server, else a message."""
    parts = urllib.parse.urlsplit(url.strip())
    if parts.scheme not in ('http', 'https'):
        return '%s must start with http:// or https://' % where
    if not parts.hostname:
        return '%s has no host name' % where
    if parts.username or parts.password:
        return '%s must not contain a user name or password' % where
    if parts.query or parts.fragment:
        return '%s must not have a query string or fragment' % where
    try:
        parts.port
    except ValueError:
        return '%s has an invalid port' % where
    if parts.scheme == 'http' and not is_loopback_host(parts.hostname) and not allow_insecure_http:
        return ('%s uses plain http to another computer, so prompts with training data (and the API key) would '
                'travel unencrypted; use https, or set model.allow_insecure_http to true if you accept that' % where)
    return None


def _show(key):
    return str(key)[:40]


def _check_value(where, value, spec, problems):
    """(ok, cleaned value) for one setting."""
    kind, _default, low, high = spec
    if kind == 'bool':
        if isinstance(value, bool):
            return True, value
        problems.append('%s must be true or false' % where)
    elif kind in ('int', 'num'):
        if isinstance(value, bool) or not isinstance(value, (int, float)) or (kind == 'int' and not (
                isinstance(value, int) or (isinstance(value, float) and value.is_integer()))):
            problems.append('%s must be %s from %s to %s' % (where, 'a whole number' if kind == 'int' else 'a number',
                                                             low, high))
        elif not low <= value <= high:
            problems.append('%s must be from %s to %s (got %s)' % (where, low, high, value))
        else:
            return True, int(value) if kind == 'int' else value
    elif kind in ('text', 'url', 'path', 'envname'):
        if not isinstance(value, str) or not value.strip() or len(value) > 2048:
            problems.append('%s must be non-empty text' % where)
        elif kind == 'envname' and not ENV_NAME.match(value.strip()):
            problems.append('%s must be an environment variable name (letters, digits, "_")' % where)
        else:
            value = value.strip()
            return True, os.path.expanduser(value) if kind == 'path' else value
    elif kind == 'label':
        if isinstance(value, str) and len(' '.join(value.split())) <= high and '\n' not in value:
            return True, ' '.join(value.split())
        problems.append('%s must be one line of at most %d characters ("" for none)' % (where, high))
    elif kind == 'choice':
        if value in high:
            return True, value
        problems.append('%s must be one of: %s' % (where, ', '.join(high)))
    elif kind == 'pair':
        if (isinstance(value, list) and len(value) == 2 and all(isinstance(v, int) and not isinstance(v, bool)
                                                                 for v in value)
                and low <= value[0] <= value[1] <= high):
            return True, list(value)
        problems.append('%s must be [low, high]: two whole numbers from %s to %s, low first' % (where, low, high))
    elif kind == 'strlist':
        if isinstance(value, list) and value and len(value) <= 64 and all(isinstance(v, str) and v for v in value):
            return True, list(value)
        problems.append('%s must be a non-empty list of text' % where)
    elif kind == 'strmap':
        if isinstance(value, dict) and all(isinstance(k, str) and ENV_NAME.match(k) and isinstance(v, str)
                                           for k, v in value.items()):
            return True, dict(value)
        problems.append('%s must map environment variable names to text' % where)
    elif kind == 'obj':
        if isinstance(value, dict):
            return True, dict(value)
        problems.append('%s must be an object' % where)
    elif kind == 'profiles':
        if (isinstance(value, list) and 1 <= len(value) <= MAX_PROFILES
                and all(isinstance(v, str) and PROFILE_KEY.match(v) for v in value) and len(set(value)) == len(value)):
            return True, list(value)
        problems.append('%s must list 1 to %d different profile keys (letters, digits, "-" or "_")'
                        % (where, MAX_PROFILES))
    elif kind == 'zone':
        problem = zone_problem(value) if isinstance(value, str) and value.strip() else 'time_zone must be text'
        if problem is None:
            return True, value.strip()
        problems.append(problem)
    return False, None


def _apply(where, data, spec, target, problems, also_allowed=()):
    """Check the settings in `data` (one section) and store the clean ones on `target` (a dict)."""
    if not isinstance(data, dict):
        problems.append('%s must be an object' % where)
        return
    for key, value in data.items():
        if not isinstance(key, str) or key.startswith('_'):
            continue
        name = '%s.%s' % (where, key) if where else key
        if key not in spec:
            if plans.is_load_key(key):
                problems.append('%s is not a setting: plans never carry weights or training modes, and that cannot '
                                'be switched on' % _show(name))
            else:
                problems.append('unknown setting %s (allowed: %s)' % (_show(name),
                                                                      ', '.join(sorted(list(spec) + list(also_allowed)))))
            continue
        if value is None:
            continue
        ok, clean = _check_value(name, value, spec[key], problems)
        if ok:
            target[key] = clean


PROFILE_POLICY_EXCLUDED = ('require_known_idle',)      # the MCP server's setting, shared by every profile


def _apply_profile_policy(settings, problems):
    """profile_policy.<profile>: policy settings for one profile, checked like `policy`, merged over it."""
    raw = settings.profile_policy
    settings.profile_policies = {}
    if raw is None:
        return
    spec = {k: v for k, v in POLICY_SPEC.items() if k not in PROFILE_POLICY_EXCLUDED}
    for key, changes in sorted(raw.items()):
        where = 'profile_policy.%s' % key
        if not PROFILE_KEY.match(key):
            problems.append('%s: not a profile key' % where)
            continue
        if settings.profiles is not None and key not in settings.profiles:
            problems.append('%s: that profile is not in profiles' % where)
            continue
        if isinstance(changes, dict) and any(k in PROFILE_POLICY_EXCLUDED for k in changes):
            problems.append('%s may not set %s (it applies to every profile)' % (where, ', '.join(
                k for k in changes if k in PROFILE_POLICY_EXCLUDED)))
            continue
        values = settings.policy.as_dict()
        _apply(where, changes, spec, values, problems)
        settings.profile_policies[key] = Section(values)


def _apply_goals(data, settings, problems):
    """goals.<goal> overrides on top of GOAL_DEFAULTS, each checked against GOAL_SPEC and the plan rules."""
    if data is None:
        return
    if not isinstance(data, dict):
        problems.append('goals must be an object with any of: %s' % ', '.join(GOALS))
        return
    for goal, values in data.items():
        if not isinstance(goal, str) or goal.startswith('_'):
            continue
        if goal not in GOALS:
            problems.append('unknown goal goals.%s (allowed: %s)' % (_show(goal), ', '.join(GOALS)))
            continue
        merged = json.loads(json.dumps(GOAL_DEFAULTS[goal]))
        _apply('goals.' + goal, values, GOAL_SPEC, merged, problems)
        where = 'goals.' + goal
        if not merged['reps'][0] <= merged['typical_reps'][0] <= merged['typical_reps'][1] <= merged['reps'][1]:
            problems.append('%s.typical_reps must lie inside %s.reps' % (where, where))
        if merged['movements'][0] > merged['max_sets']:
            problems.append('%s.movements needs more movements than %s.max_sets allows sets' % (where, where))
        if merged['movements'][0] > plans.BLOCKS[1] * merged['items_per_block'][1]:
            problems.append('%s.movements needs more movements than the blocks can hold' % where)
        settings.goals[goal] = Section(merged)


def read_key_file(path, problems, setting='model.api_key_file'):
    """The key in `path` (owner-only, one printable line) or None with a problem added."""
    name = os.path.basename(path) or path
    try:
        st = os.stat(path)
    except OSError:
        problems.append('%s %s does not exist' % (setting, name))
        return None
    if not stat.S_ISREG(st.st_mode) or st.st_size > MAX_KEY_BYTES:
        problems.append('%s %s is not a small regular file' % (setting, name))
        return None
    if not owner_only(st):
        problems.append('%s %s can be read by other users (mode %03o); run: chmod 600 on it'
                        % (setting, name, st.st_mode & 0o777))
        return None
    try:
        with open(path, 'r', encoding='utf-8') as handle:
            value = handle.read().strip()
    except (OSError, UnicodeDecodeError):
        problems.append('%s %s cannot be read as text' % (setting, name))
        return None
    if not KEY_TEXT.match(value):
        problems.append('%s %s does not hold one line of printable characters without spaces' % (setting, name))
        return None
    return value


def load_settings(path=None, environ=None):
    """Read and check the runner settings. Never raises for bad input; see Settings.problems."""
    env = os.environ if environ is None else environ
    settings = Settings()
    problems = settings.problems
    settings.state_dir = default_state_dir(env)
    explicit = path or env.get(ENV_CONFIG)
    candidate = os.path.expanduser(explicit) if explicit else default_daily_config_path(env)
    settings.path = candidate
    name = os.path.basename(candidate) or candidate
    try:
        st = os.stat(candidate)
    except OSError:
        problems.append('config file %s does not exist (create one: python3 -m workout_mcp.daily --example-config)'
                        % name)
        return settings
    if not stat.S_ISREG(st.st_mode) or st.st_size > MAX_CONFIG_BYTES:
        problems.append('config file %s is not a small regular file' % name)
        return settings
    try:
        with open(candidate, 'r', encoding='utf-8') as handle:
            data = json.loads(handle.read())
    except (OSError, UnicodeDecodeError):
        problems.append('config file %s cannot be read as UTF-8 text' % name)
        return settings
    except ValueError as error:
        problems.append('config file %s is not valid JSON (%s)' % (name, str(error).split(':')[0]))
        return settings
    if not isinstance(data, dict):
        problems.append('config file %s must hold one JSON object' % name)
        return settings

    top = {}
    _apply('', {k: v for k, v in data.items() if k not in SECTIONS and k != 'goals'}, TOP_SPEC, top, problems,
           also_allowed=list(SECTIONS) + ['goals'])
    for key, value in top.items():
        setattr(settings, key, value)
    for section, spec in SECTIONS.items():
        values = defaults(spec)
        if section in data and data[section] is not None:
            _apply(section, data[section], spec, values, problems)
        setattr(settings, section, Section(values))

    _apply_goals(data.get('goals'), settings, problems)
    _apply_profile_policy(settings, problems)

    model, mcp, policy = settings.model, settings.mcp, settings.policy
    if not model.base_url and model.provider == 'anthropic':
        if importlib.util.find_spec('anthropic') is None:
            problems.append('model.provider anthropic needs Anthropic\'s Python library: pip install anthropic')
    elif not model.base_url:
        problems.append('model.base_url is required (an OpenAI-compatible API, for example http://127.0.0.1:1234/v1)')
    else:
        problem = url_problem('model.base_url', model.base_url, model.allow_insecure_http)
        if problem:
            problems.append(problem)
        model.base_url = model.base_url.rstrip('/')
    if not model.model:
        problems.append('model.model is required (a model id the server lists under GET /v1/models)')
    if model.health_url:
        problem = url_problem('model.health_url', model.health_url, model.allow_insecure_http)
        if problem:
            problems.append(problem)
    if model.ca_file and not os.path.isfile(model.ca_file):
        problems.append('model.ca_file %s does not exist' % os.path.basename(model.ca_file))
    for key in sorted(model.extra_body or {}):
        if key in RESERVED_BODY_KEYS:
            problems.append('model.extra_body may not set %s (the runner sets it)' % _show(key))
    if model.api_key_file and model.api_key_env:
        problems.append('set model.api_key_file or model.api_key_env, not both')
    elif model.api_key_file:
        settings.api_key = read_key_file(model.api_key_file, problems)
        settings.api_key_source = 'key file' if settings.api_key else None
    elif model.api_key_env:
        value = (env.get(model.api_key_env) or '').strip()
        if not value:
            problems.append('model.api_key_env names %s, which is not set' % model.api_key_env)
        elif not KEY_TEXT.match(value):
            problems.append('the API key in %s is not one line of printable characters' % model.api_key_env)
        else:
            settings.api_key, settings.api_key_source = value, 'environment'
    for key in sorted(mcp.env or {}):
        if key in SECRET_ENV:
            problems.append('mcp.env must not hold %s (a secret in a config file); point WORKOUT_MCP_TOKEN_FILE at '
                            'an owner-only token file instead' % key)
        if key in RUNNER_ENV:
            problems.append('mcp.env must not hold %s; the runner sets it from %s' % (key, RUNNER_ENV[key]))
    if mcp.cwd and not os.path.isdir(mcp.cwd):
        problems.append('mcp.cwd %s is not a folder' % os.path.basename(mcp.cwd))
    if mcp.config and not os.path.isfile(mcp.config):
        problems.append('mcp.config %s does not exist' % os.path.basename(mcp.config))
    if policy.min_candidates > policy.max_candidates:
        problems.append('policy.min_candidates must not be larger than policy.max_candidates')
    if policy.max_sets_per_movement > policy.max_sets:
        problems.append('policy.max_sets_per_movement must not be larger than policy.max_sets')
    if policy.movements[0] > policy.max_sets:
        problems.append('policy.movements needs more movements than policy.max_sets allows sets')
    if policy.movements[0] > policy.blocks[1] * policy.max_items_per_block:
        problems.append('policy.movements needs more movements than the blocks can hold')
    if settings.state_dir:
        settings.state_dir = os.path.abspath(os.path.expanduser(settings.state_dir))
    return settings
