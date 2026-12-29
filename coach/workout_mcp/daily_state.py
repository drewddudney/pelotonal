"""The Daily Lift runner's own state: per-profile locks, the ledger, the JSONL run log and optional debug files.

Everything lives in one folder (settings `state_dir`), created owner-only (0700); every file is written owner-only
(0600).

- Locks: one lock file per profile, held with an exclusive non-blocking OS lock (fcntl on POSIX, msvcrt on Windows)
  for the whole run of that profile. A second run for the same profile stops at once. The OS drops the lock when a
  process dies, so a crash never leaves a stale lock behind.
- Ledger: one small JSON file per profile, {date: entry}, rewritten atomically (temporary file, fsync, rename).
  A date whose entry says created, unchanged or exists is finished; later runs that day stop at once.
- Run log: one JSON line per profile run (`runs.jsonl`), appended. It holds outcomes, timings, counts and token
  numbers only: no API keys, no prompts, no titles, names or ids (strings pass through log.mask()). Rotated at 1 MB.
- Debug files (only with --debug): the prompts and model answers of one run, for troubleshooting. They hold training
  data, so they are owner-only too, and only the newest few are kept. Keys and tokens never appear in them.
"""
import datetime as dt
import hashlib
import json
import os
import time

from .log import mask

try:
    import fcntl
except ImportError:  # pragma: no cover - Windows
    fcntl = None
try:
    import msvcrt
except ImportError:
    msvcrt = None

LEDGER_VERSION = 1
DONE = ('created', 'unchanged', 'exists')
KEEP_LEDGER_DAYS = 60
RUN_LOG_MAX_BYTES = 1024 * 1024
KEEP_DEBUG_FILES = 20


def ensure_dir(path):
    os.makedirs(path, mode=0o700, exist_ok=True)
    try:
        if os.name != 'nt' and (os.stat(path).st_mode & 0o077):
            os.chmod(path, 0o700)
    except OSError:
        pass
    return path


def ref_of(key):
    """A short stable reference for a profile key, used for file names."""
    return hashlib.sha256(('workout-mcp-daily:' + key).encode('utf-8')).hexdigest()[:16]


def write_private(path, data):
    """Write bytes atomically and owner-only: temporary file in the same folder, fsync, rename."""
    folder = os.path.dirname(path) or '.'
    temp = os.path.join(folder, '.%s.%d.%d.tmp' % (os.path.basename(path), os.getpid(), int(time.time() * 1e6)))
    fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(fd, 'wb') as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp, path)
    except BaseException:
        try:
            os.remove(temp)
        except OSError:
            pass
        raise


class Lock:
    """Exclusive, non-blocking lock on one file; released on release() or when the process ends."""

    def __init__(self, path):
        self.path = path
        self.handle = None

    def acquire(self):
        ensure_dir(os.path.dirname(self.path))
        fd = os.open(self.path, os.O_RDWR | os.O_CREAT, 0o600)
        handle = os.fdopen(fd, 'r+b')
        try:
            if fcntl is not None:
                fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            elif msvcrt is not None:  # pragma: no cover - Windows
                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError:
            handle.close()
            return False
        self.handle = handle
        return True

    def release(self):
        if self.handle is None:
            return
        try:
            if fcntl is not None:
                fcntl.flock(self.handle.fileno(), fcntl.LOCK_UN)
            elif msvcrt is not None:  # pragma: no cover - Windows
                self.handle.seek(0)
                msvcrt.locking(self.handle.fileno(), msvcrt.LK_UNLCK, 1)
        except OSError:
            pass
        self.handle.close()
        self.handle = None

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.release()


class Ledger:
    """What the runner did per date for one profile. Rewritten atomically; unreadable files are moved aside."""

    def __init__(self, folder, key, log=None):
        self.folder = ensure_dir(folder)
        self.key = key
        self.path = os.path.join(self.folder, ref_of(key) + '.json')
        self.log = log
        self.notes = []

    def _load(self):
        try:
            with open(self.path, 'rb') as handle:
                data = json.loads(handle.read().decode('utf-8'))
            if not isinstance(data, dict) or not isinstance(data.get('dates'), dict):
                raise ValueError('not a ledger')
            return data
        except FileNotFoundError:
            return {'version': LEDGER_VERSION, 'profile': self.key, 'dates': {}}
        except (OSError, ValueError, UnicodeDecodeError):
            aside = '%s.unreadable-%d' % (self.path, int(time.time()))
            try:
                os.replace(self.path, aside)
            except OSError:
                pass
            self.notes.append('the ledger file was unreadable and was moved aside; the companion is checked instead')
            if self.log:
                self.log.warn('ledger unreadable; moved aside')
            return {'version': LEDGER_VERSION, 'profile': self.key, 'dates': {}}

    def get(self, day):
        entry = self._load()['dates'].get(day)
        return dict(entry) if isinstance(entry, dict) else None

    def put(self, day, **fields):
        """Merge `fields` into the entry of `day` and write the ledger. Returns the new entry."""
        data = self._load()
        entry = data['dates'].get(day) if isinstance(data['dates'].get(day), dict) else {}
        entry.update({k: v for k, v in fields.items() if v is not None})
        entry['updatedAt'] = dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat()
        data['dates'][day] = entry
        cutoff = (dt.date.today() - dt.timedelta(days=KEEP_LEDGER_DAYS)).isoformat()
        data['dates'] = {d: e for d, e in sorted(data['dates'].items()) if d >= cutoff or d == day}
        data['version'] = LEDGER_VERSION
        data['profile'] = self.key
        write_private(self.path, (json.dumps(data, indent=1, sort_keys=True) + '\n').encode('utf-8'))
        return dict(entry)


def _masked(value):
    """A copy of a log record with every string passed through mask()."""
    if isinstance(value, str):
        return mask(value)
    if isinstance(value, dict):
        return {k: _masked(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [_masked(v) for v in value]
    return value


class RunLog:
    """Appends one masked JSON line per profile run to runs.jsonl (owner-only, rotated at 1 MB)."""

    def __init__(self, folder):
        self.folder = ensure_dir(folder)
        self.path = os.path.join(self.folder, 'runs.jsonl')

    def append(self, record):
        line = (json.dumps(_masked(record), sort_keys=True, separators=(',', ':'), ensure_ascii=True) + '\n')
        try:
            if os.path.getsize(self.path) > RUN_LOG_MAX_BYTES:
                os.replace(self.path, self.path + '.1')
        except OSError:
            pass
        fd = os.open(self.path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        try:
            os.write(fd, line.encode('ascii'))
        finally:
            os.close(fd)


def write_debug(folder, name, payload, secrets=()):
    """Write one debug file (only called with --debug). Secrets are replaced before anything is written."""
    folder = ensure_dir(folder)
    text = json.dumps(payload, indent=1, ensure_ascii=False, default=str)
    for secret in secrets:
        if secret:
            text = text.replace(secret, '[REDACTED]')
    path = os.path.join(folder, name)
    write_private(path, text.encode('utf-8'))
    files = sorted((os.path.join(folder, f) for f in os.listdir(folder) if f.endswith('.json')),
                   key=lambda p: os.stat(p).st_mtime)
    for old in files[:-KEEP_DEBUG_FILES]:
        try:
            os.remove(old)
        except OSError:
            pass
    return path
