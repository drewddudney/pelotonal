"""A synthetic OpenAI-compatible model server for the runner tests. Scripted replies; nothing here is real.

FakeModel serves on 127.0.0.1 (a free port):
  GET  /v1/models                  {"object": "list", "data": [{"id": MODEL_ID}]}
  GET  /health                     {"status": "healthy"} (see `health_status`)
  POST /v1/models/{id}/load        {"status": "ok"}
  POST /v1/chat/completions        the next scripted step, else the default answer

Script steps are callables taking the request body and returning (status, body, headers, delay seconds); helpers:
text(), tool_calls(), good_plan(), plan_with(), status(), slow(). With an empty script, a request that carries `tools`
gets a short note (or, with `runaway` set, the same tool calls again and again) and any other request gets a good plan
built from the candidate ids in its response_format schema. `load_route = False` makes the load route answer 404.
Every request is recorded: path, whether an Authorization header came with it, and the JSON body.
"""
import json
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODEL_ID = 'synthetic-model-1'
SYNTHETIC_KEY = 'synthetic-model-key-' + 'k' * 12
LISTED = re.compile(r'^- ([A-Za-z0-9_-]+): ', re.M)


def candidate_ids(body):
    """The movementId enum from a plan request's response_format schema (every block shape of an anyOf, in order),
    else the ids the prompt lists."""
    try:
        schema = body['response_format']['json_schema']['schema']
        block = schema['properties']['blocks']['items']
        out = []
        for shape in block.get('anyOf') or [block]:
            for ident in shape['properties']['items']['items']['properties']['movementId']['enum']:
                if ident not in out:
                    out.append(ident)
        return out
    except (KeyError, TypeError):
        pass
    text = '\n'.join(m.get('content') or '' for m in body.get('messages') or [] if isinstance(m, dict))
    listed = text.split('Candidate movements', 1)[-1] if 'Candidate movements' in text else ''
    return LISTED.findall(listed)


def plan_for(ids, rounds=3, reps=10, rest=45, title='Synthetic plan', extra_item=None, blocks=3):
    """A plan using the first three candidate ids in pairs: blocks x rounds x 2 sets."""
    ids = (ids or ['missing-id']) * 3
    chosen = [(ids[0], ids[1]), (ids[2], ids[0]), (ids[1], ids[2])][:blocks]
    out = {'title': title, 'description': 'A balanced synthetic session.', 'blocks': []}
    for first, second in chosen:
        items = [{'movementId': first, 'reps': reps, 'restSec': rest},
                 {'movementId': second, 'reps': reps, 'restSec': rest}]
        if extra_item:
            items[0].update(extra_item)
        out['blocks'].append({'rounds': rounds, 'restSec': rest, 'items': items})
    return out


def _choice(message, finish='stop'):
    return {'index': 0, 'message': message, 'finish_reason': finish}


def completion(message, finish='stop', body=None):
    prompt = len(json.dumps((body or {}).get('messages', []))) // 4
    produced = len(json.dumps(message)) // 4
    return {'id': 'cmpl-synthetic', 'object': 'chat.completion', 'model': MODEL_ID,
            'choices': [_choice(message, finish)],
            'usage': {'prompt_tokens': prompt, 'completion_tokens': produced, 'total_tokens': prompt + produced}}


def text(content, finish='stop', headers=None):
    def step(body):
        return 200, completion({'role': 'assistant', 'content': content}, finish, body), headers or {}, 0
    return step


def tool_calls(calls):
    """calls: [(tool name, arguments dict or raw text)]"""
    def step(body):
        out = []
        for number, (name, arguments) in enumerate(calls):
            out.append({'id': 'call_%d' % number, 'type': 'function',
                        'function': {'name': name, 'arguments': arguments if isinstance(arguments, str)
                                     else json.dumps(arguments)}})
        return 200, completion({'role': 'assistant', 'content': '', 'tool_calls': out}, 'tool_calls', body), {}, 0
    return step


def good_plan(**kwargs):
    def step(body):
        plan = plan_for(candidate_ids(body), **kwargs)
        return 200, completion({'role': 'assistant', 'content': json.dumps(plan)}, 'stop', body), {}, 0
    return step


def block_shapes(body):
    """[(movement ids, fewest items, most items)] per block shape of a plan request's schema."""
    block = body['response_format']['json_schema']['schema']['properties']['blocks']['items']
    return [(list(shape['properties']['items']['items']['properties']['movementId']['enum']),
             shape['properties']['items']['minItems'], shape['properties']['items']['maxItems'])
            for shape in block.get('anyOf') or [block]]


def plan_from(blocks, title='Synthetic plan', description='A balanced synthetic session.'):
    """A scripted plan: blocks = [(ids, rounds, reps, rest)]."""
    def step(body):
        plan = {'title': title, 'description': description,
                'blocks': [{'rounds': rounds, 'restSec': rest,
                            'items': [{'movementId': m, 'reps': reps, 'restSec': rest} for m in ids]}
                           for ids, rounds, reps, rest in blocks]}
        return 200, completion({'role': 'assistant', 'content': json.dumps(plan)}, 'stop', body), {}, 0
    return step


def plan_with(change):
    """A good plan passed through change(plan, ids) first (to make it unsafe in a chosen way)."""
    def step(body):
        ids = candidate_ids(body)
        plan = change(plan_for(ids), ids)
        return 200, completion({'role': 'assistant', 'content': json.dumps(plan)}, 'stop', body), {}, 0
    return step


def status(code, payload=None, headers=None):
    def step(body):
        return code, payload if payload is not None else {'error': {'type': 'synthetic', 'message': 'scripted'}}, \
            headers or {}, 0
    return step


def slow(seconds, then=None):
    def step(body):
        code, payload, headers, _ = (then or good_plan())(body)
        return code, payload, headers, seconds
    return step


class FakeModel:
    def __init__(self, require_key=SYNTHETIC_KEY):
        self.require_key = require_key
        self.script = []
        self.health_status = 'healthy'
        self.health_text = None                 # plain text for /health instead of JSON
        self.models = [MODEL_ID]
        self.redirect_chat = False
        self.runaway = None
        self.load_route = True
        self.requests = []
        self.lock = threading.Lock()
        self.httpd = ThreadingHTTPServer(('127.0.0.1', 0), self._handler())
        self.httpd.daemon_threads = True
        self.port = self.httpd.server_address[1]
        self.url = 'http://127.0.0.1:%d' % self.port
        self.thread = threading.Thread(target=self.httpd.serve_forever, kwargs={'poll_interval': 0.05}, daemon=True)

    def start(self):
        self.thread.start()
        return self

    def close(self):
        self.httpd.shutdown()
        self.httpd.server_close()

    def chats(self):
        with self.lock:
            return [r['body'] for r in self.requests if r['path'] == '/v1/chat/completions']

    def default(self, body):
        if body.get('tools') and self.runaway:
            return tool_calls(self.runaway)(body)
        if body.get('tools'):
            return text('Focus on the movements that rested longest.')(body)
        return good_plan()(body)

    def route(self, method, path, body, auth):
        if path.startswith('/v1/') and self.require_key and auth != 'Bearer ' + self.require_key:
            return 401, {'error': {'type': 'auth', 'message': 'bad key'}}, {}, 0
        if method == 'GET' and path == '/health':
            if self.health_text is not None:
                return 200, self.health_text.encode('utf-8'), {}, 0
            return 200, {'status': self.health_status}, {}, 0
        if method == 'GET' and path == '/v1/models':
            return 200, {'object': 'list', 'data': [{'id': m, 'object': 'model'} for m in self.models]}, {}, 0
        if method == 'POST' and path.startswith('/v1/models/') and path.endswith('/load') and self.load_route:
            return 200, {'status': 'ok'}, {}, 0
        if method == 'POST' and path == '/v1/chat/completions':
            if self.redirect_chat:
                return 307, {'error': 'moved'}, {'Location': '/elsewhere/v1/chat/completions'}, 0
            with self.lock:
                step = self.script.pop(0) if self.script else None
            return (step or self.default)(body or {})
        return 404, {'detail': 'Not Found'}, {}, 0

    def _handler(self):
        fake = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = 'HTTP/1.1'

            def log_message(self, *args):
                pass

            def answer(self, method):
                length = int(self.headers.get('Content-Length') or 0)
                raw = self.rfile.read(length) if length else b''
                try:
                    body = json.loads(raw) if raw else None
                except ValueError:
                    body = None
                auth = self.headers.get('Authorization')
                with fake.lock:
                    fake.requests.append({'method': method, 'path': self.path, 'auth': auth is not None,
                                          'auth_ok': auth == 'Bearer %s' % fake.require_key, 'body': body})
                code, payload, headers, delay = fake.route(method, self.path, body, auth)
                if delay:
                    time.sleep(delay)
                plain = isinstance(payload, bytes)
                data = payload if plain else json.dumps(payload).encode('utf-8')
                try:
                    self.send_response(code)
                    for name, value in (headers or {}).items():
                        self.send_header(name, value)
                    self.send_header('Content-Type', 'text/plain' if plain else 'application/json')
                    self.send_header('Content-Length', str(len(data)))
                    self.send_header('Connection', 'close')
                    self.end_headers()
                    self.wfile.write(data)
                except (BrokenPipeError, ConnectionResetError):
                    pass

            def do_GET(self):
                self.answer('GET')

            def do_POST(self):
                self.answer('POST')

        return Handler
