# \# \[PROJECT\_NAME]

# 

# \*\*A lightweight, secure messenger with end-to-end encryption, DPI censorship circumvention, and plausible deniability.\*\*

# 

# !\[Go 1.23+](https://img.shields.io/badge/Go%201.23%2B-00ADD8?style=flat\&logo=go\&logoColor=white)

# !\[Flutter](https://img.shields.io/badge/Flutter-02569B?style=flat\&logo=flutter\&logoColor=white)

# !\[SQLCipher](https://img.shields.io/badge/SQLCipher-003B57?style=flat\&logo=sqlite\&logoColor=white)

# !\[Docker](https://img.shields.io/badge/Docker-2496ED?style=flat\&logo=docker\&logoColor=white)

# !\[E2EE](https://img.shields.io/badge/E2EE-239120?style=flat)

# !\[Anti-DPI](https://img.shields.io/badge/Anti--DPI-8A2BE2?style=flat)

# !\[Zero-Knowledge](https://img.shields.io/badge/Zero--Knowledge-E65100?style=flat)

# !\[Cross-Platform](https://img.shields.io/badge/Android%20%2F%20iOS%20%2F%20Desktop%20%2F%20Web-0078D6?style=flat)

# !\[In Development](https://img.shields.io/badge/In%20Development-brightgreen?style=flat)

# 

# \---

# 

# \## About

# 

# \*\*\[PROJECT\_NAME]\*\* is built for private communication under strict network filtering and on resource-constrained devices. No phone numbers, no email sign-ups, no trackers, and no server-side message history — just a clean cryptographic transport and a fast, intuitive interface.

# 

# \## Key Features

# 

# \* \*\*True Zero-Metadata E2EE\*\* — keypair-based identity (`Ed25519 / X25519`), `X3DH` + `Double Ratchet` encryption, and `Sealed Sender` (the server never knows who is messaging whom).

# \* \*\*DPI Censorship Resistance\*\* — traffic disguised as standard HTTPS (TLS 1.3 + HTTP/2), fixed-size packet padding, and Active Probing defense: regular visits to the server domain serve a realistic decoy website.

# \* \*\*Plausible Deniability\*\* — three unlock modes:

# &#x20; \* \*\*Primary PIN\*\* — opens your real chats.

# &#x20; \* \*\*Decoy PIN\*\* — opens a plausible, separate everyday profile.

# &#x20; \* \*\*Panic PIN\*\* — cryptographically wipes the primary master keys on the spot and opens the decoy profile.

# \* \*\*Stealth Disguise\*\* — switch the app icon and name to a working "Calculator" that unlocks the messenger via a secret expression.

# \* \*\*Pocket Bridges \& Local Mesh\*\* — share a temporary relay bridge with a friend via a 1-click QR code, or message directly over a local network without internet access.

# \* \*\*Ultra-Light Audio \& UI\*\* — `Opus` voice messages (16–24 kbps, < 180 KB/min), WebRTC calls via a self-hosted TURN server on port 443, < 1s cold start, and a pure AMOLED dark theme.

# 

# \## Security Architecture

# 

# | Component | Technology / Approach |

# | :--- | :--- |

# | Identity \& Keys | `Ed25519`, `X25519`, Proof-of-Work anti-spam |

# | Message Encryption | `X3DH` + `Double Ratchet` (`XChaCha20-Poly1305`, `HKDF-SHA256`) |

# | Local Storage | `SQLite` + `SQLCipher` (`Argon2id` key derivation + OS Keystore) |

# | Server Storage | Zero-Knowledge (ephemeral encrypted blob queue deleted on delivery or TTL) |

# | Transport | HTTPS / WebSocket over TLS 1.3 + dynamic bridges + automatic fallback |

# | Calls | WebRTC (DTLS-SRTP + E2EE) with optional relay-only IP hiding |

# 

# \## Repository Structure

# 

# ```text

# ├── server/     # Zero-Knowledge server and anti-DPI transport in Go

# ├── client/     # Cross-platform Flutter client (Mobile / Desktop / Web)

# ├── proto/      # Shared Protobuf definitions for packets and envelopes

# ├── deploy/     # Dockerfile, docker-compose, Caddy/Nginx, decoy site \& bridges

# ├── docs/       # Protocol specification, threat model, and coding standards

# └── tests/      # Crypto fuzzing, E2E suites, and hostile network chaos simulator

# ```

# 

# \## Quick Start

# 

# \### 1. Self-Host Your Server (Docker)

# 

# Requires a clean Linux VPS (512 MB – 1 GB RAM is enough) and a domain name.

# 

# ```bash

# git clone \[https://github.com/](https://github.com/)\[YOUR\_USERNAME]/\[PROJECT\_NAME].git

# cd \[PROJECT\_NAME]/deploy

# cp ../.env.example .env

# \# Set your \[DOMAIN] inside .env

# chmod +x setup.sh \&\& ./setup.sh

# ```

# 

# Spin up an additional bridge node on another VPS:

# 

# ```bash

# docker compose -f deploy/bridge-compose.yml up -d

# ```

# 

# \### 2. Build the Client

# 

# ```bash

# \# Generate Protobuf files

# make proto

# 

# \# Run client (Android / Windows / Linux / macOS / Web)

# cd client

# flutter pub get

# flutter run --release

# ```

# 

# Prebuilt binaries for all platforms and `SHA256SUMS.txt` checksums are available on the \[Releases](https://github.com/\[YOUR\_USERNAME]/\[PROJECT\_NAME]/releases) page.

# 

# \## Security Verification \& Testing

# 

# ```bash

# \# Run the full test suite (crypto, fuzzing, E2E, and load tests)

# make test-all

# ```

# 

# See \[`docs/PROTOCOL\_SPEC.md`](docs/PROTOCOL\_SPEC.md) for the full threat model and cryptographic specification.

# 

# \## Roadmap

# 

# \- \[x] Architecture, Protobuf contracts, and protocol specification

# \- \[ ] Cryptographic core (`X3DH` + `Double Ratchet` + `Sealed Sender`)

# \- \[ ] Go server with Active Probing defense and bridge support

# \- \[ ] Flutter client (chats, voice notes, WebRTC calls, custom UI audio)

# \- \[ ] Plausible deniability, stealth calculator, and local mesh networking

# \- \[ ] Independent security audit and Reproducible Builds

# 

# \## License

# 

# Distributed under the \*\*AGPL-3.0\*\* license. See \[LICENSE](LICENSE) for details.

