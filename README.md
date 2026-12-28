# Noct

![v1.1.0](https://img.shields.io/badge/Release%20v1.1.0-brightgreen?style=flat)
![Flutter](https://img.shields.io/badge/Flutter-02569B?style=flat&logo=flutter&logoColor=white)
![Go](https://img.shields.io/badge/Go-00ADD8?style=flat&logo=go&logoColor=white)
![SQLite](https://img.shields.io/badge/SQLite-003B57?style=flat&logo=sqlite&logoColor=white)
![WebRTC](https://img.shields.io/badge/WebRTC-8A2BE2?style=flat&logo=webrtc&logoColor=white)
![Encrypted Messaging](https://img.shields.io/badge/Encrypted%20Messaging-0078D6?style=flat)

## About

Noct is a Go and Flutter messenger. Clients create an identity on the device, verify contacts using a safety number and exchange encrypted messages through a relay. Registration requires no phone number or email.

**This implementation needs independent security review and device testing before sensitive use.** The protocol is specific to Noct. Read the [threat model](docs/ARCHITECTURE.md) and [wire specification](docs/PROTOCOL_SPEC.md) before deploying it.

## Screenshots

![Noct Dark desktop chat with a verified contact, a voice note and a photo stripped of metadata](docs/screenshots/desktop_chat_dark.png)

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/screenshots/mobile_chats_amoled.png" alt="AMOLED chat list" width="260"><br>Chats · AMOLED</td>
    <td align="center" width="33%"><img src="docs/screenshots/mobile_chat_amoled.png" alt="Mobile conversation with voice controls" width="260"><br>Voice messages</td>
    <td align="center" width="33%"><img src="docs/screenshots/encrypted_call.png" alt="Call with four verification emoji and a TURN route" width="260"><br>Call verification</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/stealth_calculator.png" alt="Calculator cover screen" width="260"><br>Calculator</td>
    <td align="center"><img src="docs/screenshots/security_settings.png" alt="Network, PIN and automatic erasure settings" width="260"><br>Security controls</td>
    <td>These Flutter captures use synthetic contacts, messages and call metrics. The chat photo is <a href="https://science.nasa.gov/resource/apollo-8s-iconic-earthrise/">Earthrise</a> by NASA/Bill Anders.<br><br><a href="client/test/screenshots.dart">Capture script</a></td>
  </tr>
</table>

## Current implementation

| Component | Behavior |
| --- | --- |
| Identity and messaging | Ed25519 and X25519 identities, hybrid PQXDH with ML-KEM-768, Double Ratchet, Sealed Sender and a persistent outbox |
| Local storage | A single 64 or 128 MiB vault with two profiles, Argon2id key wrapping and encrypted snapshots of in-memory SQLite |
| Relay | Signed login and proof of work, atomic prekey distribution, queued ciphertext for up to seven days and encrypted media for up to 48 hours |
| Transport | TLS 1.3 cover site, WebSocket and TURN on TCP 443, native uTLS profiles, optional ECH, signed bridge invitations and LAN delivery |
| Client services | Metadata-free PNG re-encoding, resumable encrypted chunks, ratcheted WebRTC signaling, relay-only ICE and Riverpod providers |

## Quick Start

1. Download a [v1.1.0 build](https://github.com/teri-farti/noct-Messenger/releases/tag/v1.1.0) and check it against `SHA256SUMS.txt`. Choose the APK for your device's ARM architecture. The unsigned iOS package requires signing before installation.
2. Get the private `client.noct` contents directly from your relay operator. Paste them during native setup, choose a local name and create a PIN. Without the configuration you can use local notes. The development address `94.249.171.83:443` requires both the access key and the trusted SPKI pin.
3. For an existing profile, open **Настройки → Сеть и Anti-DPI**, paste the configuration, select **Заполнить из конфигурации**, then **Применить и подключиться**. Use **Проверить подключение** to check the saved route, authenticated handshake and latency.
4. Exchange contact codes and compare the safety number through a separate trusted channel before sending a message.

A missing ECH configuration selects ordinary uTLS. A configured ECH handshake must succeed. Web clients require browser-trusted TLS. Relay-only calls require TURN credentials and a certificate trusted by WebRTC. The development IP pin applies to native messaging and does not configure WebRTC trust.

## Build and test

Install Go 1.26+, a cgo compiler, Flutter with Dart 3.13+, GNU Make and the tools listed in [Development](docs/DEVELOPMENT.md). From the repository root run

```sh
go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.10
dart pub global activate protoc_plugin 25.1.0
make lint test-all
python scripts/build_client.py web
```

The Makefile generates ignored protobuf bindings, builds the host library and relay, and runs analysis, Go race tests and Flutter tests. Run `make proto` first when building a module independently. Integration tests use temporary storage, a loopback server and a test backend for platform secure storage.

To test a provisioned relay, run `bash scripts/verify_connection.sh /private/path/client.noct` after building the host library. Two isolated Flutter testers register temporary identities, exchange encrypted messages, receipts and call signals, then reconnect and check for redelivery. This test publishes prekeys and sends synthetic traffic to the configured server.

For server and bridge configuration, see [Development](docs/DEVELOPMENT.md#relay-and-bridge). Keep the origin capability and client provisioning files private. Public deployment requires DNS, certificate provisioning, a configured TURN backend and external connectivity tests.

## Security boundaries

- The relay can observe authenticated identity keys, destination identifiers, connections and timing. Traffic padding and jitter cannot prevent correlation. Browser presets can differ from current browser fingerprints.
- Verify contact identities through another trusted channel. A compromised endpoint can read plaintext, PINs and session keys.
- The panic PIN destroys access to the primary profile. Automatic erasure policies require explicit enrollment and can cause irreversible data loss. Short PINs are vulnerable to offline guessing. Backups, flash storage, runtime copies and repeated disk images limit erasure and deniability.
- Scheduled local notes require an unlocked second profile. The app does not keep a PIN for unattended access.
- Browser extensions or modified web scripts can access data entered in the web client. Avoid entering live access keys into an untrusted build.

## Roadmap

- [x] Protobuf contracts, cryptographic core and single-file vault
- [x] Relay, TLS multiplexer and bridge node
- [x] Flutter transport, media and call services
- [x] Native runner packaging, live two-client messaging and reconnect diagnostics
- [x] Screenshot capture with synthetic data
- [ ] Physical device coverage and end-to-end calls between native clients
- [x] Opus audio pipeline, optional voice processing and UI sound pack
- [ ] Independent security audit and reproducible builds

## License

Distributed under the **AGPL-3.0** license. See [LICENSE](LICENSE) for details.
