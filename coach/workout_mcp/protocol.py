"""The MCP protocol core, independent of the transport.

One process serves both protocol eras:
- modern (stateless): every request carries the protocol version and the client capabilities in params._meta.
  Methods: server/discover, tools/list, tools/call (and ping). Every result has resultType "complete" and names
  this server in _meta.
- legacy (handshake): initialize, notifications/initialized, ping, tools/list, tools/call. For protocol versions
  older than the one that introduced structured tool output, the tool list and results leave out the fields that
  version does not define.

Protocol problems become JSON-RPC errors. Tool problems (bad arguments, business rules, companion API failures)
become tool results with isError true, so the model can read them and correct itself.
"""
import collections
import json
import threading
import time

from . import SERVER_NAME, SERVER_TITLE, __version__
from .companion import CompanionClient, CompanionError
from .schema import coerce, validate
from .tools import INSTRUCTIONS, Cancelled, Context, ToolError, WriteBudget, build_tools, explain

MODERN_VERSIONS = ('2026-07-28',)
LEGACY_VERSIONS = ('2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05')
ALL_VERSIONS = MODERN_VERSIONS + LEGACY_VERSIONS
STRUCTURED_OUTPUT_SINCE = '2025-06-18'
ANNOTATIONS_SINCE = '2025-03-26'

META_VERSION = 'io.modelcontextprotocol/protocolVersion'
META_CAPABILITIES = 'io.modelcontextprotocol/clientCapabilities'
META_CLIENT = 'io.modelcontextprotocol/clientInfo'
META_SERVER = 'io.modelcontextprotocol/serverInfo'

PARSE_ERROR = -32700
INVALID_REQUEST = -32600
METHOD_NOT_FOUND = -32601
INVALID_PARAMS = -32602
INTERNAL_ERROR = -32603
UNSUPPORTED_VERSION = -32022

DISCOVER_TTL_MS = 3600000
TOOLS_TTL_MS = 300000
CAPABILITIES = {'tools': {'listChanged': False}}
TOOL_METHODS = ('tools/list', 'tools/call')


class ProtocolError(Exception):
    def __init__(self, code, message, data=None):
        super().__init__(message)
        self.code = code
        self.message = message
        self.data = data


def error_response(msg_id, code, message, data=None):
    error = {'code': code, 'message': message}
    if data is not None:
        error['data'] = data
    return {'jsonrpc': '2.0', 'id': msg_id, 'error': error}


def result_response(msg_id, result):
    return {'jsonrpc': '2.0', 'id': msg_id, 'result': result}


def valid_id(value):
    """MCP request ids are strings or integers (never null, never booleans)."""
    return isinstance(value, str) or (isinstance(value, int) and not isinstance(value, bool))


def tool_error(message):
    return {'content': [{'type': 'text', 'text': message}], 'isError': True}


def tool_view(definition, version):
    """A tool definition as a legacy protocol version defines it."""
    if version is None or version >= STRUCTURED_OUTPUT_SINCE:
        return definition
    out = {k: v for k, v in definition.items() if k not in ('outputSchema', 'title')}
    if version < ANNOTATIONS_SINCE:
        out.pop('annotations', None)
    return out


class Session:
    """Per-connection state. Only the legacy handshake uses it; modern requests are stateless."""

    def __init__(self):
        self.legacy_version = None
        self.initialized = False
        self.client_name = None


class RateLimiter:
    """At most `per_minute` tool calls in any 60-second window."""

    def __init__(self, per_minute):
        self.per_minute = per_minute
        self.stamps = collections.deque()
        self.lock = threading.Lock()

    def allow(self):
        now = time.monotonic()
        with self.lock:
            while self.stamps and now - self.stamps[0] >= 60:
                self.stamps.popleft()
            if len(self.stamps) >= self.per_minute:
                return False
            self.stamps.append(now)
            return True


class McpCore:
    def __init__(self, config, log, client=None):
        self.config = config
        self.log = log
        if client is None and config.companion_url and not config.problems:
            client = CompanionClient(config, log)
        self.client = client
        self.tools = build_tools(read_only=config.read_only)
        self.by_name = {tool.name: tool for tool in self.tools}
        self.limiter = RateLimiter(config.max_calls_per_minute)
        self.budget = WriteBudget(config.max_writes_per_profile_per_day)
        self.write_lock = threading.Lock()

    @staticmethod
    def server_info():
        return {'name': SERVER_NAME, 'title': SERVER_TITLE, 'version': __version__}

    # -------------------------------------------------------------------------------------------- entry point
    def handle(self, message, session, cancel=None):
        """One parsed JSON-RPC message -> a response object, or None (notifications, cancelled requests)."""
        if not isinstance(message, dict):
            return error_response(None, INVALID_REQUEST, 'Invalid Request: a message must be a JSON object')
        method = message.get('method')
        if method is None and ('result' in message or 'error' in message):
            return None                      # a reply to a server-to-client request; this server sends none
        has_id = 'id' in message
        msg_id = message.get('id')
        if has_id and not valid_id(msg_id):
            return error_response(None, INVALID_REQUEST, 'Invalid Request: id must be a string or an integer')
        if message.get('jsonrpc') != '2.0' or not isinstance(method, str):
            if not has_id:
                return None if message.get('jsonrpc') == '2.0' else error_response(
                    None, INVALID_REQUEST, 'Invalid Request: jsonrpc must be "2.0"')
            return error_response(msg_id, INVALID_REQUEST, 'Invalid Request: jsonrpc must be "2.0" and method a string')
        params = message.get('params')
        if not has_id:
            self.notification(method, params if isinstance(params, dict) else {}, session)
            return None
        if params is None:
            params = {}
        if not isinstance(params, dict):
            return error_response(msg_id, INVALID_PARAMS, 'Invalid params: params must be an object')
        try:
            result = self.dispatch(method, params, session, cancel)
        except ProtocolError as error:
            return error_response(msg_id, error.code, error.message, error.data)
        except Cancelled:
            return None
        except Exception as error:          # never leak details; log the type only
            self.log.error('internal error in %s: %s' % (method[:40], type(error).__name__))
            return error_response(msg_id, INTERNAL_ERROR, 'Internal error')
        if result is None:
            return None
        return result_response(msg_id, result)

    def notification(self, method, params, session):
        if method == 'notifications/initialized':
            session.initialized = True
        # notifications/cancelled is handled by the transport; other notifications need no action.

    def dispatch(self, method, params, session, cancel):
        if method == 'initialize':
            return self.initialize(params, session)
        meta = params.get('_meta')
        version = meta.get(META_VERSION) if isinstance(meta, dict) else None
        if version is None:
            return self.legacy(method, params, session, cancel)
        if not isinstance(version, str):
            raise ProtocolError(INVALID_PARAMS, 'Invalid params: %s must be a string' % META_VERSION)
        if version in MODERN_VERSIONS:
            return self.modern(method, params, meta, cancel)
        if version in LEGACY_VERSIONS:
            if session.legacy_version:
                return self.legacy(method, params, session, cancel)
            raise ProtocolError(INVALID_PARAMS, 'Protocol version %s starts with initialize; stateless requests use %s'
                                % (version, MODERN_VERSIONS[0]))
        raise ProtocolError(UNSUPPORTED_VERSION, 'Unsupported protocol version',
                            {'supported': list(ALL_VERSIONS), 'requested': version[:40]})

    # -------------------------------------------------------------------------------------------- modern era
    def modern(self, method, params, meta, cancel):
        if not isinstance(meta.get(META_CAPABILITIES), dict):
            raise ProtocolError(INVALID_PARAMS, 'Invalid params: params._meta must include %s (an object)'
                                % META_CAPABILITIES)
        if method == 'server/discover':
            result = {'supportedVersions': list(ALL_VERSIONS), 'capabilities': CAPABILITIES,
                      'instructions': INSTRUCTIONS, 'ttlMs': DISCOVER_TTL_MS, 'cacheScope': 'public'}
        elif method == 'tools/list':
            result = self.list_tools(params, None)
            result.update({'ttlMs': TOOLS_TTL_MS, 'cacheScope': 'private'})
        elif method == 'tools/call':
            result = self.call_tool(params, cancel, None)
            if result is None:
                return None
        elif method == 'ping':
            result = {}
        else:
            raise ProtocolError(METHOD_NOT_FOUND, 'Method not found: %s' % method[:60])
        result['resultType'] = 'complete'
        result['_meta'] = {META_SERVER: {'name': SERVER_NAME, 'version': __version__}}
        return result

    # -------------------------------------------------------------------------------------------- legacy era
    def initialize(self, params, session):
        requested = params.get('protocolVersion')
        if not isinstance(requested, str):
            raise ProtocolError(INVALID_PARAMS, 'Invalid params: initialize needs protocolVersion (a string)')
        version = requested if requested in LEGACY_VERSIONS else LEGACY_VERSIONS[0]
        info = params.get('clientInfo')
        name = info.get('name') if isinstance(info, dict) else None
        session.legacy_version = version
        session.initialized = False
        session.client_name = name[:60] if isinstance(name, str) else None
        self.log.info('initialize: protocol %s, client %s' % (version, session.client_name or '(unnamed)'))
        return {'protocolVersion': version, 'capabilities': CAPABILITIES, 'serverInfo': self.server_info(),
                'instructions': INSTRUCTIONS}

    def legacy(self, method, params, session, cancel):
        if method == 'ping':
            return {}
        if method not in TOOL_METHODS:
            raise ProtocolError(METHOD_NOT_FOUND, 'Method not found: %s' % method[:60])
        if session.legacy_version is None:
            raise ProtocolError(INVALID_PARAMS, 'Invalid params: no protocol version. Send initialize first, or put '
                                                '%s and %s in params._meta' % (META_VERSION, META_CAPABILITIES))
        if method == 'tools/list':
            return self.list_tools(params, session.legacy_version)
        return self.call_tool(params, cancel, session.legacy_version)

    # -------------------------------------------------------------------------------------------- tools
    def list_tools(self, params, version):
        if params.get('cursor') is not None:
            raise ProtocolError(INVALID_PARAMS, 'Invalid cursor: every tool is listed in one page')
        return {'tools': [tool_view(tool.definition(), version) for tool in self.tools]}

    def call_tool(self, params, cancel, version):
        name = params.get('name')
        if not isinstance(name, str):
            raise ProtocolError(INVALID_PARAMS, 'Invalid params: tools/call needs name (a string)')
        tool = self.by_name.get(name)
        if tool is None:
            raise ProtocolError(INVALID_PARAMS, 'Unknown tool: %s' % name[:60])
        args = params.get('arguments')
        if args is None:
            args = {}
        if not isinstance(args, dict):
            raise ProtocolError(INVALID_PARAMS, 'Invalid params: tools/call arguments must be an object')
        started = time.monotonic()
        result = self.run_tool(tool, args, cancel)
        elapsed = (time.monotonic() - started) * 1000
        if result is None or (cancel is not None and cancel.is_set()):
            self.log.info('tool %s cancelled after %.0f ms' % (name, elapsed))
            return None
        self.log.info('tool %s %s %.0f ms' % (name, 'error' if result['isError'] else 'ok', elapsed))
        if version is not None and version < STRUCTURED_OUTPUT_SINCE:
            result.pop('structuredContent', None)
        return result

    def run_tool(self, tool, args, cancel):
        if self.config.problems:
            return tool_error('This MCP server is not set up correctly, so it cannot reach the training data yet: '
                              '%s.' % '; '.join(self.config.problems))
        if self.client is None:
            return tool_error('This MCP server has no companion API connection configured.')
        if not self.limiter.allow():
            return tool_error('Too many tool calls in the last minute (limit %d); wait a moment and try again.'
                              % self.config.max_calls_per_minute)
        args = coerce(args, tool.input_schema)
        problems = validate(args, tool.input_schema, shallow=tool.deep_args)
        if problems:
            allowed = ', '.join(sorted(tool.input_schema.get('properties') or {})) or 'none'
            return tool_error('Invalid arguments for %s: %s. Allowed arguments: %s.'
                              % (tool.name, '; '.join(problems), allowed))
        ctx = Context(self.config, self.client, self.log, self.budget, self.write_lock, cancel)
        try:
            output = tool.handler(ctx, args)
        except Cancelled:
            return None
        except ToolError as error:
            return tool_error(error.message)
        except CompanionError as error:
            return tool_error(explain(error))
        problems = validate(output, tool.output_schema, limit=5)
        if problems:
            self.log.error('tool %s output outside its schema at: %s'
                           % (tool.name, ', '.join(p.split(' ')[0] for p in problems)))
            return tool_error('This tool produced an unexpected result and withheld it (see the server log).')
        text = json.dumps(output, ensure_ascii=False, separators=(',', ':'), allow_nan=False)
        return {'content': [{'type': 'text', 'text': text}], 'structuredContent': output, 'isError': False}
