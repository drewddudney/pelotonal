"""Command line: `python3 -m workout_mcp --stdio` (what MCP clients run), plus --check, --print-tools and --version."""
import argparse
import json
import sys

from . import SERVER_NAME, __version__


def build_parser():
    parser = argparse.ArgumentParser(
        prog=SERVER_NAME,
        description='MCP server for a self-hosted strength-trainer companion API. Reads training history and can '
                    'save a Daily Lift plan; plans never set weights or training modes.')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--stdio', action='store_true', help='serve MCP over stdin/stdout (what MCP clients start)')
    mode.add_argument('--check', action='store_true',
                      help='check the configuration and the companion API connection, then exit')
    mode.add_argument('--print-tools', action='store_true', help='print the tool definitions as JSON, then exit')
    mode.add_argument('--version', action='store_true', help='print the version, then exit')
    parser.add_argument('--config', metavar='PATH', help='JSON config file (default: $WORKOUT_MCP_CONFIG, else '
                                                         '~/.config/workout-mcp/config.json when it exists)')
    return parser


def serve_stdio(config_path):
    transport_out = sys.stdout.buffer
    sys.stdout = sys.stderr                 # stray prints must never reach the protocol stream
    from .config import load_config
    from .log import Logger
    from .protocol import McpCore
    from .stdio import StdioServer
    config = load_config(config_path)
    log = Logger(config.log_level)
    if config.token:
        log.add_secret(config.token)
    for problem in config.problems:
        log.warn('config: %s' % problem)
    core = McpCore(config, log)
    return StdioServer(core, log, sys.stdin.buffer, transport_out).run()


def check(config_path):
    from .companion import CompanionClient, CompanionError
    from .config import load_config
    from .log import Logger
    config = load_config(config_path)
    print('%s %s' % (SERVER_NAME, __version__))
    for key, value in config.describe().items():
        if key != 'problems':
            print('  %-31s %s' % (key, value))
    if config.problems:
        print('Problems:')
        for problem in config.problems:
            print('  - %s' % problem)
        return 1
    log = Logger('quiet')
    if config.token:
        log.add_secret(config.token)
    client = CompanionClient(config, log)
    try:
        health = client.health()
        me = client.me()
    except CompanionError as error:
        print('Companion API: FAILED (%s: %s)' % (error.kind, error.message))
        return 1
    profiles = [p for p in (me.get('profiles') if isinstance(me, dict) else None) or [] if isinstance(p, dict)]
    writable = [p.get('key') for p in profiles if p.get('canWrite') is True]
    print('Companion API: ok (health %s, API version %s)' % (
        'ok' if isinstance(health, dict) and health.get('ok') else 'unclear',
        (me.get('apiVersion') or me.get('version')) if isinstance(me, dict) else '?'))
    print('Readable profiles: %s' % (', '.join(str(p.get('key')) for p in profiles) or 'none'))
    print('Writable profiles: %s' % (', '.join(str(k) for k in writable) or 'none'))
    if config.read_only:
        print('Read-only mode: the Daily Lift write tools are hidden.')
    return 0


def print_tools(config_path):
    from .tools import build_tools
    read_only = False
    if config_path:
        from .config import load_config
        read_only = load_config(config_path).read_only
    print(json.dumps([tool.definition() for tool in build_tools(read_only)], indent=2, ensure_ascii=False))
    return 0


def main(argv=None):
    args = build_parser().parse_args(argv)
    try:
        if args.version:
            print('%s %s' % (SERVER_NAME, __version__))
            return 0
        if args.print_tools:
            return print_tools(args.config)
        if args.check:
            return check(args.config)
        if args.stdio:
            return serve_stdio(args.config)
    except KeyboardInterrupt:
        return 130
    build_parser().print_usage(sys.stderr)
    sys.stderr.write('%s: choose a mode, for example --stdio\n' % SERVER_NAME)
    return 2


if __name__ == '__main__':
    sys.exit(main())
