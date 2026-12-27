import base64
import hashlib
import os
import re
import secrets
import struct
import subprocess
import sys
import time
from pathlib import Path
from ipaddress import IPv4Address

from cryptography.hazmat.primitives.asymmetric import ed25519, x25519
from bridge_pb2 import BridgeConfig, BridgeInviteToken, BridgeProvisioning

os.umask(0o077)
root = Path('/etc/noct')
env = root / '.env'
ech = root / 'ech'
action = sys.argv[1]


def encode(data):
    return base64.b64encode(data).decode()


def write(path, data):
    tmp = path.with_suffix('.new')
    tmp.write_bytes(data)
    if path.parent == ech:
        tmp.chmod(0o444)
    tmp.replace(path)


def dns(host):
    if not re.fullmatch(r'[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+', host) or len(host) > 247:
        raise ValueError('DNS name required')
    return host


def save(path, values):
    write(path, ''.join(f'{k}={v}\n' for k, v in values.items()).encode())


def issue(values, name):
    key = x25519.X25519PrivateKey.generate()
    pub = key.public_key().public_bytes_raw()
    previous = int(values.get('ECH_ID', secrets.randbelow(256)))
    ident = (previous + 1) % 256
    body = struct.pack('!BHH', ident, 32, 32) + pub
    body += struct.pack('!HHHBB', 4, 1, 1, 0, len(name)) + name.encode() + bytes(2)
    config = struct.pack('!HH', 0xfe0d, len(body)) + body
    key_bytes = key.private_bytes_raw()
    write(ech / 'key', key_bytes)
    write(ech / 'config', config)
    values.update(ECH_ID=ident, ECH_PRIVATE=encode(key_bytes),
                  ECH_LIST=encode(struct.pack('!H', len(config)) + config))
    print('HTTPS 1 . ech="' + values['ECH_LIST'] + '"')


if action in ('server', 'rotate'):
    values = dict(line.split('=', 1) for line in env.read_text().splitlines()) if env.exists() else {}
    domain = sys.argv[2] if len(sys.argv) > 2 else values['NOCT_DOMAIN']
    if domain:
        dns(domain)
    ech.mkdir(exist_ok=True)
    ech.chmod(0o755)
    if action == 'rotate' or domain != values.get('NOCT_DOMAIN') or not (ech / 'key').exists():
        issue(values, domain or 'dev.invalid')
    if action == 'server':
        values.setdefault('NOCT_ACCESS_KEY', secrets.token_urlsafe(32))
        values.setdefault('TURN_SECRET', secrets.token_hex(32))
        values.update(NOCT_PUBLIC_IP=str(IPv4Address(sys.argv[3])), NOCT_DOMAIN=domain,
                      NOCT_TLS_MODE='acme' if domain else 'selfsigned',
                      NOCT_ECH_KEY_FILE='/run/ech/key' if domain else '',
                      NOCT_ECH_CONFIG_FILE='/run/ech/config' if domain else '')
        conf = Path('turnserver.conf').read_text() + '\nstatic-auth-secret=' + values['TURN_SECRET'] + '\n'
        write(root / 'turn.conf', conf.encode())
        (root / 'turn.conf').chmod(0o444)
    save(env, values)
elif action == 'show':
    data = Path('/var/lib/noct/client.noct').read_text()
    cfg = BridgeConfig.FromString(base64.b64decode(data))
    print('Client (private)', data)
    if cfg.pinned_spki_sha256:
        print('SPKI SHA-256', encode(cfg.pinned_spki_sha256))
else:
    host = dns(sys.argv[2])
    origin = BridgeConfig.FromString(base64.b64decode(Path(sys.argv[3]).read_text()))
    if origin.port != 443 or len(origin.access_key) != 32:
        raise ValueError('Invalid origin')
    seed = root / 'issuer.key'
    if not seed.exists():
        write(seed, secrets.token_bytes(32))
    signer = ed25519.Ed25519PrivateKey.from_private_bytes(seed.read_bytes())
    issuer = encode(signer.public_key().public_bytes_raw())
    if action == 'bridge':
        save(root / 'bridge.env', dict(NOCT_UPSTREAM=dns(origin.host) + ':443',
             NOCT_BRIDGE_HOST=host, NOCT_ISSUER_ED25519=issuer))
    elif action == 'invite':
        raw = BridgeConfig(host=host, port=443, upstream=origin.host, utls_profile='chrome',
            upstream_spki_sha256=origin.pinned_spki_sha256, ech_config_list=origin.ech_config_list,
            invite_id=secrets.token_bytes(16), access_key_sha256=hashlib.sha256(origin.access_key).digest()).SerializeToString()
        expiry = int(time.time() * 1000) + 86400000
        sig = signer.sign(b'Noct/Invite/v1' + raw + struct.pack('!Q', expiry))
        invitation = BridgeInviteToken(encoded_config=raw, expires_unix_ms=expiry, signature_ed25519=sig)
        share = BridgeProvisioning(invite=invitation, access_key=origin.access_key)
        payload = base64.urlsafe_b64encode(share.SerializeToString())
        print('Issuer', issuer, '\nBridgeInviteToken', encode(invitation.SerializeToString()), '\nPrivate import', payload.decode(), flush=True)
        subprocess.run(['qrencode', '-t', 'ANSIUTF8'], input=payload, check=True)
