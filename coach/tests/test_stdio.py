"""stdio conformance: the real `python -m workout_mcp --stdio` process, both protocol eras, against a fake companion."""
import json
import os
import queue
import subprocess
import sys
import threading
import time
import unittest

from tests.fakes import SYNTHETIC_TOKEN, FakeCompanion, base_env
from tests.support import LEGACY, MODERN, PACKAGE_ROOT, meta


class ServerProcess:
    def __init__(self, env, python=None):
        self.proc = subprocess.Popen([python or sys.executable, '-B', '-m', 'workout_mcp', '--stdio'],
                                     cwd=PACKAGE_ROOT, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE)
        self.lines = queue.Queue()
        self.raw_lines = []
        self.err = []
        self.readers = [threading.Thread(target=self._read_out, daemon=True),
                        threading.Thread(target=self._read_err, daemon=True)]
        for reader in self.readers:
            reader.start()

    def _read_out(self):
        for line in self.proc.stdout:
            self.raw_lines.append(line)
            self.lines.put(line)

    def _read_err(self):
        for line in self.proc.stderr:
            self.err.append(line.decode('utf-8', 'replace'))

    def send(self, message):
        data = message if isinstance(message, bytes) else (json.dumps(message) + '\n').encode('utf-8')
        self.proc.stdin.write(data)
        self.proc.stdin.flush()

    def recv(self, timeout=10.0):
        return json.loads(self.lines.get(timeout=timeout).decode('utf-8'))

    def ask(self, message, timeout=10.0):
        self.send(message)
        return self.recv(timeout)

    def close(self, timeout=10.0):
        try:
            self.proc.stdin.close()
        except OSError:
            pass
        try:
            return self.proc.wait(timeout=timeout)
        finally:
            if self.proc.poll() is None:
                self.proc.kill()
                self.proc.wait(timeout=5)
            for reader in self.readers:
                reader.join(timeout=2)
            self.proc.stdout.close()
            self.proc.stderr.close()

    def stderr_text(self):
        time.sleep(0.1)
        return ''.join(self.err)


def rpc(method, params=None, msg_id=1, version=MODERN):
    params = dict(params or {})
    if version:
        params['_meta'] = meta(version)
    return {'jsonrpc': '2.0', 'id': msg_id, 'method': method, 'params': params}


class Stdio(unittest.TestCase):
    def setUp(self):
        self.fake = FakeCompanion('v2', token=SYNTHETIC_TOKEN).start()
        env = base_env({'WORKOUT_MCP_URL': self.fake.url, 'WORKOUT_MCP_TOKEN': SYNTHETIC_TOKEN,
                        'WORKOUT_MCP_PROFILE': 'alpha', 'WORKOUT_MCP_LOG': 'debug'})
        self.server = ServerProcess(env)

    def tearDown(self):
        if self.server.proc.poll() is None:
            self.server.close()
        self.fake.close()

    def assert_clean_stdout(self):
        for line in self.server.raw_lines:
            self.assertTrue(line.endswith(b'\n'))
            message = json.loads(line.decode('ascii'))           # ASCII JSON, one message per line
            self.assertEqual(message['jsonrpc'] if isinstance(message, dict) else message[0]['jsonrpc'], '2.0')

    def test_legacy_session(self):
        s = self.server
        result = s.ask({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize',
                        'params': {'protocolVersion': LEGACY, 'capabilities': {},
                                   'clientInfo': {'name': 'test-client', 'version': '0'}}})['result']
        self.assertEqual(result['protocolVersion'], LEGACY)
        s.send({'jsonrpc': '2.0', 'method': 'notifications/initialized'})
        tools = s.ask(rpc('tools/list', msg_id=2, version=None))['result']['tools']
        self.assertEqual(len(tools), 12)
        reply = s.ask(rpc('tools/call', {'name': 'list_profiles', 'arguments': {}}, msg_id=3, version=None))
        self.assertEqual(reply['id'], 3)
        self.assertEqual(reply['result']['structuredContent']['defaultProfile'], 'alpha')
        self.assertEqual(s.ask(rpc('ping', msg_id=4, version=None))['result'], {})
        self.assertEqual(s.close(), 0)
        self.assert_clean_stdout()
        self.assertNotIn(SYNTHETIC_TOKEN, s.stderr_text())
        self.assertIn('initialize: protocol', s.stderr_text())

    def test_modern_session(self):
        s = self.server
        found = s.ask(rpc('server/discover'))['result']
        self.assertEqual((found['resultType'], found['supportedVersions'][0]), ('complete', MODERN))
        self.assertEqual(len(s.ask(rpc('tools/list', msg_id=2))['result']['tools']), 12)
        reply = s.ask(rpc('tools/call', {'name': 'get_training_overview', 'arguments': {'days': 14}}, msg_id='x'))
        self.assertEqual(reply['id'], 'x')
        self.assertFalse(reply['result']['isError'])
        self.assertEqual(reply['result']['structuredContent']['profile'], 'alpha')
        self.assertEqual(s.close(), 0)
        self.assert_clean_stdout()
        self.assertNotIn(SYNTHETIC_TOKEN, s.stderr_text())

    def test_protocol_errors(self):
        s = self.server
        self.assertEqual(s.ask(b'this is not json\n'), {'jsonrpc': '2.0', 'id': None,
                                                         'error': {'code': -32700, 'message': 'Parse error'}})
        self.assertEqual(s.ask(rpc('no/such/method', msg_id=2))['error']['code'], -32601)
        self.assertEqual(s.ask(rpc('tools/list', msg_id=3, version='2099-01-01'))['error']['code'], -32022)
        s.send(b'\r\n')                                           # blank lines are skipped
        line = (json.dumps(rpc('ping', msg_id=4)) + '\r\n').encode('utf-8')
        self.assertEqual(s.ask(line)['id'], 4)                    # CRLF endings work
        batch = s.ask([rpc('ping', msg_id=5), rpc('ping', msg_id=6), {'jsonrpc': '2.0', 'method': 'note'}])
        self.assertEqual(sorted(r['id'] for r in batch), [5, 6])
        self.assertEqual(s.ask(b'[]\n')['error']['code'], -32600)
        self.assertEqual(s.ask(rpc('tools/call', {'name': 'nope'}, msg_id=7))['error']['code'], -32602)
        self.assertEqual(s.close(), 0)
        self.assert_clean_stdout()

    def test_deeply_nested_input_is_a_parse_error_not_a_crash(self):
        s = self.server
        past_the_parser = b'[' * 100000 + b']' * 100000 + b'\n'
        self.assertEqual(s.ask(past_the_parser)['error']['code'], -32700)
        nested = {'jsonrpc': '2.0', 'id': 1, 'method': 'ping', 'params': {}}
        inner = nested['params']
        for _ in range(80):
            inner['x'] = {}
            inner = inner['x']
        self.assertEqual(s.ask((json.dumps(nested) + '\n').encode())['error']['code'], -32700)
        self.assertEqual(s.ask(rpc('ping', msg_id=2))['id'], 2)          # still serving
        self.assertEqual(s.close(), 0)
        self.assert_clean_stdout()

    def test_oversized_message_is_refused_and_serving_continues(self):
        s = self.server
        big = b'{"jsonrpc":"2.0","id":1,"method":"ping","params":{"pad":"' + b'x' * (1024 * 1024 + 10) + b'"}}\n'
        self.assertEqual(s.ask(big)['error']['code'], -32600)
        self.assertEqual(s.ask(rpc('ping', msg_id=2))['id'], 2)
        self.assertEqual(s.close(), 0)

    def test_cancelled_call_gets_no_answer(self):
        s = self.server
        self.fake.delay, self.fake.delay_prefix = 2.0, '/v1/profiles/alpha/activities'
        s.send(rpc('tools/call', {'name': 'list_workouts', 'arguments': {}}, msg_id='slow'))
        time.sleep(0.3)
        s.send({'jsonrpc': '2.0', 'method': 'notifications/cancelled',
                'params': {'requestId': 'slow', 'reason': 'test'}})
        started = time.monotonic()
        self.assertEqual(s.ask(rpc('ping', msg_id=2), timeout=5)['id'], 2)
        self.assertLess(time.monotonic() - started, 1.5)          # a slow tool never blocks control messages
        with self.assertRaises(queue.Empty):
            s.recv(timeout=4)
        self.assertEqual(s.close(), 0)

    def test_exit_on_end_of_input(self):
        started = time.monotonic()
        self.assertEqual(self.server.close(), 0)
        self.assertLess(time.monotonic() - started, 8)


class StdioWithoutConfig(unittest.TestCase):
    def test_starts_and_explains(self):
        server = ServerProcess(base_env())
        try:
            self.assertEqual(len(server.ask(rpc('tools/list'))['result']['tools']), 12)
            result = server.ask(rpc('tools/call', {'name': 'list_profiles'}, msg_id=2))['result']
            self.assertTrue(result['isError'])
            self.assertIn('no companion URL', result['content'][0]['text'])
            self.assertEqual(server.close(), 0)
            self.assertIn('config:', server.stderr_text())
        finally:
            if server.proc.poll() is None:
                server.close(timeout=1)


class CommandLine(unittest.TestCase):
    def run_cli(self, *args, env=None):
        return subprocess.run([sys.executable, '-B', '-m', 'workout_mcp'] + list(args), cwd=PACKAGE_ROOT,
                              env=env or base_env(), stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)

    def test_modes(self):
        self.assertEqual(self.run_cli().returncode, 2)
        done = self.run_cli('--version')
        self.assertEqual(done.returncode, 0)
        self.assertTrue(done.stdout.startswith(b'workout-mcp '))
        tools = json.loads(self.run_cli('--print-tools').stdout.decode('utf-8'))
        self.assertEqual(len(tools), 12)

    def test_check(self):
        with FakeCompanion('v2', token=SYNTHETIC_TOKEN) as fake:
            env = base_env({'WORKOUT_MCP_URL': fake.url, 'WORKOUT_MCP_TOKEN': SYNTHETIC_TOKEN})
            done = self.run_cli('--check', env=env)
            self.assertEqual(done.returncode, 0, done.stdout)
            self.assertIn(b'Companion API: ok (health ok, API version 2)', done.stdout)
            self.assertNotIn(SYNTHETIC_TOKEN.encode(), done.stdout + done.stderr)
        self.assertEqual(self.run_cli('--check').returncode, 1)


if os.name == 'nt':  # pragma: no cover
    Stdio = unittest.skip('stdio pipes are tested on POSIX')(Stdio)

if __name__ == '__main__':
    unittest.main()
