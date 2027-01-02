"""No real Tailscale account or service changes. Model the local CLI and test the actual identity gate."""
from argparse import ArgumentParser
from email.message import Message
import os
import shlex
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
import threading

from companion import installation, service
from companion.companion_api import ApiError, Companion
from companion.household import local_household
from test_household import Home
import needs


class PhoneLinkTests(unittest.TestCase):
    token = 'hgc_' + 'aZ9_-' * 8 + 'abc'

    def test_what_a_phone_scans(self):
        # The same text as in phone/Core/Tests/RideCoreTests/GymLinkTests.swift.
        self.assertEqual('homegym://connect/gym.example.ts.net:8443#' + self.token,
                         installation.phone_link('https://gym.example.ts.net:8443', self.token))
        rows = installation.phone_code('https://gym.example.ts.net:8443', self.token)
        self.assertEqual({len(rows)}, set(map(len, rows)))
        self.assertIsNone(installation.phone_code(None, self.token))
        self.assertIsNone(installation.phone_code('https://gym.example.org/' + 'a' * 120, self.token))

    def test_a_home_with_phone_access_says_how_to_get_an_address(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Home(folder)
            home.setup()
            before = {path: path.read_bytes() for path in home.data.rglob('*.json')}
            done = subprocess.run(home.command('setup_server.py', '--upgrade', '--tailscale'), capture_output=True, text=True, timeout=25)
            self.assertNotEqual(0, done.returncode)
            self.assertIn('manage_gym.py --data %s network --tailscale' % shlex.quote(str(home.data.resolve())), done.stderr)
            self.assertEqual(before, {path: path.read_bytes() for path in home.data.rglob('*.json')})

    def test_an_old_python_is_told_what_to_do(self):
        self.assertIsNone(needs.wanted((3, 11, 0), 'darwin'))
        for version in ((3, 9, 6), (3, 10, 1)):
            self.assertIn('python.org', needs.wanted(version, 'darwin'))
            self.assertIn('python3.11', needs.wanted(version, 'linux'))


class NetworkTests(unittest.TestCase):
    status = {'BackendState': 'Running', 'Self': {'DNSName': 'gym.example.ts.net.'}}

    @staticmethod
    def network(port=8750):
        parser = ArgumentParser()
        installation.options(parser)
        args = parser.parse_args(['--tailscale', '--companion-port', str(port)])
        return installation.network_options(args, 8744)

    def test_no_takeover_of_existing_serve_paths_ports_or_foreground_sessions(self):
        for occupied in ({'TCP': {'8443': {}}}, {'Web': {'old-host.example:8443': {}}},
                         {'AllowFunnel': {'gym.example.ts.net:8443': True}},
                         {'Foreground': {'other': {'TCP': {'8443': {'HTTPS': True}}}}}):
            with patch.object(installation, 'tailnet', side_effect=[self.status, occupied]):
                with self.assertRaisesRegex(ValueError, 'already configured'):
                    self.network()
        with patch.object(installation, 'tailnet', side_effect=[{'BackendState': 'Stopped'}]):
            with self.assertRaisesRegex(ValueError, 'running Tailscale'):
                self.network()

    def test_reuse_checks_the_exact_private_route_and_never_reconfigures_it(self):
        parser = ArgumentParser()
        installation.options(parser)
        args = parser.parse_args(['--existing-serve', '--companion-port', '8745'])
        host = 'gym.example.ts.net:443'
        def current(port=8745, public=False):
            root = {'Proxy': f'http://127.0.0.1:{port}'}
            return {'TCP': {'443': {'HTTPS': True}}, 'Web': {host: {'Handlers': {'/': root}}},
                    'AllowFunnel': {host: public}}
        for bad in (current(8744), current(public=True), {}):
            with patch.object(installation, 'tailnet', side_effect=[self.status, bad]):
                with self.assertRaises(ValueError):
                    installation.network_options(args, 8744)
        with patch.object(installation, 'tailnet', side_effect=[self.status, current()]):
            network = installation.network_options(args, 8744)
        self.assertEqual('https://gym.example.ts.net', network['url'])
        with patch.object(service.subprocess, 'Popen') as launch, \
                patch.object(installation, 'tailnet', side_effect=[self.status, current(), self.status, current(8744)]):
            with service.tailnet_proxy(network) as route:
                self.assertIsNone(route.poll())
                route.checked_until = 0
                self.assertIsNotNone(route.poll())
            launch.assert_not_called()

    def test_identity_requires_the_managed_proxy_and_stops_with_it(self):
        with tempfile.TemporaryDirectory() as folder:
            installed = Home(folder)
            installed.cli('setup_server.py', '--trainer-only', '--time-zone', 'UTC', '--person', 'Brook',
                          '--port', str(installed.trainer))
            with patch.object(installation, 'tailnet', side_effect=[self.status, {'TCP': {'443': {}}}]):
                network = self.network(installed.mobile)
            self.assertEqual('https://gym.example.ts.net:8443', network['url'])
            data = installed.data.resolve()
            installation.install(data, network)
            installed.admin('login', 'Brook', 'user@example.org')
            token = installed.admin('phone', 'Brook')
            with patch.dict(os.environ), patch.dict(sys.modules), patch.object(sys, 'path', sys.path.copy()):
                home = local_household(data)
            api = Companion(service.config_for(home, installed.trainer), household=home)
            handler = SimpleNamespace(server=SimpleNamespace(tailnet=None), client_address=('127.0.0.1', 1),
                                      headers=Message())
            handler.headers['Tailscale-User-Login'] = 'user@example.org'
            with self.assertRaises(ApiError):
                api.user(handler)
            closed = threading.Event()
            process = Mock()
            process.wait.side_effect = lambda timeout=3: closed.wait(timeout)
            process.poll.return_value = None
            process.terminate.side_effect = closed.set
            with patch.object(service, 'tailnet_address', return_value=network['url']), \
                    patch.object(service.subprocess, 'Popen', return_value=process) as spawn:
                with service.tailnet_proxy(network) as handler.server.tailnet:
                    self.assertEqual(['tailscale', 'serve', '--https=8443', f'http://127.0.0.1:{installed.mobile}'],
                                     spawn.call_args.args[0])
                    self.assertEqual('tailscale-serve', api.user(handler)['via'])
                    handler.headers['Authorization'] = 'Bearer invalid'
                    with self.assertRaises(ApiError):
                        api.user(handler)  # Never fall back to the forwarded identity.
                    handler.headers.replace_header('Authorization', 'Bearer ' + token)
                    self.assertEqual('token', api.user(handler)['via'])
                    del handler.headers['Authorization']
                    handler.client_address = ('192.0.2.4', 99)
                    with self.assertRaises(ApiError):
                        api.user(handler)
            self.assertTrue(closed.is_set())
            process.poll.return_value = 0
            handler.client_address = ('127.0.0.1', 1)
            with self.assertRaises(ApiError):
                api.user(handler)
