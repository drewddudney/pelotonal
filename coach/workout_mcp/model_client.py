"""OpenAI-compatible chat client for the Daily Lift runner (standard library, urllib).

- One base URL, for example http://127.0.0.1:1234/v1. Routes: POST {base}/chat/completions, GET {base}/models, and,
  when enabled, POST {base}/models/{model}/load (servers that load models on request) and a health URL.
- The API key goes only in the Authorization header and only to the base URL (never to the health URL). Proxy
  environment variables are ignored and redirects are never followed, so prompts, which hold training data, and the
  key cannot be sent anywhere else.
- No streaming. Replies larger than 8 MB are refused.
- Errors become ModelError with a kind: unreachable, timeout, auth, not_found, bad_request, rate_limited, busy,
  server, bad_reply. The model server's own error text is kept for --debug only; it may quote the prompt.
"""
import http.client
import json
import socket
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request

from . import __version__

MAX_REPLY_BYTES = 8 * 1024 * 1024
TRANSIENT = ('unreachable', 'timeout', 'rate_limited', 'busy', 'server')
HEALTHY_WORDS = ('ok', 'healthy', 'ready', 'up', 'running')


class ModelError(Exception):
    def __init__(self, kind, message, status=None, detail=None):
        super().__init__(message)
        self.kind = kind
        self.message = message
        self.status = status
        self.detail = detail          # the server's own words; --debug only


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None                   # urllib then raises HTTPError for the 3xx answer


class ChatReply:
    """One chat completion: text, tool calls, finish reason, token counts and timing."""

    def __init__(self):
        self.content = ''
        self.tool_calls = []          # [{'id', 'name', 'arguments' (JSON text)}]
        self.finish_reason = None
        self.prompt_tokens = 0
        self.completion_tokens = 0
        self.reasoning_chars = 0
        self.warning = False          # a Warning header: some servers send one when a response_format was not enforced
        self.elapsed_ms = 0.0


def _kind_for(status):
    if status in (401, 403):
        return 'auth'
    if status == 404:
        return 'not_found'
    if status == 408:
        return 'timeout'
    if status == 409:
        return 'busy'
    if status == 429:
        return 'rate_limited'
    if 300 <= status < 400:
        return 'bad_reply'
    if 400 <= status < 500:
        return 'bad_request'
    if status in (502, 503, 504):
        return 'busy'
    return 'server'


def _detail(data, raw):
    """The server's error words (OpenAI {"error": {...}}, FastAPI {"detail": ...} or text), trimmed."""
    if isinstance(data, dict):
        error = data.get('error')
        if isinstance(error, dict):
            parts = [str(error.get(k)) for k in ('type', 'code', 'message') if error.get(k)]
            return ' '.join(parts)[:300] or None
        for key in ('detail', 'error', 'message'):
            if isinstance(data.get(key), str):
                return data[key][:300]
    if raw:
        return raw[:300].decode('utf-8', 'replace')
    return None


def _number(value):
    return int(value) if isinstance(value, (int, float)) and not isinstance(value, bool) else 0


class ModelClient:
    def __init__(self, model_settings, api_key, log):
        self.cfg = model_settings
        self.base = model_settings.base_url.rstrip('/')
        self.api_key = api_key
        self.log = log
        handlers = [urllib.request.ProxyHandler({}), _NoRedirect()]
        if model_settings.ca_file:
            context = ssl.create_default_context(cafile=model_settings.ca_file)
            handlers.append(urllib.request.HTTPSHandler(context=context))
        self.opener = urllib.request.build_opener(*handlers)

    # ------------------------------------------------------------------------------------------ transport
    def _send(self, method, url, body=None, timeout=60.0, auth=True, label='request', lenient=False):
        """(status, parsed JSON or None, headers) for a 2xx answer; ModelError otherwise. With `lenient`, a 2xx answer
        that is not JSON (a plain-text health page) gives None instead of an error."""
        headers = {'Accept': 'application/json', 'User-Agent': 'workout-mcp-daily/%s' % __version__}
        data = None
        if body is not None:
            data = body if isinstance(body, bytes) else json.dumps(
                body, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode('utf-8')
            headers['Content-Type'] = 'application/json'
        if auth and self.api_key:
            headers['Authorization'] = 'Bearer ' + self.api_key
        request = urllib.request.Request(url, data=data, method=method, headers=headers)
        started = time.monotonic()
        try:
            with self.opener.open(request, timeout=timeout) as response:
                raw = response.read(MAX_REPLY_BYTES + 1)
                status = response.status
                reply_headers = {k.lower(): v for k, v in response.headers.items()}
        except urllib.error.HTTPError as error:
            try:
                raw = error.read(64 * 1024) or b''
            except (OSError, http.client.HTTPException):
                raw = b''
            finally:
                error.close()
            try:
                parsed = json.loads(raw.decode('utf-8')) if raw else None
            except (UnicodeDecodeError, ValueError, RecursionError):
                parsed = None
            kind = _kind_for(error.code)
            self.log.info('model %s HTTP %d (%s) after %.0f ms' % (label, error.code, kind,
                                                                  (time.monotonic() - started) * 1000))
            raise ModelError(kind, 'the model server answered HTTP %d' % error.code, error.code,
                             _detail(parsed, raw))
        except urllib.error.URLError as error:
            reason = error.reason
            if isinstance(reason, (socket.timeout, TimeoutError)):
                raise ModelError('timeout', 'the model server did not answer within %.0f s' % timeout)
            if isinstance(reason, ssl.SSLError):
                raise ModelError('unreachable', 'the TLS connection to the model server failed (certificate?)')
            raise ModelError('unreachable', 'the model server is not reachable (%s)' % type(reason).__name__)
        except (socket.timeout, TimeoutError):
            raise ModelError('timeout', 'the model server did not answer within %.0f s' % timeout)
        except (OSError, http.client.HTTPException) as error:
            raise ModelError('unreachable', 'the connection to the model server failed (%s)' % type(error).__name__)
        elapsed = (time.monotonic() - started) * 1000
        if len(raw) > MAX_REPLY_BYTES:
            raise ModelError('bad_reply', 'the model server sent a reply that is too large', status)
        parsed = None
        if raw:
            try:
                parsed = json.loads(raw.decode('utf-8'))
            except (UnicodeDecodeError, ValueError, RecursionError):
                if not lenient:
                    raise ModelError('bad_reply', 'the model server sent something that is not JSON', status)
        self.log.debug('model %s %d %.0f ms' % (label, status, elapsed))
        return status, parsed, reply_headers

    # ------------------------------------------------------------------------------------------ readiness
    def health(self):
        """GET the health URL (no key sent). Any 2xx answer is healthy unless its JSON `status` says otherwise
        (for example "loading"). ModelError when it is down or not healthy."""
        timeout = min(30.0, float(self.cfg.request_timeout_s))
        _status, data, _ = self._send('GET', self.cfg.health_url, timeout=timeout, auth=False, label='health',
                                      lenient=True)
        word = data.get('status') if isinstance(data, dict) else None
        if isinstance(word, str) and word.strip().lower() not in HEALTHY_WORDS:
            raise ModelError('busy', 'the model server reports status "%s"' % word.strip()[:20])
        return data

    def list_models(self):
        """Model ids from GET {base}/models, or None when the server has no such route."""
        timeout = min(60.0, float(self.cfg.request_timeout_s))
        try:
            _status, data, _ = self._send('GET', self.base + '/models', timeout=timeout, label='models')
        except ModelError as error:
            if error.status in (404, 405):
                return None
            raise
        items = data.get('data') if isinstance(data, dict) else data
        ids = []
        for item in items if isinstance(items, list) else []:
            if isinstance(item, dict) and isinstance(item.get('id'), str):
                ids.append(item['id'])
            elif isinstance(item, str):
                ids.append(item)
        return ids

    def load(self):
        """POST {base}/models/{model}/load and wait until the model is in memory. False when the server has no
        such route; ModelError when loading fails."""
        url = '%s/models/%s/load' % (self.base, urllib.parse.quote(self.cfg.model, safe=''))
        try:
            self._send('POST', url, body=b'', timeout=float(self.cfg.load_timeout_s), label='load')
        except ModelError as error:
            route_missing = error.status == 405 or (error.status == 404 and (error.detail or '').strip() in (
                'Not Found', '{"detail":"Not Found"}', ''))
            if route_missing:
                return False
            raise
        return True

    # ------------------------------------------------------------------------------------------ chat
    def chat(self, payload, timeout=None):
        """POST {base}/chat/completions with `payload` (model and extra_body added here) -> ChatReply."""
        body = dict(self.cfg.extra_body or {})
        body.update(payload)
        body['model'] = self.cfg.model
        body['stream'] = False
        started = time.monotonic()
        _status, data, headers = self._send('POST', self.base + '/chat/completions', body=body,
                                            timeout=float(timeout or self.cfg.request_timeout_s), label='chat')
        reply = ChatReply()
        reply.elapsed_ms = (time.monotonic() - started) * 1000
        reply.warning = bool(headers.get('warning'))
        choices = data.get('choices') if isinstance(data, dict) else None
        if not isinstance(choices, list) or not choices or not isinstance(choices[0], dict):
            raise ModelError('bad_reply', 'the model server sent no answer (no choices)')
        choice = choices[0]
        message = choice.get('message') if isinstance(choice.get('message'), dict) else {}
        content = message.get('content')
        if isinstance(content, list):          # content parts
            content = ''.join(part.get('text', '') for part in content
                              if isinstance(part, dict) and isinstance(part.get('text'), str))
        reply.content = content if isinstance(content, str) else ''
        reasoning = message.get('reasoning_content') or message.get('reasoning')
        reply.reasoning_chars = len(reasoning) if isinstance(reasoning, str) else 0
        for number, call in enumerate(message.get('tool_calls') or []):
            if not isinstance(call, dict):
                continue
            function = call.get('function') if isinstance(call.get('function'), dict) else {}
            arguments = function.get('arguments')
            if isinstance(arguments, dict):
                arguments = json.dumps(arguments)
            reply.tool_calls.append({'id': call.get('id') if isinstance(call.get('id'), str) and call['id']
                                     else 'call_%d' % number,
                                     'name': function.get('name') if isinstance(function.get('name'), str) else '',
                                     'arguments': arguments if isinstance(arguments, str) else ''})
        reply.finish_reason = choice.get('finish_reason') if isinstance(choice.get('finish_reason'), str) else None
        usage = data.get('usage') if isinstance(data.get('usage'), dict) else {}
        reply.prompt_tokens = _number(usage.get('prompt_tokens'))
        reply.completion_tokens = _number(usage.get('completion_tokens'))
        return reply


def client_for(model_settings, api_key, log):
    """The client for the model the settings name."""
    if model_settings.provider == 'anthropic':
        from .claude_client import ClaudeClient
        return ClaudeClient(model_settings, api_key, log)
    return ModelClient(model_settings, api_key, log)
