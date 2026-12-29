"""Logging to stderr only, masked.

Nothing secret or personal may reach the log: tokens, Authorization values, JWT-like strings, e-mail addresses, ids
(UUIDs become ':id', long digit runs become ':serial') and any secret registered with add_secret() are masked.
Callers log tool names, route templates, statuses and timings, never titles, names or weights.
"""
import re
import sys
import threading
import time

LEVELS = {'quiet': 0, 'error': 0, 'info': 1, 'debug': 2}

_UUID = re.compile(r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
_BEARER = re.compile(r'(?i)(bearer\s+)[^\s,;"\']+')
_JWT = re.compile(r'eyJ[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*')
_EMAIL = re.compile(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}')
_SECRET_FIELD = re.compile(r'(?i)((?:token|secret|password|api[_-]?key)["\']?\s*[:=]\s*["\']?)[^\s"\',}]+')
_LONG_NUMBER = re.compile(r'(?<![\w.])\d{6,}(?![\w.])')


def mask(text):
    """Mask secrets, ids and contact details in one log line."""
    text = _BEARER.sub(r'\1[REDACTED]', text)
    text = _JWT.sub('[REDACTED]', text)
    text = _SECRET_FIELD.sub(r'\1[REDACTED]', text)
    text = _EMAIL.sub('[email]', text)
    text = _UUID.sub(':id', text)
    return _LONG_NUMBER.sub(':serial', text)


class Logger:
    def __init__(self, level='info', stream=None, name='workout-mcp'):
        self.level = LEVELS.get(str(level).lower(), 1)
        self.stream = stream if stream is not None else sys.stderr
        self.name = name
        self.lock = threading.Lock()
        self.secrets = []

    def add_secret(self, value):
        if isinstance(value, str) and len(value) >= 4 and value not in self.secrets:
            self.secrets.append(value)

    def scrub(self, message):
        """The message with registered secrets and the mask() patterns removed, on one line."""
        text = str(message)
        for secret in self.secrets:
            text = text.replace(secret, '[REDACTED]')
        return mask(text).replace('\r', ' ').replace('\n', ' ')

    def _emit(self, tag, message):
        text = self.scrub(message)
        line = '%s %s %s %s\n' % (time.strftime('%H:%M:%S'), self.name, tag, text)
        with self.lock:
            try:
                self.stream.write(line)
                self.stream.flush()
            except (OSError, ValueError):
                pass

    def error(self, message):
        self._emit('ERROR', message)

    def warn(self, message):
        if self.level >= 1:
            self._emit('WARN', message)

    def info(self, message):
        if self.level >= 1:
            self._emit('INFO', message)

    def debug(self, message):
        if self.level >= 2:
            self._emit('DEBUG', message)
