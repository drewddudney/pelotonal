"""A small MCP client over stdio, for the Daily Lift runner.

It starts the server as a child process (by default `python3 -m workout_mcp --stdio` from this package), then:
- protocol "modern": every request carries the current protocol version and client capabilities in params._meta,
  starting with server/discover;
- protocol "legacy": the initialize / notifications/initialized handshake;
- protocol "auto" (default): modern first, legacy when the server does not know server/discover.
Then tools/list and tools/call. Replies are matched by id; a call that takes longer than its timeout is cancelled
(notifications/cancelled) and reported as a timeout. The server's stderr is kept in memory only (the last lines, for
--debug) and is never written anywhere by this module.
"""
import collections
import json
import os
import subprocess
import sys
import threading
import time

from . import SERVER_NAME, __version__

MODERN_VERSION = '2026-07-28'
LEGACY_VERSION = '2025-11-25'
META_VERSION = 'io.modelcontextprotocol/protocolVersion'
META_CAPABILITIES = 'io.modelcontextprotocol/clientCapabilities'
META_CLIENT = 'io.modelcontextprotocol/clientInfo'
CLIENT_INFO = {'name': SERVER_NAME + '-daily', 'version': __version__}
MAX_LINE_BYTES = 8 * 1024 * 1024
PACKAGE_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class McpError(Exception):
    """kind: start (the server could not be started), closed (it exited), timeout, rpc (a JSON-RPC error)."""

    def __init__(self, kind, message, code=None):
        super().__init__(message)
        self.kind = kind
        self.message = message
        self.code = code


class ToolResult:
    def __init__(self, is_error, structured, text, elapsed_ms):
        self.is_error = is_error
        self.structured = structured
        self.text = text
        self.elapsed_ms = elapsed_ms


def default_command(config_path=None):
    command = [sys.executable, '-B', '-m', 'workout_mcp', '--stdio']
    if config_path:
        command += ['--config', config_path]
    return command


def child_environment(extra=None, add_package_path=True):
    env = dict(os.environ)
    env.update(extra or {})
    env.setdefault('PYTHONDONTWRITEBYTECODE', '1')
    env.setdefault('PYTHONIOENCODING', 'utf-8')
    if add_package_path:
        paths = [p for p in env.get('PYTHONPATH', '').split(os.pathsep) if p]
        if PACKAGE_ROOT not in paths:
            env['PYTHONPATH'] = os.pathsep.join([PACKAGE_ROOT] + paths)
    return env


class McpClient:
    def __init__(self, command, env, log, cwd=None, protocol='auto', start_timeout=30.0, call_timeout=120.0):
        self.command = list(command)
        self.env = env
        self.cwd = cwd
        self.log = log
        self.protocol = protocol
        self.start_timeout = float(start_timeout)
        self.call_timeout = float(call_timeout)
        self.proc = None
        self.era = None
        self.tools = []
        self.stderr_tail = collections.deque(maxlen=200)
        self._next_id = 0
        self._lock = threading.Lock()
        self._write_lock = threading.Lock()
        self._waiting = {}
        self._closed = threading.Event()
        self._threads = []

    # ------------------------------------------------------------------------------------------ process
    def start(self):
        try:
            self.proc = subprocess.Popen(self.command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.PIPE, env=self.env, cwd=self.cwd, close_fds=True)
        except OSError as error:
            raise McpError('start', 'the MCP server could not be started (%s)' % type(error).__name__)
        for target in (self._read_stdout, self._read_stderr):
            thread = threading.Thread(target=target, name='mcp-client-io', daemon=True)
            thread.start()
            self._threads.append(thread)
        try:
            self._handshake()
            listed = self.request('tools/list', {}, timeout=self.start_timeout)
        except McpError:
            self.close()
            raise
        self.tools = [t for t in (listed.get('tools') if isinstance(listed, dict) else None) or []
                      if isinstance(t, dict) and isinstance(t.get('name'), str)]
        return self

    def _handshake(self):
        if self.protocol in ('auto', 'modern'):
            try:
                self.request('server/discover', {}, timeout=self.start_timeout, era='modern')
                self.era = 'modern'
                return
            except McpError as error:
                if self.protocol == 'modern' or error.kind != 'rpc':
                    raise
        result = self.request('initialize', {'protocolVersion': LEGACY_VERSION, 'capabilities': {},
                                             'clientInfo': CLIENT_INFO}, timeout=self.start_timeout, era='plain')
        if not isinstance(result, dict) or not isinstance(result.get('protocolVersion'), str):
            raise McpError('start', 'the MCP server answered initialize without a protocol version')
        self.notify('notifications/initialized', {})
        self.era = 'legacy'

    def _read_stdout(self):
        stream = self.proc.stdout
        try:
            while True:
                line = stream.readline(MAX_LINE_BYTES)
                if not line:
                    break
                try:
                    message = json.loads(line.decode('utf-8'))
                except (UnicodeDecodeError, ValueError, RecursionError):
                    self.log.warn('the MCP server wrote a line that is not JSON')
                    continue
                for item in message if isinstance(message, list) else [message]:
                    if isinstance(item, dict) and 'id' in item and ('result' in item or 'error' in item):
                        with self._lock:
                            slot = self._waiting.get(item['id'])
                        if slot is not None:
                            slot['reply'] = item
                            slot['event'].set()
        except (OSError, ValueError):
            pass
        finally:
            self._closed.set()
            with self._lock:
                slots = list(self._waiting.values())
            for slot in slots:
                slot['event'].set()

    def _read_stderr(self):
        try:
            for line in self.proc.stderr:
                self.stderr_tail.append(line.decode('utf-8', 'replace').rstrip()[:400])
        except (OSError, ValueError):
            pass

    def close(self, timeout=10.0):
        if self.proc is None:
            return None
        proc, self.proc = self.proc, None
        try:
            proc.stdin.close()
        except (OSError, ValueError):
            pass
        try:
            code = proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            proc.terminate()
            try:
                code = proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                code = proc.wait(timeout=5)
        for thread in self._threads:
            thread.join(timeout=2)
        for stream in (proc.stdout, proc.stderr):
            try:
                stream.close()
            except (OSError, ValueError):
                pass
        return code

    # ------------------------------------------------------------------------------------------ messages
    def _meta(self):
        return {META_VERSION: MODERN_VERSION, META_CAPABILITIES: {}, META_CLIENT: CLIENT_INFO}

    def _write(self, message):
        data = (json.dumps(message, ensure_ascii=True, separators=(',', ':')) + '\n').encode('ascii')
        with self._write_lock:
            if self.proc is None or self._closed.is_set():
                raise McpError('closed', 'the MCP server is not running')
            try:
                self.proc.stdin.write(data)
                self.proc.stdin.flush()
            except (OSError, ValueError):
                raise McpError('closed', 'the MCP server stopped reading')

    def notify(self, method, params):
        self._write({'jsonrpc': '2.0', 'method': method, 'params': params})

    def request(self, method, params, timeout=None, era=None):
        """Send one request and wait for its reply. Returns the result; McpError otherwise."""
        era = era or self.era
        params = dict(params or {})
        if era == 'modern':
            params['_meta'] = self._meta()
        with self._lock:
            self._next_id += 1
            msg_id = self._next_id
            slot = {'event': threading.Event(), 'reply': None}
            self._waiting[msg_id] = slot
        try:
            self._write({'jsonrpc': '2.0', 'id': msg_id, 'method': method, 'params': params})
            if not slot['event'].wait(self.call_timeout if timeout is None else timeout):
                try:
                    self.notify('notifications/cancelled', {'requestId': msg_id, 'reason': 'timed out'})
                except McpError:
                    pass
                raise McpError('timeout', 'the MCP server did not answer %s in time' % method)
        finally:
            with self._lock:
                self._waiting.pop(msg_id, None)
        reply = slot['reply']
        if reply is None:
            raise McpError('closed', 'the MCP server exited')
        if 'error' in reply:
            error = reply['error'] if isinstance(reply['error'], dict) else {}
            raise McpError('rpc', str(error.get('message') or 'error')[:200], error.get('code'))
        return reply.get('result')

    def call_tool(self, name, arguments, timeout=None):
        started = time.monotonic()
        result = self.request('tools/call', {'name': name, 'arguments': arguments}, timeout=timeout)
        elapsed = (time.monotonic() - started) * 1000
        if not isinstance(result, dict):
            raise McpError('rpc', 'the MCP server sent a tool result that is not an object')
        texts = [c.get('text') for c in result.get('content') or [] if isinstance(c, dict) and c.get('type') == 'text']
        text = '\n'.join(t for t in texts if isinstance(t, str))
        structured = result.get('structuredContent')
        if structured is None and not result.get('isError') and text:
            try:
                structured = json.loads(text)
            except (ValueError, RecursionError):
                structured = None
        return ToolResult(result.get('isError') is True, structured if isinstance(structured, dict) else None,
                          text, elapsed)

    def tool(self, name):
        return next((t for t in self.tools if t.get('name') == name), None)
