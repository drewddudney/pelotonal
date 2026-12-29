"""Read-only smoke run against a real companion API. Opt-in; not part of the unit tests.

    WORKOUT_MCP_URL=http://127.0.0.1:8801 [WORKOUT_MCP_TOKEN=...] python3 -B tests/live_smoke.py [--python PATH]

It starts `python -m workout_mcp --stdio` with the current environment, checks both protocol eras, then calls every
read tool once (and validate_daily_lift_plan, which never saves anything) for the first readable profile. It prints
only statuses, timings, sizes and counts: never names, titles, ids, profile keys or numbers from the data. It never
calls create_daily_lift or clear_daily_lift. Exit code 0 when every check passed.
"""
import argparse
import json
import os
import queue
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MODERN = '2026-07-28'
LEGACY = '2025-11-25'
META = {'io.modelcontextprotocol/protocolVersion': MODERN, 'io.modelcontextprotocol/clientCapabilities': {},
        'io.modelcontextprotocol/clientInfo': {'name': 'live-smoke', 'version': '0'}}
ERROR_WORDS = ('not available', 'not reachable', 'refused', 'Unknown profile', 'Invalid arguments', 'not found',
               'No workout', 'No history', 'could not', 'failed', 'not set up')


class Server:
    def __init__(self, python):
        env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1')
        self.proc = subprocess.Popen([python, '-B', '-m', 'workout_mcp', '--stdio'], cwd=ROOT, env=env,
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.out, self.err, self.ids = queue.Queue(), [], 0
        self.bad_lines = 0
        threading.Thread(target=self._read, daemon=True).start()
        threading.Thread(target=lambda: self.err.extend(self.proc.stderr), daemon=True).start()

    def _read(self):
        for line in self.proc.stdout:
            try:
                self.out.put(json.loads(line.decode('ascii')))
            except ValueError:
                self.bad_lines += 1

    def ask(self, method, params=None, modern=True, timeout=60):
        self.ids += 1
        params = dict(params or {})
        if modern:
            params['_meta'] = META
        message = {'jsonrpc': '2.0', 'id': self.ids, 'method': method, 'params': params}
        started = time.monotonic()
        self.proc.stdin.write((json.dumps(message) + '\n').encode('utf-8'))
        self.proc.stdin.flush()
        reply = self.out.get(timeout=timeout)
        return reply, (time.monotonic() - started) * 1000

    def close(self):
        self.proc.stdin.close()
        code = self.proc.wait(timeout=15)
        time.sleep(0.2)
        return code, b''.join(self.err).decode('utf-8', 'replace')


def shape(value):
    """Counts only: list lengths and key counts, never values."""
    if isinstance(value, dict):
        return {k: (len(v) if isinstance(v, (list, dict)) else type(v).__name__) for k, v in value.items()}
    return type(value).__name__


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--python', default=sys.executable)
    args = parser.parse_args()
    failures = []
    server = Server(args.python)

    def check(name, ok, detail=''):
        print('%-44s %s %s' % (name, 'PASS' if ok else 'FAIL', detail))
        if not ok:
            failures.append(name)

    reply, ms = server.ask('initialize', {'protocolVersion': LEGACY, 'capabilities': {},
                                          'clientInfo': {'name': 'live-smoke', 'version': '0'}}, modern=False)
    check('legacy initialize', reply.get('result', {}).get('protocolVersion') == LEGACY, '%.0f ms' % ms)
    reply, ms = server.ask('tools/list', modern=False)
    check('legacy tools/list', len(reply.get('result', {}).get('tools', [])) >= 9, '%.0f ms' % ms)
    reply, ms = server.ask('server/discover')
    check('modern server/discover', reply.get('result', {}).get('resultType') == 'complete', '%.0f ms' % ms)

    def call(name, arguments, expect_ok=True):
        reply, ms = server.ask('tools/call', {'name': name, 'arguments': arguments})
        result = reply.get('result') or {}
        text = (result.get('content') or [{}])[0].get('text', '')
        if result.get('isError'):
            word = next((w for w in ERROR_WORDS if w in text), 'other')
            check('tool %s' % name, not expect_ok, 'isError (%s) %.0f ms' % (word, ms))
            return None
        structured = result.get('structuredContent')
        same = structured is not None and json.loads(text) == structured
        check('tool %s' % name, same, '%.0f ms, %d bytes, %s' % (ms, len(text), json.dumps(shape(structured))))
        return structured

    profiles = call('list_profiles', {}) or {}
    keys = [p['key'] for p in profiles.get('profiles', [])]
    if not keys:
        check('a readable profile', False)
        return finish(server, failures)
    key = keys[0]
    print('readable profiles: %d, companion API version: %s' % (len(keys), profiles.get('companionApiVersion')))
    call('get_training_overview', {'profile': key, 'days': 28})
    workouts = call('list_workouts', {'profile': key, 'days': 90, 'limit': 5}) or {}
    if workouts.get('workouts'):
        detail = call('get_workout', {'profile': key, 'activityId': workouts['workouts'][0]['activityId']}) or {}
        if detail:
            print('  weightBasis: %s, movements: %d' % (detail.get('weightBasis'), len(detail.get('movements', []))))
    done = call('find_movements', {'profile': key, 'doneByProfile': True, 'limit': 50}) or {}
    movements = done.get('movements', [])
    print('  done movements: %d, plannable: %d' % (len(movements), sum(1 for m in movements if m.get('canPlan'))))
    if movements:
        call('get_movement_history', {'profile': key, 'movementId': movements[0]['movementId'], 'limit': 3})
    call('find_movements', {'query': 'a', 'limit': 5})
    call('get_readiness', {'profile': key}, expect_ok=profiles.get('companionApiVersion', 1) >= 2)
    call('get_daily_lift', {'profile': key}, expect_ok=profiles.get('companionApiVersion', 1) >= 2)
    plannable = [m['movementId'] for m in movements if m.get('canPlan')][:2]
    if plannable:
        plan = {'title': 'Smoke check plan', 'blocks': [{'rounds': 2, 'items': [
            {'movementId': mid, 'reps': 8} for mid in plannable]}]}
        checked = call('validate_daily_lift_plan', {'profile': key, 'plan': plan}) or {}
        print('  plan ok: %s, server checked: %s, problems: %d' % (checked.get('ok'), checked.get('serverChecked'),
                                                                   len(checked.get('errors', []))))
    return finish(server, failures)


def finish(server, failures):
    code, stderr = server.close()
    token = os.environ.get('WORKOUT_MCP_TOKEN')
    print('server exit code: %s, unparseable stdout lines: %d, stderr lines: %d, token in stderr: %s' % (
        code, server.bad_lines, len(stderr.splitlines()), 'yes' if token and token in stderr else 'no'))
    ok = code == 0 and server.bad_lines == 0 and not (token and token in stderr) and not failures
    print('RESULT: %s' % ('PASS' if ok else 'FAIL (%s)' % ', '.join(failures)))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
