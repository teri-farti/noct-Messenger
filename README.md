# Noct

**A lightweight, post-quantum secure messenger with DPI censorship circumvention and forensic-grade plausible deniability.**

![Go 1.23+](https://img.shields.io/badge/Go%201.23%2B-00ADD8?style=flat&logo=go&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-02569B?style=flat&logo=flutter&logoColor=white)
![SQLCipher](https://img.shields.io/badge/SQLCipher-003B57?style=flat&logo=sqlite&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-2496ED?style=flat&logo=docker&logoColor=white)
![PQXDH + E2EE](https://img.shields.io/badge/PQXDH%20%2B%20E2EE-239120?style=flat)
![Anti-DPI](https://img.shields.io/badge/Anti--DPI-8A2BE2?style=flat)
![Zero-Knowledge](https://img.shields.io/badge/Zero--Knowledge-E65100?style=flat)
![Cross-Platform](https://img.shields.io/badge/Android%20%2F%20iOS%20%2F%20Desktop%20%2F%20Web-0078D6?style=flat)
![In Development](https://img.shields.io/badge/In%20Development-brightgreen?style=flat)

---

## About

**Noct** is built for private communication under strict network filtering and on resource-constrained devices. No phone numbers, no email sign-ups, no trackers, and no server-side message history — just post-quantum end-to-end encryption, browser-indistinguishable transport, and a fast, intuitive interface.

## Key Features

* **Post-Quantum Zero-Metadata E2EE** — keypair-based identity (`Ed25519 / X25519`), hybrid post-quantum key agreement (`PQXDH`: `X25519 + ML-KEM-768`), `Double Ratchet` (`XChaCha20-Poly1305`), and `Sealed Sender` (the server never knows who is messaging whom).
* **Deep DPI Censorship Resistance** — client-side TLS fingerprint mimicry (`uTLS` with Chrome/Firefox profiles + `ECH`), fixed-size packet padding, jittered outbox queue to prevent reconnect traffic bursts, and Active Probing defense that serves a realistic decoy website to scanners and browsers.
* **Unified Port 443 Multiplexing** — HTTPS decoy traffic, stealth WebSocket/HTTP2 messaging, and `TURN over TLS/443` voice call relays all share port `443`, keeping calls alive behind restrictive firewalls.
* **Forensic-Grade Plausible Deniability** — both profiles live inside a **single fixed-size noise container** (64 MB / 128 MB) with separate `Argon2id` key slots — no secondary database file to expose a hidden profile:
  * **Primary PIN** — unlocks your real chats.
  * **Decoy PIN** — unlocks a realistic everyday profile with background activity (harmless local notes & periodic decoy-site syncs so container timestamps stay natural).
  * **Panic PIN & Auto-Panic** — cryptographically wipes the primary key slot on manual Panic PIN entry, after `N` failed unlock attempts, or via a configurable **Dead Man's Switch** after `X` days of inactivity.
* **Stealth Disguise** — switch the app icon and launcher name to a fully working "Calculator" that unlocks Noct via a secret expression.
* **Media Sanitization & Voice Anonymizer** — automatic `EXIF/GPS` stripping and image re-encoding before encryption, plus an optional 1-tap voice pitch/formant shifter for biometric voice privacy.
* **Pocket Bridges & Local Mesh** — share a temporary relay bridge with a friend via a 1-click QR code, or exchange encrypted messages directly over LAN/Wi-Fi without internet access.
* **Ultra-Light Audio & UI** — `Opus` voice messages (16–24 kbps, < 180 KB/min), WebRTC calls with optional relay-only IP hiding, < 1s cold start, and a pure AMOLED dark theme.

## Security Architecture

| Component | Technology / Approach |
| :--- | :--- |
| Identity & Anti-Spam | `Ed25519`, `X25519`, Proof-of-Work (Hashcash) |
| Key Agreement & Messaging | `PQXDH` (`X25519 + ML-KEM-768`) + `Double Ratchet` (`XChaCha20-Poly1305`, `HKDF-SHA256`) |
| Metadata Protection | `Sealed Sender` + fixed-size packet padding + jittered outbox delivery |
| Local Storage | Single fixed-size CSPRNG-padded container (64/128 MB) with hidden `SQLCipher` slots (`Argon2id` + OS Keystore) |
| Server Storage | Zero-Knowledge (ephemeral encrypted blob queue deleted immediately on `Ack` or TTL) |
| Transport & Anti-DPI | Native `uTLS` (Chrome/Firefox profiles) + `ECH` + unified Port 443 multiplexing + dynamic bridges |
| Calls & Media | WebRTC (`DTLS-SRTP`) via `TURN over TLS/443`, auto EXIF/GPS strip, optional voice formant shifting |

## Threat Model: What Noct Does NOT Protect Against

No tool offers absolute security. Understand these boundaries before relying on Noct in high-risk environments:

* **Compromised OS, Rootkits, or Keyloggers:** If your device's operating system, keyboard, or accessibility services are compromised by spyware, an attacker can read messages, PINs, and screen contents before encryption or after decryption.
* **Global Passive Adversary (Traffic Correlation):** While Noct hides message contents, sender identities (`Sealed Sender`), and packet sizes, an adversary simultaneously monitoring both ends' ISP traffic can still attempt long-term statistical timing correlation (when users come online).
* **Web Client (PWA) Limitations:** The browser version operates under a **reduced threat model**. Browsers do not allow custom `uTLS` fingerprint spoofing, cannot isolate cryptographic keys from malicious browser extensions, and cannot guarantee immediate RAM zeroization after a Panic PIN trigger. Use the native mobile or desktop apps for maximum security.
* **Live Physical Forensics on an Unlocked Device:** If an adversary seizes a device while the primary profile is actively unlocked in RAM, forensic extraction of active session keys is possible. Enable instant auto-lock on backgrounding and use the Panic PIN / Dead Man's Switch accordingly.

## Repository Structure

```text
├── server/     # Zero-Knowledge server, Port 443 multiplexer & bridge node in Go
├── client/     # Cross-platform Flutter client + native Go uTLS/ECH FFI bridge
├── proto/      # Shared Protobuf definitions (PQXDH, SealedEnvelope, Media, Bridges)
├── deploy/     # Dockerfile, docker-compose, Port 443 mux, decoy site & TURN/443
├── docs/       # Protocol spec, threat model, security audit & deployment guide
├── scripts/    # Asset/sound synthesis, local multi-platform builds & git hooks
└── tests/      # Crypto fuzzing, E2E suites, hostile network chaos & load tests
```

## Quick Start

### 1. Self-Host Your Server (Docker)

Requires a clean Linux VPS (512 MB – 1 GB RAM is enough) and a domain name.

```bash
git clone [https://github.com/teri-farti/noct-Messenger.git](https://github.com/teri-farti/noct-Messenger.git)
cd noct-Messenger/deploy
cp ../.env.example .env
# Set your domain inside .env
chmod +x setup.sh && ./setup.sh
```

Spin up an additional bridge node on another VPS:

```bash
docker compose -f deploy/bridge-compose.yml up -d
```

### 2. Build the Client

```bash
# Generate Protobuf files and build native uTLS FFI library
make proto
make build-utls

# Run client (Android / Windows / Linux / macOS / Web)
cd client
flutter pub get
flutter run --release
```

Prebuilt binaries for all platforms and `SHA256SUMS.txt` checksums are available on the [Releases](https://github.com/teri-farti/noct-Messenger/releases) page.

## Security Verification & Testing

```bash
# Run the full test suite (PQXDH crypto, fuzzing, E2E, chaos, and load tests)
make test-all
```

See [`docs/PROTOCOL_SPEC.md`](docs/PROTOCOL_SPEC.md) and [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the complete specification and threat model.

## Roadmap

- [x] Architecture, PQXDH Protobuf contracts, and threat model specification
- [ ] Post-quantum cryptographic core (`PQXDH` + `Double Ratchet` + `Sealed Sender`)
- [ ] Single-file plausible deniability vault, Decoy activity & Auto-Panic triggers
- [ ] Zero-Knowledge Go server with unified Port 443 multiplexing (Decoy + Stealth + TURN/TLS)
- [ ] Flutter client with native `uTLS + ECH` FFI, jittered outbox & EXIF stripping
- [ ] Opus audio pipeline, optional voice formant anonymizer & original Noct UI sound pack
- [ ] Independent security audit and Reproducible Builds

## License

Distributed under the **AGPL-3.0** license. See [LICENSE](LICENSE) for details. 
