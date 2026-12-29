"""Claude as the model (claude_client.py): the real library against a stand-in for the API. Skipped without the library."""
import importlib.util
import json
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from tests import support  # noqa: F401  (puts the package on sys.path)
from workout_mcp.claude_client import THINKING_TOKENS, ClaudeClient, plain_schema
from workout_mcp.daily_config import MODEL_SPEC, Section, defaults
from workout_mcp.log import Logger
from workout_mcp.model_client import ModelError

SCHEMA = {'type': 'object', 'additionalProperties': False, 'required': ['line', 'title'],
          'properties': {'line': {'type': 'string', 'minLength': 1, 'maxLength': 90}, 'title': {'type': 'string'},
                         'tips': {'type': 'array', 'maxItems': 2, 'items': {'type': 'string', 'maxLength': 9}}}}


class PlainSchema(unittest.TestCase):
    def test_limits_go_and_names_stay(self):
        self.assertEqual(plain_schema(SCHEMA), {
            'type': 'object', 'additionalProperties': False, 'required': ['line', 'title'],
            'properties': {'line': {'type': 'string'}, 'title': {'type': 'string'},
                           'tips': {'type': 'array', 'items': {'type': 'string'}}}})


@unittest.skipUnless(importlib.util.find_spec('anthropic'), "Anthropic's Python library is not installed")
class ClaudeTests(unittest.TestCase):
    def setUp(self):
        test, self.asked, self.answers = self, [], []

        class Api(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                self.give(200, {'id': 'claude-opus-5-6', 'type': 'model', 'display_name': 'x', 'created_at': '2026-01-01T00:00:00Z'})

            def do_POST(self):
                test.asked.append((json.loads(self.rfile.read(int(self.headers['Content-Length']))), dict(self.headers)))
                self.give(*test.answers.pop(0))

            def give(self, status, data):
                raw = json.dumps(data).encode()
                self.send_response(status)
                self.send_header('Content-Type', 'application/json')
                self.send_header('Content-Length', str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)
        server = ThreadingHTTPServer(('127.0.0.1', 0), Api)
        threading.Thread(target=server.serve_forever, kwargs={'poll_interval': 0.02}, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        cfg = dict(defaults(MODEL_SPEC), provider='anthropic', model='claude-opus-5-6',
                   base_url='http://127.0.0.1:%d' % server.server_address[1])
        self.client = ClaudeClient(Section(cfg), 'a-synthetic-key', Logger('error'))

    def answer(self, *content, stop='end_turn', status=200):
        self.answers.append((status, {'id': 'msg_1', 'type': 'message', 'role': 'assistant', 'model': 'claude-opus-5-6',
                                      'content': list(content), 'stop_reason': stop, 'stop_sequence': None,
                                      'usage': {'input_tokens': 10, 'output_tokens': 5}}))

    def test_an_answer_in_a_schema(self):
        self.answer({'type': 'thinking', 'thinking': '', 'signature': 's'}, {'type': 'text', 'text': '{"line": "Hi"}'})
        reply = self.client.chat({'messages': [{'role': 'system', 'content': 'Be kind.'}, {'role': 'user', 'content': 'Hello'}],
                                  'max_tokens': 500, 'temperature': 0.3,
                                  'response_format': {'type': 'json_schema', 'json_schema': {'name': 'x', 'schema': SCHEMA}}})
        self.assertEqual((reply.content, reply.finish_reason, reply.prompt_tokens), ('{"line": "Hi"}', 'stop', 10))
        body, _ = self.asked[0]
        self.assertEqual(body['system'], 'Be kind.')
        self.assertEqual(body['messages'], [{'role': 'user', 'content': 'Hello'}])
        self.assertEqual(body['max_tokens'], 500 + THINKING_TOKENS)
        self.assertEqual(body['output_config']['format']['schema'], plain_schema(SCHEMA))
        self.assertNotIn('temperature', body)                                   # the API takes none
        self.assertEqual(self.client.list_models(), ['claude-opus-5-6'])

    def test_tools_and_the_answer_they_came_in(self):
        said = [{'type': 'thinking', 'thinking': '', 'signature': 's'},
                {'type': 'tool_use', 'id': 't1', 'name': 'look', 'input': {'days': 7}},
                {'type': 'tool_use', 'id': 't2', 'name': 'look', 'input': {}}]
        self.answer(*said, stop='tool_use')
        tools = [{'type': 'function', 'function': {'name': 'look', 'description': 'Looks', 'parameters': {'type': 'object'}}}]
        messages = [{'role': 'user', 'content': 'Go'}]
        reply = self.client.chat({'messages': messages, 'max_tokens': 300, 'tools': tools, 'tool_choice': 'auto'})
        self.assertEqual([(c['id'], json.loads(c['arguments'])) for c in reply.tool_calls], [('t1', {'days': 7}), ('t2', {})])
        messages += [{'role': 'assistant', 'content': '', 'tool_calls': [
            {'id': c['id'], 'type': 'function', 'function': {'name': c['name'], 'arguments': c['arguments']}} for c in reply.tool_calls]},
            {'role': 'tool', 'tool_call_id': 't1', 'content': 'one'}, {'role': 'tool', 'tool_call_id': 't2', 'content': 'two'}]
        self.answer({'type': 'text', 'text': 'Done'})
        self.assertEqual(self.client.chat({'messages': messages, 'max_tokens': 300, 'tools': tools}).content, 'Done')
        sent = self.asked[1][0]['messages']
        self.assertEqual([m['role'] for m in sent], ['user', 'assistant', 'user'])
        self.assertEqual([b['type'] for b in sent[1]['content']], ['thinking', 'tool_use', 'tool_use'])
        self.assertEqual([b['tool_use_id'] for b in sent[2]['content']], ['t1', 't2'])

    def test_what_is_no_answer(self):
        for stop in ('refusal', 'schema_enforcement_failed'):
            self.answer({'type': 'text', 'text': '{"line"'}, stop=stop)
            with self.assertRaises(ModelError) as caught:
                self.client.chat({'messages': [{'role': 'user', 'content': 'x'}], 'max_tokens': 300})
            self.assertEqual(caught.exception.kind, 'bad_reply')
        self.answers.append((401, {'type': 'error', 'error': {'type': 'authentication_error', 'message': 'no'}}))
        with self.assertRaises(ModelError) as caught:
            self.client.chat({'messages': [{'role': 'user', 'content': 'x'}], 'max_tokens': 300})
        self.assertEqual(caught.exception.kind, 'auth')


if __name__ == '__main__':
    unittest.main()
