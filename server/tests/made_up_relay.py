"""A relay on this computer, for tests of the friends. No test may ever post to a real one: people read those."""
import base64
import hashlib
import json
import socketserver
import struct
import threading

from gym.relays import MAGIC


class Relay:
    """`events` is what it holds. `answer(event)` says why it refuses a post, '' takes it. `mute`: it accepts and says nothing."""

    def __init__(self):
        self.events, self.told, self.asked, self.heads = {}, [], [], []
        self.answer, self.mute, self.obeys = lambda _event: '', False, False
        relay = self

        class Handler(socketserver.StreamRequestHandler):
            def handle(self):
                relay.serve(self)

        class Server(socketserver.ThreadingTCPServer):
            allow_reuse_address = daemon_threads = True

            def handle_error(self, *_):
                pass

        self.server = Server(('127.0.0.1', 0), Handler)
        self.url = 'ws://127.0.0.1:%d' % self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, kwargs={'poll_interval': .02}, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()

    def of(self, kind):
        return [event for event in self.events.values() if event['kind'] == kind]

    # ---- the line
    def serve(self, line):
        head = b''
        while not head.endswith(b'\r\n\r\n'):
            head += line.rfile.readline()
        self.heads.append(head.decode())
        key = next(row.split(b':', 1)[1].strip() for row in head.split(b'\r\n') if row.lower().startswith(b'sec-websocket-key'))
        line.wfile.write(b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: '
                         + base64.b64encode(hashlib.sha1(key + MAGIC).digest()) + b'\r\n\r\n')
        line.wfile.write(b'\x89\x02hi')                       # a ping in between: it must be answered, not read as a message
        while True:
            first, second = line.rfile.read(2)
            size = second & 127
            if size > 125:
                size = struct.unpack('>H' if size == 126 else '>Q', line.rfile.read(2 if size == 126 else 8))[0]
            mask, data = line.rfile.read(4), line.rfile.read(size)
            if first & 15 == 8:
                return
            if first & 15 == 1 and not self.mute:
                self.hear(line, json.loads(bytes(byte ^ mask[at % 4] for at, byte in enumerate(data))))

    @staticmethod
    def say(line, *parts):
        data = json.dumps(parts, ensure_ascii=False).encode()
        for at in range(0, len(data) or 1, 40000):            # long ones in several pieces, as real relays do
            part, last = data[at:at + 40000], at + 40000 >= len(data)
            size = len(part)
            line.wfile.write(bytes([(128 if last else 0) | (0 if at else 1)]) + (bytes([size]) if size < 126 else
                             b'\x7e' + struct.pack('>H', size)) + part)

    def hear(self, line, said):
        if said[0] == 'EVENT':
            event = said[1]
            self.told.append(event)
            why = self.answer(event)
            if not why:
                self.events[event['id']] = event
                if event['kind'] == 5 and self.obeys:
                    for tag in event['tags']:
                        if tag[0] == 'e' and self.events.get(tag[1], {}).get('pubkey') == event['pubkey']:
                            del self.events[tag[1]]
            self.say(line, 'OK', event['id'], not why, why)
        elif said[0] == 'REQ':
            self.asked.append(said[2:])
            for event in self.events.values():
                if any(self.fits(event, each) for each in said[2:]):
                    self.say(line, 'EVENT', said[1], event)
            self.say(line, 'EOSE', said[1])

    @staticmethod
    def fits(event, wanted):
        return (event['kind'] in wanted.get('kinds', [event['kind']]) and event['pubkey'] in wanted.get('authors', [event['pubkey']])
                and event['created_at'] >= wanted.get('since', 0)
                and all(any(tag[0] == key[1] and tag[1] in values for tag in event['tags'])
                        for key, values in wanted.items() if key.startswith('#')))
