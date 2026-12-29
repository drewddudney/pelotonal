"""stdio transport: newline-delimited JSON-RPC messages on stdin and stdout.

- stdout carries MCP messages only, one per line, ASCII-encoded JSON without embedded newlines. Everything else
  (logs, stray prints) goes to stderr; __main__ points sys.stdout at stderr before anything else runs.
- Control messages (initialize, ping, tools/list, notifications) are answered in arrival order on the reading
  thread. Only tools/call requests run on a small pool of worker threads, so a slow companion API cannot hold up a
  ping or a cancellation.
- notifications/cancelled stops a running tool call where it can, and no response is sent for it.
- End of input (the client closed stdin) lets running tool calls finish for a few seconds, then the process exits.
- A line nested deeper than MAX_DEPTH (or past the JSON parser's recursion limit) is a parse error, not a crash.
"""
import json
import queue
import threading
import time

from .protocol import INTERNAL_ERROR, INVALID_REQUEST, PARSE_ERROR, Session, error_response, valid_id

MAX_LINE_BYTES = 1024 * 1024
MAX_BATCH = 100
MAX_DEPTH = 64          # tool arguments nest about 6 deep; far deeper input is refused before anything looks at it
WORKERS = 4
DRAIN_SECONDS = 5.0


def nests_deeper_than(value, limit):
    """True when objects/arrays nest more than `limit` levels (checked without recursion)."""
    stack = [(value, 1)] if isinstance(value, (dict, list)) else []
    while stack:
        item, depth = stack.pop()
        if depth > limit:
            return True
        children = item.values() if isinstance(item, dict) else item
        stack.extend((child, depth + 1) for child in children if isinstance(child, (dict, list)))
    return False


class StdioServer:
    def __init__(self, core, log, reader, writer, workers=WORKERS):
        self.core = core
        self.log = log
        self.reader = reader
        self.writer = writer
        self.session = Session()
        self.write_lock = threading.Lock()
        self.closed = False
        self.jobs = queue.Queue()
        self.lock = threading.Lock()
        self.idle = threading.Condition(self.lock)
        self.inflight = {}
        self.pending = 0
        for number in range(workers):
            threading.Thread(target=self.work, name='mcp-worker-%d' % number, daemon=True).start()

    # ------------------------------------------------------------------------------------------ output
    def send(self, payload):
        try:
            line = json.dumps(payload, ensure_ascii=True, separators=(',', ':'), allow_nan=False)
        except (TypeError, ValueError, RecursionError):
            msg_id = payload.get('id') if isinstance(payload, dict) else None
            self.log.error('a response could not be encoded as JSON')
            line = json.dumps(error_response(msg_id, INTERNAL_ERROR, 'Internal error'), separators=(',', ':'))
        data = (line + '\n').encode('ascii')
        with self.write_lock:
            if self.closed:
                return False
            try:
                self.writer.write(data)
                self.writer.flush()
            except (OSError, ValueError):
                self.closed = True
                self.log.warn('stdout closed; stopping')
                return False
        return True

    # ------------------------------------------------------------------------------------------ input
    def next_line(self):
        """('line', bytes), ('too_long', None) or ('eof', None)."""
        line = self.reader.readline(MAX_LINE_BYTES + 1)
        if not line:
            return 'eof', None
        if len(line) > MAX_LINE_BYTES and not line.endswith(b'\n'):
            while True:                     # skip the rest of the over-long line
                rest = self.reader.readline(65536)
                if not rest or rest.endswith(b'\n'):
                    break
            return 'too_long', None
        return 'line', line

    def run(self):
        """Serve until stdin closes. Returns the process exit code."""
        self.log.info('serving MCP on stdio')
        try:
            while not self.closed:
                kind, raw = self.next_line()
                if kind == 'eof':
                    break
                if kind == 'too_long':
                    self.send(error_response(None, INVALID_REQUEST, 'Invalid Request: a message may be at most %d '
                                                                    'bytes' % MAX_LINE_BYTES))
                    continue
                self.dispatch_line(raw)
        except KeyboardInterrupt:
            pass
        self.drain(DRAIN_SECONDS)
        self.log.info('input closed; exiting')
        return 0

    def dispatch_line(self, raw):
        text = raw.strip()
        if not text:
            return
        try:
            message = json.loads(text.decode('utf-8'))
        except (UnicodeDecodeError, ValueError, RecursionError):
            self.send(error_response(None, PARSE_ERROR, 'Parse error'))
            return
        if nests_deeper_than(message, MAX_DEPTH):
            self.send(error_response(None, PARSE_ERROR, 'Parse error: nested more than %d levels' % MAX_DEPTH))
            return
        if isinstance(message, list):
            self.batch(message)
            return
        if isinstance(message, dict):
            method = message.get('method')
            if method == 'notifications/cancelled' and 'id' not in message:
                self.cancel(message.get('params'))
                return
            if method == 'tools/call' and valid_id(message.get('id')) and message.get('jsonrpc') == '2.0':
                self.submit(message)
                return
        response = self.core.handle(message, self.session)
        if response is not None:
            self.send(response)

    def batch(self, messages):
        if not messages:
            self.send(error_response(None, INVALID_REQUEST, 'Invalid Request: empty batch'))
            return
        if len(messages) > MAX_BATCH:
            self.send(error_response(None, INVALID_REQUEST, 'Invalid Request: at most %d messages per batch'
                                     % MAX_BATCH))
            return
        replies = []
        for message in messages:
            if isinstance(message, dict) and message.get('method') == 'notifications/cancelled' \
                    and 'id' not in message:
                self.cancel(message.get('params'))
                continue
            response = self.core.handle(message, self.session)
            if response is not None:
                replies.append(response)
        if replies:
            self.send(replies)

    # ------------------------------------------------------------------------------------------ tool calls
    @staticmethod
    def key(msg_id):
        return type(msg_id).__name__, msg_id

    def submit(self, message):
        key = self.key(message['id'])
        event = threading.Event()
        with self.lock:
            duplicate = key in self.inflight
            if not duplicate:
                self.inflight[key] = event
                self.pending += 1
        if duplicate:
            self.send(error_response(message['id'], INVALID_REQUEST, 'Invalid Request: this id is already in use by '
                                                                     'a running request'))
            return
        self.jobs.put((message, key, event))

    def work(self):
        while True:
            message, key, event = self.jobs.get()
            try:
                response = self.core.handle(message, self.session, cancel=event)
            except Exception as error:      # handle() catches its own errors; this is a last guard
                self.log.error('worker failure: %s' % type(error).__name__)
                response = error_response(message.get('id'), INTERNAL_ERROR, 'Internal error')
            with self.lock:
                self.inflight.pop(key, None)
            if response is not None and not event.is_set():
                self.send(response)
            with self.lock:
                self.pending -= 1
                self.idle.notify_all()

    def cancel(self, params):
        if not isinstance(params, dict) or not valid_id(params.get('requestId')):
            return
        with self.lock:
            event = self.inflight.get(self.key(params['requestId']))
        if event is not None:
            event.set()
            self.log.info('a running tool call was cancelled by the client')

    def drain(self, seconds):
        deadline = time.monotonic() + seconds
        with self.lock:
            while self.pending and time.monotonic() < deadline:
                self.idle.wait(max(0.01, deadline - time.monotonic()))
