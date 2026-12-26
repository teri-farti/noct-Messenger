# Noct architecture

Design target for review. The initial repository supplies contracts and build infrastructure. A successful build establishes no messaging or anonymity guarantees.

## Trust boundaries

Assume a curious relay, malicious peers, active DPI, a stolen locked device and unreliable networks. Endpoints own plaintext and private keys. A relay sees routing identifiers, sizes and timing. Minimize retention, disable address logging at every proxy, enforce expiry and bound queues. Verify identity fingerprints out of band and require confirmation on key changes.

Use a PQXDH variant with X25519, ML-KEM-768 (Go crypto/mlkem) and separate Ed25519 signatures. Feed its shared secret into Double Ratchet with XChaCha20-Poly1305. Authentication remains classical. Sealed Sender places the sender certificate and ratchet header inside recipient encryption. Separate the delivery token from sender authentication. See [protocol](PROTOCOL_SPEC.md).

## Locked storage

Allocate vault.bin once at 64 or 128 MiB using CSPRNG noise. Two disjoint equal arenas hold primary and decoy SQLCipher slots. Random salts, independent Argon2id keys and authenticated wrapped database keys allow a PIN to select a slot without a public directory. Probe both slots with equal work. Reject identical PINs. Calibrate memory and time on each device. Short PINs remain exposed to offline guessing.

Require a custom bounded SQLite VFS mapping pages and encrypted rollback records into the selected arena with crash recovery and sync barriers. Disable WAL and mmap, keep temp data in memory and reject external journal, -wal, -shm and secondary database opens. sqflite_sqlcipher alone cannot enforce this. Gate release on crash, disk trace and cross-slot isolation tests. No automatic backup.

An opt-in decoy scheduler writes local notes or syncs public content from the decoy site during authorized decoy sessions to update container mtime. Never retain the PIN for scheduling. Snapshots and access patterns can reveal changes. Auto-Panic after N failed attempts and Dead Man's Switch after X locked days require explicit enrollment, persistent counters, rollback checks and destruction of key material on the next executable check. Warn about accidental loss, clock manipulation, flash remnants and unavailable background execution.

## Transport and media

Native uTLS Chrome/Firefox profiles and ECH require per-version interoperability and fingerprint testing. Pad to fixed records and drain the offline queue with random delay. HTTPS cover, stealth transport and TURN over TLS share TCP 443. Only a public cover site is safe before authentication is implemented.

Decode and re-encode photos locally without EXIF/GPS, embedded thumbnails or location tags. Validate output before setting metadata_stripped. Optional local formant/timbre shift precedes Opus encoding. It cannot guarantee speaker anonymity. Encrypt chunks on device. Force TURN when peer IP disclosure is unacceptable.

## Deployment budget

Debian 13 Trixie, 2 vCPU, 4 GB RAM and 40 GB SSD. Docker limits noct-server to 1 GiB with GOMEMLIMIT=768MiB and coturn to 512 MiB. Enforce a separate 4 GB (4,000,000,000 byte) temporary media volume quota, reserve bytes before writes and expire abandoned chunks. Leave headroom for OS, proxy and kernel buffers. Test TURN bandwidth and memory under load before admission.

## What Noct Does NOT Protect Against

- Compromised OS, keyboard, screen capture or RAM dumps while unlocked.
- Global timing correlation, traffic blocking, active probing or proof of deniability from repeated disk images.
- A single-country origin remains subject to local jurisdiction, seizure and outage. Foreign bridges diversify ingress and add operators who see metadata. They cannot remove origin risk.
- Web has a reduced threat model. The browser controls the TLS fingerprint, extensions or replaced scripts can read secrets, and Panic PIN cannot guarantee memory erasure.
