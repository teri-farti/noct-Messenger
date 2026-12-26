# Noct engineering map

Read docs/ARCHITECTURE.md and docs/PROTOCOL_SPEC.md before changes. The implementation is under review and has no independent security audit.

## Client keys and storage

The Go 1.26+ cgo module in client/native/utls_bridge/core owns the private keys, signed prekey pools, hybrid handshake, ratchet and envelope authentication. It imports server/pkg/keyset and the generated public wire types via a local module replacement. Generate bindings before compiling. Dart invokes the library from isolates. Provide NOCT_LIBRARY as an absolute shared library path for host tests. Run client/test/native_test.dart for the tests/crypto suite. The tests use temporary directories and an in-memory secure storage plugin backend.

VaultContainer creates one 64 or 128 MiB vault.bin in an existing private directory. Use one process and one mounted profile at a time. SQLite runs entirely in memory. Two alternating, authenticated snapshots per profile replace the proposed custom VFS. Each snapshot holds just under one quarter of the file. The 48-byte encrypted wrapped key has a separate salt and nonce. A write failure locks the database. Test crash recovery on each device before release. Multiple disk images, OS backups, flash remapping and managed memory copies preclude guarantees of deniability or erasure.

Call startup before unlock. Enrollment binds the container to platform secure storage. Attempt and inactivity policies are opt-in. The panic PIN destroys only the primary key wrap and opens the other profile. No primary master key is stored in the OS keychain. Large clock jumps defer expiration until confirmed. The decoy timer requires an authorized decoy session and stops on lock or an error. Secure storage rollback and offline PIN guessing remain possible.

- server/cmd/server and server/cmd/bridge are process entry points. server/internal/mux.Router selects TLS routes, transport.Transport exchanges records, obfuscation.Padder frames them, relay.Queue holds ciphertext, auth.Verifier checks credentials, media.Quota reserves bytes and storage.Store persists state.
- proto/ owns wire definitions, server/pkg/proto and client/lib/generated receive generated bindings.
- client/native/utls_bridge owns cgo. client/lib/core/{crypto,network,storage,audio,media,theme,widgets} owns shared code including Vault and Transport. client/lib/features/{onboarding,chats,calls,bridges,stealth,settings} owns UI.
- deploy/ targets Debian 13 Trixie, 2 vCPU, 4 GB RAM, 40 GB SSD. One TCP 443 ingress. scripts/ owns tooling. tests/{crypto,e2e,network_chaos,load} owns integration suites.

Never log IPs or keys. No server panic, fake implementations or silent crypto fallback. Never commit SSH passwords, private keys, live env files or vaults. No external SQLite journals. Web has lower assurances.

## Relay

The Go server terminates TLS 1.3, serves HTTP/2, upgrades authenticated WebSocket paths and forwards TURN to a private TCP listener. See DEVELOPMENT for configuration. Media charges include per-record overhead. Enforce a host volume quota as bbolt retains free pages. The relay sees recipient tokens, authenticated connection identities and timing. It has no client private keys. A separate bridge redeems signed, single-use invitations before tunneling nested TLS to a fixed upstream.

The schema adds RelayControl and BridgeConfig fields access_key, invite_id, upstream and upstream_spki_sha256. Regenerate both languages. Login signatures cover the server nonce and both identity keys. Mailbox receipt is independent of encrypted read receipts. Storage tests cover concurrent prekey consumption, quota and expiry. Loopback tests exercise HTTP/2, TURN TCP forwarding, WebSocket challenge, delivery and ACK.

## Build and verification

Run make proto, make build-utls, make server-run, make client-run, make lint, make test-all and make clean. See docs/DEVELOPMENT.md. Implemented entry points include server/internal/auth.ValidateBundle and client/native/utls_bridge.NoctProbeTLS.

## Wire field index

- PreKeyBundle — identity_ed25519, identity_x25519, signed_prekey_x25519, signed_prekey_sig, one_time_prekey_x25519, pq_last_resort_kem768_pub, pq_last_resort_sig, pq_one_time_kem768_pub, pq_one_time_sig, signed_prekey_id, one_time_prekey_id, pq_last_resort_id, pq_one_time_id, one_time_prekey_sig
- PqxdhInitHeader — identity_ed25519, identity_x25519, ephemeral_x25519, pq_kem768_ciphertext, signed_prekey_id, one_time_prekey_id, pq_prekey_id, pq_one_time
- SealedEnvelope — recipient_token, delivery_id, sealed_body, expires_unix_ms
- DecryptedPayload — message_id, sent_unix_ms, text, media, call, ack, destruct
- DeliveryAck — delivery_id
- SelfDestructSignal — message_id
- MediaChunkUpload — media_id, index, total, ciphertext
- MediaKeyDescriptor — media_id, key, nonce_prefix, metadata_stripped, voice
- VoiceMeta — duration_ms, waveform_48, codec, voice_anonymized
- CallSignal — call_id, sdp, ice_candidate, force_turn_443, kind, sdp_mid, sdp_mline_index
- BridgeConfig — host, port, ech_config_list, utls_profile, sni_cover, pinned_spki_sha256
- BridgeInviteToken — encoded_config, expires_unix_ms, signature_ed25519
- LocalMeshPacket — packet_id, hops_left, sealed_envelope
- PaddingJitterFrame — delay_ms, padding
