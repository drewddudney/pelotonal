"""Helpers shared by the tests: an in-process MCP core wired to a fake companion, and request builders."""
import io
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PACKAGE_ROOT = os.path.dirname(HERE)
if PACKAGE_ROOT not in sys.path:
    sys.path.insert(0, PACKAGE_ROOT)

from workout_mcp.log import Logger  # noqa: E402
from workout_mcp.protocol import META_CAPABILITIES, META_VERSION, McpCore, Session  # noqa: E402
from workout_mcp.schema import validate  # noqa: E402

from tests.fakes import make_config  # noqa: E402

MODERN = '2026-07-28'
LEGACY = '2025-11-25'


def meta(version=MODERN, capabilities=None):
    return {META_VERSION: version, META_CAPABILITIES: {} if capabilities is None else capabilities,
            'io.modelcontextprotocol/clientInfo': {'name': 'test-client', 'version': '0'}}


def request(method, params=None, msg_id=1, version=MODERN):
    params = dict(params or {})
    if version is not None:
        params['_meta'] = meta(version)
    return {'jsonrpc': '2.0', 'id': msg_id, 'method': method, 'params': params}


class Harness:
    """An McpCore against a fake companion; call() runs one tool in the modern era and checks the result shape."""

    def __init__(self, fake, **settings):
        self.log_stream = io.StringIO()
        self.config = make_config(fake.url, **settings)
        self.core = McpCore(self.config, Logger('debug', self.log_stream))
        self.session = Session()

    def raw(self, name, arguments=None, cancel=None):
        message = request('tools/call', {'name': name, 'arguments': arguments or {}})
        return self.core.handle(message, self.session, cancel)

    def call(self, name, arguments=None, expect_error=False):
        response = self.raw(name, arguments)
        assert 'result' in response, response
        result = response['result']
        assert result['resultType'] == 'complete'
        content = result['content']
        assert len(content) == 1 and content[0]['type'] == 'text', content
        if expect_error:
            assert result['isError'] is True, result
            assert 'structuredContent' not in result
            return content[0]['text']
        assert result['isError'] is False, content[0]['text']
        structured = result['structuredContent']
        assert json.loads(content[0]['text']) == structured
        tool = self.core.by_name[name]
        problems = validate(structured, tool.output_schema)
        assert not problems, problems
        return structured

    def logs(self):
        return self.log_stream.getvalue()
