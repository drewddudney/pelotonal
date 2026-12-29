"""HTTP client for the companion API (`/v1`). It is the only thing this server talks to.

- One base URL and an optional bearer token (from config.py). The token goes only in the Authorization header, only
  to that base URL: redirects are never followed and proxy environment variables are not used.
- Never sends an Origin header (the companion and its backend treat browser-style requests as foreign).
- Errors become CompanionError with a `kind` the tools turn into a message for the model:
    unreachable, auth, forbidden (403, or 421: the companion does not answer for this host name), not_found,
    not_available (route missing on this companion version: 404 "Unknown path", 405 or 501), conflict,
    precondition_failed (412), rate_limited, bad_request, server, bad_reply.
- Small in-process caches with time limits: /v1/me 60 s, the movement catalog 6 h, per-profile movement statistics
  2 min, /v1/status 20 s (the write tools read /v1/status fresh). Nothing is written to disk.
- Logs name route templates (for example /v1/profiles/{p}/activities), statuses and timings only.
"""
import http.client
import json
import socket
import ssl
import threading
import time
import urllib.parse

from . import __version__

MAX_REPLY_BYTES = 8 * 1024 * 1024


class CompanionError(Exception):
    def __init__(self, kind, message, status=None, details=None):
        super().__init__(message)
        self.kind = kind
        self.message = message
        self.status = status
        self.details = list(details or [])          # the companion's own list of problems, when it sends one


class Reply:
    def __init__(self, status, data, headers):
        self.status = status
        self.data = data
        self.headers = headers


def error_text(data):
    """The companion's own error message ({"error": "..."}), trimmed; None when absent."""
    if isinstance(data, dict):
        text = data.get('error') or data.get('message')
        if isinstance(text, str) and text.strip():
            text = ' '.join(text.split())
            return text if len(text) <= 300 else text[:297] + '...'
    return None


def error_details(data):
    """The companion's list of problems ({"errors": [...]}), trimmed; empty when absent."""
    items = data.get('errors') if isinstance(data, dict) else None
    out = []
    for item in items if isinstance(items, list) else []:
        if isinstance(item, str) and item.strip():
            text = ' '.join(item.split())
            out.append(text if len(text) <= 200 else text[:197] + '...')
    return out[:20]


def classify(status, data):
    """HTTP status (+ body) -> CompanionError kind."""
    text = (error_text(data) or '').lower()
    if status == 401:
        return 'auth'
    if status in (403, 421):
        return 'forbidden'
    if status == 404:
        missing = ('unknown path', 'unknown route', 'turned off')
        return 'not_available' if any(word in text for word in missing) else 'not_found'
    if status in (405, 501):
        return 'not_available'
    if status == 409:
        return 'conflict'
    if status == 412:
        return 'precondition_failed'
    if status == 429:
        return 'rate_limited'
    if 400 <= status < 500:
        return 'bad_request'
    if 300 <= status < 400:
        return 'bad_reply'
    return 'server'


class CompanionClient:
    def __init__(self, config, log):
        self.log = log
        self.token = config.token
        self.timeout = float(config.timeout_s)
        self.write_timeout = float(config.write_timeout_s)
        parts = urllib.parse.urlsplit(config.companion_url)
        self.scheme = parts.scheme
        self.host = parts.hostname
        self.port = parts.port
        self.prefix = parts.path.rstrip('/')
        self.ssl_context = None
        if self.scheme == 'https':
            self.ssl_context = ssl.create_default_context(cafile=config.ca_file) if config.ca_file \
                else ssl.create_default_context()
        self._cache = {}
        self._lock = threading.Lock()

    # ------------------------------------------------------------------------------------------ raw requests
    def _connection(self, timeout):
        if self.scheme == 'https':
            return http.client.HTTPSConnection(self.host, self.port, timeout=timeout, context=self.ssl_context)
        return http.client.HTTPConnection(self.host, self.port, timeout=timeout)

    def request(self, method, path, query=None, body=None, route=None, write=False, headers=None):
        """Send one request; return Reply for 2xx, raise CompanionError otherwise. `route` is the template for logs;
        `headers` adds request headers (for example If-None-Match)."""
        target = self.prefix + path
        if query:
            target += '?' + urllib.parse.urlencode(query)
        extra = {k: v for k, v in (headers or {}).items() if k.lower() not in ('authorization', 'host', 'origin')}
        headers = {
            'Accept': 'application/json',
            'User-Agent': 'workout-mcp/%s' % __version__,
            'Connection': 'close',
        }
        if self.token:
            headers['Authorization'] = 'Bearer ' + self.token
        headers.update(extra)
        payload = None
        if body is not None:
            payload = json.dumps(body, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode('utf-8')
            headers['Content-Type'] = 'application/json'
        started = time.monotonic()
        label = '%s %s' % (method, route or '(route)')
        conn = self._connection(self.write_timeout if write else self.timeout)
        try:
            conn.request(method, target, body=payload, headers=headers)
            response = conn.getresponse()
            raw = response.read(MAX_REPLY_BYTES + 1)
            status = response.status
            reply_headers = {k.lower(): v for k, v in response.getheaders()}
        except (socket.timeout, TimeoutError):
            self.log.warn('companion %s timed out after %.0f ms' % (label, (time.monotonic() - started) * 1000))
            raise CompanionError('unreachable', 'the companion API did not answer in time')
        except ssl.SSLError as error:
            self.log.warn('companion %s TLS problem: %s' % (label, type(error).__name__))
            raise CompanionError('unreachable', 'the TLS connection to the companion API failed (certificate?)')
        except (OSError, http.client.HTTPException) as error:
            self.log.warn('companion %s failed: %s' % (label, type(error).__name__))
            raise CompanionError('unreachable', 'the companion API is not answering')
        finally:
            conn.close()
        elapsed = (time.monotonic() - started) * 1000
        if len(raw) > MAX_REPLY_BYTES:
            self.log.warn('companion %s reply too large' % label)
            raise CompanionError('bad_reply', 'the companion API sent a reply that is too large', status)
        data = None
        if raw:
            try:
                data = json.loads(raw.decode('utf-8'))
            except (UnicodeDecodeError, ValueError, RecursionError):
                data = None
                if 200 <= status < 300:
                    self.log.warn('companion %s %d unreadable body' % (label, status))
                    raise CompanionError('bad_reply', 'the companion API sent something that is not JSON', status)
        self.log.info('companion %s %d %.0f ms' % (label, status, elapsed))
        if 200 <= status < 300:
            return Reply(status, data, reply_headers)
        kind = classify(status, data)
        message = error_text(data) or 'HTTP %d' % status
        if 300 <= status < 400:
            message = 'the companion API answered with a redirect, which is not followed (check companion_url)'
        raise CompanionError(kind, message, status, error_details(data))

    def get(self, path, query=None, route=None):
        return self.request('GET', path, query=query, route=route).data

    # ------------------------------------------------------------------------------------------ caches
    def _cached(self, key, ttl, loader, cache_not_available=True):
        now = time.monotonic()
        with self._lock:
            hit = self._cache.get(key)
            if hit and hit[0] > now:
                if isinstance(hit[1], CompanionError):
                    raise hit[1]
                return hit[1]
        try:
            value = loader()
        except CompanionError as error:
            if cache_not_available and error.kind == 'not_available':
                with self._lock:
                    self._cache[key] = (now + 60, error)
            raise
        with self._lock:
            self._cache[key] = (now + ttl, value)
        return value

    def forget(self, key):
        with self._lock:
            self._cache.pop(key, None)

    def health(self):
        return self.get('/v1/health', route='/v1/health')

    def me(self):
        return self._cached('me', 60, lambda: self.get('/v1/me', route='/v1/me'))

    def catalog(self):
        """{movementId: movement} from GET /v1/movements (kept 6 hours)."""
        def load():
            data = self.get('/v1/movements', route='/v1/movements')
            items = data.get('items') if isinstance(data, dict) else data
            out = {}
            for item in items or []:
                if isinstance(item, dict) and isinstance(item.get('id'), str):
                    out[item['id']] = item
            return out
        return self._cached('catalog', 6 * 3600, load)

    def daily_lift_settings(self, key, day=None):
        """GET /v1/profiles/{p}/daily-lift/settings[?date=] (companion 2.1 or newer), kept 60 seconds per profile and
        date. Older companions answer 404 "Unknown path" (CompanionError kind not_available)."""
        query = {'date': day} if day else None
        return self._cached(('daily-lift-settings', key, day), 60, lambda: self.get(
            '/v1/profiles/%s/daily-lift/settings' % key, query=query, route='/v1/profiles/{p}/daily-lift/settings'))

    def profile_movements(self, key):
        """{movementId: stat} from GET /v1/profiles/{p}/movements (kept 2 minutes)."""
        def load():
            data = self.get('/v1/profiles/%s/movements' % key, route='/v1/profiles/{p}/movements')
            items = data.get('items') if isinstance(data, dict) else data
            out = {}
            for item in items or []:
                if isinstance(item, dict) and isinstance(item.get('movementId'), str):
                    out[item['movementId']] = item
            return out
        return self._cached(('profile-movements', key), 120, load)

    def status(self, fresh=False):
        """GET /v1/status (companion v2) or None when this companion has no such route. Kept 20 seconds; fresh=True
        asks again (the write tools do, so a workout that just started is seen)."""
        if fresh:
            self.forget('status')
        try:
            return self._cached('status', 20, lambda: self.get('/v1/status', route='/v1/status'))
        except CompanionError as error:
            if error.kind == 'not_available':
                return None
            raise
