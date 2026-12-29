"""Python 3.9 support: every file parses with a 3.9 interpreter, and the stdio server runs on it.

The interpreter is $WORKOUT_MCP_TEST_PY39, else the first python3.9 / python3 found that reports version 3.9. The tests
are skipped when none is installed.
"""
import glob
import json
import os
import shutil
import subprocess
import unittest

from tests.fakes import base_env
from tests.support import PACKAGE_ROOT


def find_py39():
    candidates = [os.environ.get('WORKOUT_MCP_TEST_PY39'), shutil.which('python3.9'), '/usr/bin/python3',
                  shutil.which('python3')]
    for path in candidates:
        if not path or not os.path.exists(path):
            continue
        try:
            done = subprocess.run([path, '-c', 'import sys; print(sys.version_info[:2] == (3, 9))'],
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        except (OSError, subprocess.SubprocessError):
            continue
        if done.stdout.strip() == b'True':
            return path
    return None


PY39 = find_py39()


@unittest.skipUnless(PY39, 'no Python 3.9 interpreter found')
class Python39(unittest.TestCase):
    def test_every_file_parses(self):
        files = sorted(glob.glob(os.path.join(PACKAGE_ROOT, 'workout_mcp', '*.py')) +
                       glob.glob(os.path.join(PACKAGE_ROOT, 'tests', '*.py')))
        code = ('import ast, sys\n'
                'for name in sys.argv[1:]:\n'
                '    with open(name, encoding="utf-8") as handle:\n'
                '        ast.parse(handle.read(), name)\n'
                'print(len(sys.argv) - 1)\n')
        done = subprocess.run([PY39, '-B', '-c', code] + files, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr.decode('utf-8', 'replace'))
        self.assertEqual(int(done.stdout), len(files))

    def test_stdio_server_runs(self):
        lines = [{'jsonrpc': '2.0', 'id': 1, 'method': 'initialize',
                  'params': {'protocolVersion': '2025-06-18', 'capabilities': {},
                             'clientInfo': {'name': 'test', 'version': '0'}}},
                 {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
                 {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'}]
        data = ''.join(json.dumps(line) + '\n' for line in lines).encode('utf-8')
        done = subprocess.run([PY39, '-B', '-m', 'workout_mcp', '--stdio'], cwd=PACKAGE_ROOT, env=base_env(),
                              input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr.decode('utf-8', 'replace'))
        replies = [json.loads(line) for line in done.stdout.decode('ascii').splitlines()]
        self.assertEqual(replies[0]['result']['protocolVersion'], '2025-06-18')
        self.assertEqual(len(replies[1]['result']['tools']), 12)


if __name__ == '__main__':
    unittest.main()
