"""Configuration: one small interface (load_config) over a JSON file and environment variables.

Sources, lowest precedence first:
  1. a JSON config file: --config PATH, else $WORKOUT_MCP_CONFIG, else <user config folder>/workout-mcp/config.json
     when that file exists (~/.config on macOS and Linux, honouring $XDG_CONFIG_HOME; %APPDATA% on Windows);
  2. environment variables: WORKOUT_MCP_URL, WORKOUT_MCP_TOKEN or WORKOUT_MCP_TOKEN_FILE, WORKOUT_MCP_PROFILE,
     WORKOUT_MCP_TIME_ZONE, WORKOUT_MCP_READ_ONLY, WORKOUT_MCP_REQUIRE_KNOWN_IDLE, WORKOUT_MCP_LOG.

Secrets: a config file that holds a token, and any token file, must be readable by their owner only (chmod 600);
otherwise the token is refused. Problems never stop the process. They are collected in Config.problems, and every
tool call answers with them until they are fixed, so the person sees them in the chat client. Messages name files by
their base name only.
"""
import ipaddress
import json
import os
import re
import stat
import urllib.parse

try:
    from zoneinfo import ZoneInfo
except ImportError:  # pragma: no cover - zoneinfo exists from Python 3.9
    ZoneInfo = None

ENV_CONFIG = 'WORKOUT_MCP_CONFIG'
ENV_URL = 'WORKOUT_MCP_URL'
ENV_TOKEN = 'WORKOUT_MCP_TOKEN'
ENV_TOKEN_FILE = 'WORKOUT_MCP_TOKEN_FILE'
ENV_PROFILE = 'WORKOUT_MCP_PROFILE'
ENV_TIME_ZONE = 'WORKOUT_MCP_TIME_ZONE'
ENV_READ_ONLY = 'WORKOUT_MCP_READ_ONLY'
ENV_REQUIRE_KNOWN_IDLE = 'WORKOUT_MCP_REQUIRE_KNOWN_IDLE'
ENV_LOG = 'WORKOUT_MCP_LOG'

NUMBER = (int, float)
# setting -> (accepted types, low, high) ; low/high only for numbers
SETTINGS = {
    'companion_url': (str, None, None),
    'token': (str, None, None),
    'token_file': (str, None, None),
    'timeout_s': (NUMBER, 1, 120),
    'write_timeout_s': (NUMBER, 1, 300),
    'time_zone': (str, None, None),
    'default_profile': (str, None, None),
    'read_only': (bool, None, None),
    'require_known_idle': (bool, None, None),
    'familiar_movements_only': (bool, None, None),
    'expose_profile_labels': (bool, None, None),
    'allow_insecure_http': (bool, None, None),
    'ca_file': (str, None, None),
    'max_calls_per_minute': (int, 1, 1000),
    'max_writes_per_profile_per_day': (int, 1, 50),
    'log_level': (str, None, None),
}
PROFILE_KEY = re.compile(r'^[A-Za-z0-9_-]{1,64}$')
TOKEN_TEXT = re.compile(r'^[\x21-\x7e]{8,4096}$')        # one header-safe line: printable ASCII, no spaces
LOG_LEVELS = ('quiet', 'error', 'info', 'debug')
MAX_CONFIG_BYTES = 64 * 1024
MAX_TOKEN_BYTES = 4096
TRUE_WORDS = ('1', 'true', 'yes', 'on')
FALSE_WORDS = ('0', 'false', 'no', 'off', '')


class Config:
    """Resolved settings. `problems` lists everything that blocks tool calls."""

    def __init__(self):
        self.companion_url = None
        self.token = None
        self.token_source = None
        self.timeout_s = 20.0
        self.write_timeout_s = 30.0
        self.time_zone = None
        self.default_profile = None
        self.read_only = False
        # Today's Daily Lift is changed only when the companion says no workout is in progress (unknown = refuse).
        self.require_known_idle = True
        self.familiar_movements_only = True
        self.expose_profile_labels = False
        self.allow_insecure_http = False
        self.ca_file = None
        self.max_calls_per_minute = 120
        self.max_writes_per_profile_per_day = 5
        self.log_level = 'info'
        self.config_path = None
        self.problems = []

    def describe(self):
        """Settings for display (`--check`); the token itself never appears."""
        return {
            'config_file': self.config_path,
            'companion_url': self.companion_url,
            'token': ('set (from %s)' % self.token_source) if self.token else 'not set',
            'timeout_s': self.timeout_s,
            'write_timeout_s': self.write_timeout_s,
            'time_zone': self.time_zone or '(companion calendar, else this computer)',
            'default_profile': self.default_profile,
            'read_only': self.read_only,
            'require_known_idle': self.require_known_idle,
            'familiar_movements_only': self.familiar_movements_only,
            'expose_profile_labels': self.expose_profile_labels,
            'allow_insecure_http': self.allow_insecure_http,
            'ca_file': self.ca_file,
            'max_calls_per_minute': self.max_calls_per_minute,
            'max_writes_per_profile_per_day': self.max_writes_per_profile_per_day,
            'log_level': self.log_level,
            'problems': list(self.problems),
        }


def default_config_path(environ=None):
    env = os.environ if environ is None else environ
    if os.name == 'nt':
        base = env.get('APPDATA') or os.path.join(os.path.expanduser('~'), 'AppData', 'Roaming')
    else:
        base = env.get('XDG_CONFIG_HOME') or os.path.join(os.path.expanduser('~'), '.config')
    return os.path.join(base, 'workout-mcp', 'config.json')


def owner_only(st):
    """True when only the file's owner (this user) can read or write it. Not checked on Windows."""
    if os.name == 'nt':
        return True
    if hasattr(os, 'getuid') and st.st_uid != os.getuid():
        return False
    return (st.st_mode & 0o077) == 0


def is_loopback_host(host):
    if not host:
        return False
    if host.lower() == 'localhost':
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def normalize_url(url, allow_insecure_http=False):
    """Return the companion base URL without a trailing '/' or '/v1'; raise ValueError with a fix-it message."""
    if not isinstance(url, str) or not url.strip():
        raise ValueError('companion_url is empty')
    parts = urllib.parse.urlsplit(url.strip())
    if parts.scheme not in ('http', 'https'):
        raise ValueError('companion_url must start with http:// or https://')
    if not parts.hostname:
        raise ValueError('companion_url has no host name')
    if parts.username or parts.password:
        raise ValueError('companion_url must not contain a user name or password (use a token instead)')
    if parts.query or parts.fragment:
        raise ValueError('companion_url must not have a query string or fragment')
    try:
        parts.port
    except ValueError:
        raise ValueError('companion_url has an invalid port')
    if parts.scheme == 'http' and not is_loopback_host(parts.hostname) and not allow_insecure_http:
        raise ValueError('companion_url uses plain http to another computer, so the token would travel unencrypted; '
                         'use https, or set allow_insecure_http to true if you accept that')
    path = parts.path.rstrip('/')
    if path.endswith('/v1'):
        path = path[:-3]
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, path, '', ''))


def zone_problem(name):
    """None when `name` is a usable IANA time zone, else a message."""
    if ZoneInfo is None:
        return 'time zones are not available in this Python (zoneinfo missing)'
    try:
        ZoneInfo(name)
        return None
    except Exception:
        return 'time_zone %r is not a known IANA zone name (for example Europe/Paris or UTC)' % name[:64]


def _parse_bool(text):
    word = str(text).strip().lower()
    if word in TRUE_WORDS:
        return True
    if word in FALSE_WORDS:
        return False
    raise ValueError(text)


def _read_token_file(path, origin, problems):
    path = os.path.expanduser(path)
    name = os.path.basename(path) or path
    try:
        st = os.stat(path)
    except OSError:
        problems.append('token file %s (from %s) does not exist' % (name, origin))
        return None
    if not stat.S_ISREG(st.st_mode):
        problems.append('token file %s is not a regular file' % name)
        return None
    if not owner_only(st):
        problems.append('token file %s can be read by other users (mode %03o); run: chmod 600 on it'
                        % (name, st.st_mode & 0o777))
        return None
    if st.st_size > MAX_TOKEN_BYTES:
        problems.append('token file %s is too large to hold a token' % name)
        return None
    try:
        with open(path, 'r', encoding='utf-8') as handle:
            value = handle.read().strip()
    except (OSError, UnicodeDecodeError):
        problems.append('token file %s cannot be read as text' % name)
        return None
    if not TOKEN_TEXT.match(value):
        problems.append('token file %s does not hold a token (one line of printable characters, no spaces, '
                        'at least 8 long)' % name)
        return None
    return value


def _read_config_file(path, problems):
    name = os.path.basename(path) or path
    try:
        st = os.stat(path)
    except OSError:
        problems.append('config file %s does not exist' % name)
        return {}, None
    if not stat.S_ISREG(st.st_mode) or st.st_size > MAX_CONFIG_BYTES:
        problems.append('config file %s is not a small regular file' % name)
        return {}, None
    try:
        with open(path, 'r', encoding='utf-8') as handle:
            data = json.loads(handle.read())
    except (OSError, UnicodeDecodeError):
        problems.append('config file %s cannot be read as UTF-8 text' % name)
        return {}, None
    except ValueError as error:
        problems.append('config file %s is not valid JSON (%s)' % (name, str(error).split(':')[0]))
        return {}, None
    if not isinstance(data, dict):
        problems.append('config file %s must hold one JSON object' % name)
        return {}, None
    unknown = sorted(k for k in data if k not in SETTINGS)
    if unknown:
        problems.append('config file %s has unknown settings: %s' % (name, ', '.join(k[:40] for k in unknown)))
    clean = {}
    for key, value in data.items():
        if key not in SETTINGS or value is None:
            continue
        kinds, low, high = SETTINGS[key]
        ok = isinstance(value, kinds) and not (kinds is not bool and isinstance(value, bool))
        if ok and low is not None and not low <= value <= high:
            ok = False
        if not ok:
            want = {str: 'text', bool: 'true or false', int: 'a whole number'}.get(kinds, 'a number')
            limits = ' from %s to %s' % (low, high) if low is not None else ''
            problems.append('config setting %s must be %s%s' % (key, want, limits))
            continue
        clean[key] = value
    if clean.get('token') and not owner_only(st):
        problems.append('config file %s holds a token but other users can read it (mode %03o); run: chmod 600 on it'
                        % (name, st.st_mode & 0o777))
        clean.pop('token')
    return clean, st


def load_config(path=None, environ=None):
    """Resolve the settings from the config file and the environment. Never raises for bad input."""
    env = os.environ if environ is None else environ
    cfg = Config()
    problems = cfg.problems
    explicit = path or env.get(ENV_CONFIG)
    candidate = os.path.expanduser(explicit) if explicit else default_config_path(env)
    data = {}
    if explicit or os.path.exists(candidate):
        cfg.config_path = candidate
        data, _ = _read_config_file(candidate, problems)

    for key in ('companion_url', 'time_zone', 'default_profile', 'ca_file', 'log_level'):
        if key in data:
            setattr(cfg, key, data[key].strip())
    for key in ('read_only', 'require_known_idle', 'familiar_movements_only', 'expose_profile_labels',
                'allow_insecure_http'):
        if key in data:
            setattr(cfg, key, data[key])
    for key in ('timeout_s', 'write_timeout_s'):
        if key in data:
            setattr(cfg, key, float(data[key]))
    for key in ('max_calls_per_minute', 'max_writes_per_profile_per_day'):
        if key in data:
            setattr(cfg, key, int(data[key]))

    if env.get(ENV_URL, '').strip():
        cfg.companion_url = env[ENV_URL].strip()
    if env.get(ENV_PROFILE, '').strip():
        cfg.default_profile = env[ENV_PROFILE].strip()
    if env.get(ENV_TIME_ZONE, '').strip():
        cfg.time_zone = env[ENV_TIME_ZONE].strip()
    if env.get(ENV_LOG, '').strip():
        cfg.log_level = env[ENV_LOG].strip().lower()
    if ENV_READ_ONLY in env:
        try:
            cfg.read_only = _parse_bool(env[ENV_READ_ONLY])
        except ValueError:
            problems.append('%s must be 1/true/yes/on or 0/false/no/off' % ENV_READ_ONLY)
    if env.get(ENV_REQUIRE_KNOWN_IDLE, '').strip():
        try:
            cfg.require_known_idle = _parse_bool(env[ENV_REQUIRE_KNOWN_IDLE])
        except ValueError:
            problems.append('%s must be 1/true/yes/on or 0/false/no/off' % ENV_REQUIRE_KNOWN_IDLE)

    # The token: environment first, then a token file, then the (owner-only) config file.
    if env.get(ENV_TOKEN, '').strip():
        value = env[ENV_TOKEN].strip()
        if TOKEN_TEXT.match(value):
            cfg.token, cfg.token_source = value, 'environment'
        else:
            problems.append('%s does not look like a token (printable characters, no spaces, at least 8 long)'
                            % ENV_TOKEN)
    elif env.get(ENV_TOKEN_FILE, '').strip():
        cfg.token = _read_token_file(env[ENV_TOKEN_FILE].strip(), ENV_TOKEN_FILE, problems)
        cfg.token_source = 'token file' if cfg.token else None
    elif data.get('token_file'):
        cfg.token = _read_token_file(data['token_file'], 'token_file setting', problems)
        cfg.token_source = 'token file' if cfg.token else None
    elif data.get('token'):
        value = data['token'].strip()
        if TOKEN_TEXT.match(value):
            cfg.token, cfg.token_source = value, 'config file'
        else:
            problems.append('config setting token does not look like a token')

    if not cfg.companion_url:
        problems.append('no companion URL: set %s or companion_url in the config file' % ENV_URL)
    else:
        try:
            cfg.companion_url = normalize_url(cfg.companion_url, cfg.allow_insecure_http)
        except ValueError as error:
            problems.append(str(error))
            cfg.companion_url = None
    if cfg.time_zone:
        problem = zone_problem(cfg.time_zone)
        if problem:
            problems.append(problem)
            cfg.time_zone = None
    if cfg.default_profile and not PROFILE_KEY.match(cfg.default_profile):
        problems.append('default profile must be 1-64 letters, digits, "-" or "_"')
        cfg.default_profile = None
    if cfg.ca_file:
        cfg.ca_file = os.path.expanduser(cfg.ca_file)
        if not os.path.isfile(cfg.ca_file):
            problems.append('ca_file %s does not exist' % os.path.basename(cfg.ca_file))
            cfg.ca_file = None
    if cfg.log_level not in LOG_LEVELS:
        problems.append('log level must be one of: %s' % ', '.join(LOG_LEVELS))
        cfg.log_level = 'info'
    return cfg
