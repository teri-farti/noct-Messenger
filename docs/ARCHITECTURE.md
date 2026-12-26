# Noct architecture

Implementation under review. A successful build establishes no messaging or anonymity guarantees.

## Trust boundaries

Assume a curious relay, malicious peers, active DPI, a stolen locked device and unreliable networks. Endpoints own plaintext and private keys. A relay sees routing identifiers, sizes and timing. Minimize retention, disable address logging at every proxy, enforce expiry and bound queues. Verify identity fingerprints out of band and require confirmation on key changes.

Use a PQXDH variant with X25519, ML-KEM-768 (Go crypto/mlkem) and separate Ed25519 signatures. Feed its shared secret into Double Ratchet with XChaCha20-Poly1305. Authentication remains classical. Sealed Sender places the sender certificate and ratchet header inside recipient encryption. Separate the delivery token from sender authentication. See [protocol](PROTOCOL_SPEC.md).

## Locked storage

Allocate vault.bin once at 64 or 128 MiB using CSPRNG noise. Two disjoint equal arenas hold primary and decoy snapshots. Random salts, Argon2id and authenticated wrapped keys allow a PIN to select a profile without a public directory. Reject identical PINs. Calibrate memory and time on each device. Short PINs remain exposed to offline guessing.

SQLite uses a private in-memory database with in-memory temporary files and journals. Write a new authenticated XChaCha20-Poly1305 snapshot into the alternate bank, sync and recover the highest valid generation on reopen. Each profile has slightly under 16 or 32 MiB for database contents. Full snapshots increase write costs. Gate release on crash, disk trace, backup exclusion and cross-slot isolation tests on each target platform.

An opt-in decoy scheduler writes local notes or syncs public content from the decoy site during authorized decoy sessions to update container mtime. Never retain the PIN for scheduling. Snapshots and access patterns can reveal changes. Auto-Panic after N failed attempts and Dead Man's Switch after X locked days require explicit enrollment, persistent counters, rollback checks and destruction of key material on the next executable check. Warn about accidental loss, clock manipulation, flash remnants and unavailable background execution.

## Transport and media

Native uTLS Chrome/Firefox profiles and ECH require per-version interoperability and fingerprint testing. Pad to fixed records and drain the offline queue with random delay. HTTPS cover, WebSocket and TURN over TLS share TCP 443. The WebSocket path requires a private capability. The signed challenge and proof of work establish the authenticated client session.

Decode and re-encode photos locally without EXIF/GPS, embedded thumbnails or location tags. Validate output before setting metadata_stripped. Optional local formant/timbre shift precedes Opus encoding. It cannot guarantee speaker anonymity. Encrypt chunks on device. Force TURN when peer IP disclosure is unacceptable.

## Deployment budget

Debian 13 Trixie, 2 vCPU, 4 GB RAM and 40 GB SSD. Docker limits noct-server to 1 GiB with GOMEMLIMIT=768MiB and coturn to 512 MiB. Enforce a separate 4 GB (4,000,000,000 byte) temporary media volume quota, reserve bytes before writes and expire abandoned chunks. Leave headroom for OS, proxy and kernel buffers. Test TURN bandwidth and memory under load before admission.

## What Noct Does NOT Protect Against

- Compromised OS, keyboard, screen capture or RAM dumps while unlocked.
- Global timing correlation, traffic blocking, active probing or proof of deniability from repeated disk images.
- A single-country origin remains subject to local jurisdiction, seizure and outage. Foreign bridges diversify ingress and add operators who see metadata. They cannot remove origin risk.
- Web has a reduced threat model. The browser controls the TLS fingerprint, extensions or replaced scripts can read secrets, and Panic PIN cannot guarantee memory erasure.
