"""The MCP core: both protocol eras, version negotiation, JSON-RPC errors and tool-result rules (in process)."""
import threading
import unittest

from tests import support  # noqa: F401
from tests.fakes import FakeCompanion
from tests.support import LEGACY, MODERN, Harness, meta, request
from workout_mcp.protocol import ALL_VERSIONS, META_SERVER, Session

HINTS = ('readOnlyHint', 'destructiveHint', 'idempotentHint', 'openWorldHint')


class Protocol(unittest.TestCase):
    def setUp(self):
        self.fake = FakeCompanion('v2').start()
        self.h = Harness(self.fake, default_profile='alpha')
        self.core, self.session = self.h.core, self.h.session

    def tearDown(self):
        self.fake.close()

    def send(self, message, session=None):
        return self.core.handle(message, session or self.session)

    def error_code(self, message, session=None):
        response = self.send(message, session)
        self.assertIn('error', response, response)
        return response['error']['code']

    # ---------------------------------------------------------------------------------------- modern era
    def test_server_discover(self):
        result = self.send(request('server/discover'))['result']
        self.assertEqual(result['resultType'], 'complete')
        self.assertEqual(result['supportedVersions'], list(ALL_VERSIONS))
        self.assertEqual(result['supportedVersions'][0], MODERN)
        self.assertEqual(result['capabilities'], {'tools': {'listChanged': False}})
        self.assertIsInstance(result['ttlMs'], int)
        self.assertEqual(result['cacheScope'], 'public')
        self.assertEqual(result['_meta'][META_SERVER]['name'], 'workout-mcp')
        self.assertIn('get_training_overview', result['instructions'])

    def test_tools_list_shape(self):
        first = self.send(request('tools/list'))['result']
        second = self.send(request('tools/list', msg_id=2))['result']
        self.assertEqual(first['tools'], second['tools'])                     # deterministic
        self.assertEqual((first['resultType'], first['cacheScope']), ('complete', 'private'))
        self.assertIsInstance(first['ttlMs'], int)
        self.assertEqual(len(first['tools']), 12)
        for tool in first['tools']:
            self.assertEqual(tool['inputSchema']['type'], 'object')
            self.assertIs(tool['inputSchema']['additionalProperties'], False)
            self.assertEqual(tool['outputSchema']['type'], 'object')
            self.assertTrue(tool['title'] and tool['description'])
            self.assertEqual(tool['annotations']['title'], tool['title'])
            for hint in HINTS:
                self.assertIsInstance(tool['annotations'][hint], bool, (tool['name'], hint))
        hints = {t['name']: t['annotations'] for t in first['tools']}
        self.assertTrue(hints['validate_daily_lift_plan']['readOnlyHint'])
        self.assertFalse(hints['create_daily_lift']['readOnlyHint'])
        self.assertFalse(hints['create_daily_lift']['destructiveHint'])
        self.assertTrue(hints['clear_daily_lift']['destructiveHint'])
        self.assertFalse(any(h['openWorldHint'] for h in hints.values()))

    def test_tool_call_modern(self):
        result = self.send(request('tools/call', {'name': 'list_profiles', 'arguments': {}}))['result']
        self.assertEqual(result['resultType'], 'complete')
        self.assertFalse(result['isError'])
        self.assertIn('structuredContent', result)

    def test_modern_needs_capabilities(self):
        message = request('server/discover')
        del message['params']['_meta']['io.modelcontextprotocol/clientCapabilities']
        self.assertEqual(self.error_code(message), -32602)

    def test_unsupported_version(self):
        response = self.send(request('tools/list', version='2099-01-01'))
        self.assertEqual(response['error']['code'], -32022)
        self.assertEqual(response['error']['data']['requested'], '2099-01-01')
        self.assertIn(MODERN, response['error']['data']['supported'])
        self.assertEqual(self.error_code(request('tools/list', params={'_meta': {
            'io.modelcontextprotocol/protocolVersion': 7}}, version=None)), -32602)

    def test_legacy_version_in_meta_needs_handshake(self):
        self.assertEqual(self.error_code(request('tools/list', version=LEGACY)), -32602)

    def test_unknown_method(self):
        self.assertEqual(self.error_code(request('resources/list')), -32601)

    # ---------------------------------------------------------------------------------------- legacy era
    def initialize(self, version, session=None):
        return self.send({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize',
                          'params': {'protocolVersion': version, 'capabilities': {},
                                     'clientInfo': {'name': 'test-client', 'version': '0'}}}, session)['result']

    def test_legacy_handshake(self):
        result = self.initialize('2025-06-18')
        self.assertEqual(result['protocolVersion'], '2025-06-18')
        self.assertEqual(result['serverInfo']['name'], 'workout-mcp')
        self.assertEqual(result['capabilities'], {'tools': {'listChanged': False}})
        self.assertNotIn('resultType', result)
        self.assertIsNone(self.send({'jsonrpc': '2.0', 'method': 'notifications/initialized'}))
        self.assertTrue(self.session.initialized)
        tools = self.send(request('tools/list', version=None))['result']['tools']
        self.assertIn('outputSchema', tools[0])
        result = self.send(request('tools/call', {'name': 'list_profiles'}, version=None))['result']
        self.assertIn('structuredContent', result)
        self.assertNotIn('resultType', result)
        self.assertEqual(self.send(request('ping', version=None))['result'], {})

    def test_legacy_negotiates_unknown_version(self):
        self.assertEqual(self.initialize('1999-01-01')['protocolVersion'], LEGACY)

    def test_older_versions_drop_newer_fields(self):
        self.initialize('2025-03-26')
        tools = self.send(request('tools/list', version=None))['result']['tools']
        self.assertNotIn('outputSchema', tools[0])
        self.assertNotIn('title', tools[0])
        self.assertIn('annotations', tools[0])
        result = self.send(request('tools/call', {'name': 'list_profiles'}, version=None))['result']
        self.assertNotIn('structuredContent', result)
        self.assertEqual(len(result['content']), 1)
        session = Session()
        self.initialize('2024-11-05', session)
        tools = self.send(request('tools/list', version=None), session)['result']['tools']
        self.assertNotIn('annotations', tools[0])

    def test_before_initialize(self):
        fresh = Session()
        self.assertEqual(self.send(request('ping', version=None), fresh)['result'], {})
        response = self.send(request('tools/list', version=None), fresh)
        self.assertEqual(response['error']['code'], -32602)
        self.assertIn('initialize', response['error']['message'])
        self.assertEqual(self.error_code(request('prompts/list', version=None), fresh), -32601)

    # ---------------------------------------------------------------------------------------- JSON-RPC rules
    def test_invalid_messages(self):
        self.assertEqual(self.send(['not', 'an', 'object'])['error']['code'], -32600)
        response = self.send({'jsonrpc': '1.0', 'id': 5, 'method': 'ping'})
        self.assertEqual((response['id'], response['error']['code']), (5, -32600))
        for bad_id in (True, None, 1.5, {'a': 1}):
            response = self.send({'jsonrpc': '2.0', 'id': bad_id, 'method': 'ping'})
            self.assertEqual((response['id'], response['error']['code']), (None, -32600))
        self.assertEqual(self.error_code({'jsonrpc': '2.0', 'id': 6, 'method': 'tools/list', 'params': [1]}), -32602)

    def test_notifications_and_replies_get_no_answer(self):
        self.assertIsNone(self.send({'jsonrpc': '2.0', 'method': 'notifications/whatever'}))
        self.assertIsNone(self.send({'jsonrpc': '2.0', 'id': 9, 'result': {}}))
        self.assertIsNone(self.send({'jsonrpc': '2.0', 'id': 9, 'error': {'code': 1, 'message': 'x'}}))

    def test_tool_call_params(self):
        self.assertEqual(self.error_code(request('tools/call', {'name': 'nope'})), -32602)
        response = self.send(request('tools/call', {'name': 'nope'}))
        self.assertEqual(response['error']['message'], 'Unknown tool: nope')
        self.assertEqual(self.error_code(request('tools/call', {'arguments': {}})), -32602)
        self.assertEqual(self.error_code(request('tools/call', {'name': 'list_profiles', 'arguments': [1]})), -32602)
        self.assertEqual(self.error_code(request('tools/list', {'cursor': 'abc'})), -32602)

    # ---------------------------------------------------------------------------------------- tool results
    def test_config_problems_become_tool_errors(self):
        from workout_mcp.config import load_config
        from workout_mcp.log import Logger
        from workout_mcp.protocol import McpCore
        core = McpCore(load_config(environ={'XDG_CONFIG_HOME': '/nonexistent-test-folder'}), Logger('quiet'))
        listed = core.handle(request('tools/list'), Session())['result']['tools']
        self.assertEqual(len(listed), 12)
        result = core.handle(request('tools/call', {'name': 'list_profiles'}), Session())['result']
        self.assertTrue(result['isError'])
        self.assertIn('no companion URL', result['content'][0]['text'])

    def test_rate_limit(self):
        h = Harness(self.fake, default_profile='alpha', max_calls_per_minute=2)
        h.limiter_calls = [h.raw('list_profiles') for _ in range(2)]
        result = h.raw('list_profiles')['result']
        self.assertTrue(result['isError'])
        self.assertIn('Too many tool calls', result['content'][0]['text'])

    def test_output_outside_schema_is_withheld(self):
        self.core.by_name['list_profiles'].handler = lambda ctx, args: {'profiles': 'not a list'}
        result = self.h.raw('list_profiles')['result']
        self.assertTrue(result['isError'])
        self.assertIn('withheld', result['content'][0]['text'])
        self.assertIn('outside its schema', self.h.logs())

    def test_internal_errors_hide_details(self):
        def broken(ctx, args):
            raise RuntimeError('internal detail that must not leak')
        self.core.by_name['list_profiles'].handler = broken
        response = self.h.raw('list_profiles')
        self.assertEqual(response['error'], {'code': -32603, 'message': 'Internal error'})
        self.assertIn('RuntimeError', self.h.logs())
        self.assertNotIn('must not leak', self.h.logs())

    def test_cancelled_call_sends_nothing(self):
        cancel = threading.Event()
        cancel.set()
        self.assertIsNone(self.h.raw('get_training_overview', {}, cancel=cancel))

    def test_meta_is_accepted_on_every_request(self):
        message = request('tools/call', {'name': 'get_readiness', 'arguments': {'profile': 'alpha'}})
        message['params']['_meta'].update(meta(), progressToken='p1')
        self.assertFalse(self.send(message)['result']['isError'])


if __name__ == '__main__':
    unittest.main()
