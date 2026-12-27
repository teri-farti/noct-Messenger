# Noct

Noct is a Go and Flutter messenger under development. Clients create an identity on the device, verify contacts using a safety number and exchange encrypted messages through a relay. Registration requires no phone number or email.

**This implementation needs independent security review and device testing before sensitive use.** The protocol is specific to Noct. Read the [threat model](docs/ARCHITECTURE.md) and [wire specification](docs/PROTOCOL_SPEC.md) before deploying it.

## Current implementation

| Component | Behavior |
| --- | --- |
| Identity and messaging | Ed25519 and X25519 identities, hybrid PQXDH with ML-KEM-768, Double Ratchet, Sealed Sender and a persistent outbox |
| Local storage | A single 64 or 128 MiB vault with two profiles, Argon2id key wrapping and encrypted snapshots of in-memory SQLite |
| Relay | Signed login and proof of work, atomic prekey distribution, queued ciphertext for up to seven days and encrypted media for up to 48 hours |
| Transport | TLS 1.3 cover site, WebSocket and TURN on TCP 443, native uTLS profiles, optional ECH, signed bridge invitations and LAN delivery |
| Client services | Metadata-free PNG re-encoding, resumable encrypted chunks, ratcheted WebRTC signaling, relay-only ICE and Riverpod providers |

The native Flutter entry supports profile creation, notes, manual relay configuration, contact verification and text messaging. Media, calls, recording, proxies and local discovery are available as services. The web entry inspects configuration offline and warns about its reduced protection. Its WebSocket adapter relies on browser TLS. Native packaging and full feature screens remain in development.

## Build and test

Install Go 1.26+, a cgo compiler, Flutter with Dart 3.13+, GNU Make and the tools listed in [Development](docs/DEVELOPMENT.md). From the repository root run

```sh
go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.10
dart pub global activate protoc_plugin 25.1.0
make lint test-all
cd client
flutter build web
```

The Makefile generates ignored protobuf bindings, builds the host library and relay, and runs analysis, Go race tests and Flutter tests. Run `make proto` first when building a module independently. Integration tests use temporary storage, a loopback server and a test backend for platform secure storage.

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
- [ ] Native runner packaging, device tests and end-to-end call validation
- [x] Opus audio pipeline, optional voice processing and UI sound pack
- [ ] Independent security audit and reproducible builds

## License

Distributed under the **AGPL-3.0** license. See [LICENSE](LICENSE) for details.
