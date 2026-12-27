"""Mint short-lived TURN REST credentials or check two allocations over TLS."""
import base64
import hashlib
import hmac
import os
import socket
import ssl
import struct
import sys
import time
from pathlib import Path

env = dict(line.split('=', 1) for line in Path('/etc/noct/.env').read_text().splitlines())
domain = env['NOCT_DOMAIN']
host = 'turn.' + domain if domain else env['NOCT_PUBLIC_IP']
cookie = bytes.fromhex('2112a442')


def credentials():
    user = f'{int(time.time()) + 600}:{os.urandom(8).hex()}'.encode()
    return user, base64.b64encode(hmac.digest(env['TURN_SECRET'].encode(), user, 'sha1'))


def attr(kind, data):
    return struct.pack('!HH', kind, len(data)) + data + bytes(-len(data) % 4)


class Allocation:
    def __init__(self):
        ctx = ssl.create_default_context()
        if not domain:  # loopback probe only
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE
        ctx.set_alpn_protocols(['stun.turn'])
        self.sock = ctx.wrap_socket(socket.create_connection(('127.0.0.1', 443), 8), server_hostname=host)
        self.stream = self.sock.makefile('rb')
        if self.sock.selected_alpn_protocol() != 'stun.turn':
            raise RuntimeError('TURN ALPN')
        transport = attr(25, bytes([17, 0, 0, 0]))
        self.send(3, transport)
        challenge = self.read(0x113)
        user, password = credentials()
        realm = challenge[20]
        self.key = hashlib.md5(b':'.join([user, realm, password])).digest()
        self.auth = attr(6, user) + attr(20, realm) + attr(21, challenge[21])
        self.send(3, transport + self.auth, True)
        self.address = self.read(0x103)[22]

    def send(self, kind, body, sign=False):
        packet = struct.pack('!HH', kind, len(body) + 24 * sign) + cookie + os.urandom(12) + body
        if sign:
            packet += attr(8, hmac.digest(self.key, packet, 'sha1'))
        self.sock.sendall(packet)

    def read(self, expected):
        head = self.stream.read(20)
        kind, length = struct.unpack('!HH', head[:4])
        if kind != expected:
            raise RuntimeError(f'TURN expected {expected:#x}, got {kind:#x}')
        data = self.stream.read(length)
        result = {}
        while data:
            tag, n = struct.unpack('!HH', data[:4])
            result[tag] = data[4:4+n]
            data = data[4+n+(-n % 4):]
        return result

    def permit(self, other):
        self.send(8, attr(18, other.address) + self.auth, True)
        self.read(0x108)


if sys.argv[1:] == ['check']:
    a, b = Allocation(), Allocation()
    a.permit(b)
    b.permit(a)
    for src, dst in [(a, b), (b, a)]:
        data = os.urandom(32)
        src.send(0x16, attr(18, dst.address) + attr(19, data))
        if dst.read(0x17)[19] != data:
            raise RuntimeError('TURN data mismatch')
    print('TURN TLS/443 REST allocation and bidirectional relay OK')
else:
    print(f'turns:{host}:443?transport=tcp', *(v.decode() for v in credentials()))
