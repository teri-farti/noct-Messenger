# Noct engineering map

Read docs/ARCHITECTURE.md and docs/PROTOCOL_SPEC.md before changes. Planned interfaces below define ownership for future implementations.

- server/cmd/server and server/cmd/bridge are process entry points. server/internal/mux.Router selects TLS routes, transport.Transport exchanges records, obfuscation.Padder frames them, relay.Queue holds ciphertext, auth.Verifier checks credentials, media.Quota reserves bytes and storage.Store persists state.
- proto/ owns wire definitions, server/pkg/proto and client/lib/generated receive generated bindings.
- client/native/utls_bridge owns cgo. client/lib/core/{crypto,network,storage,audio,media,theme,widgets} owns shared code including Vault and Transport. client/lib/features/{onboarding,chats,calls,bridges,stealth,settings} owns UI.
- deploy/ targets Debian 13 Trixie, 2 vCPU, 4 GB RAM, 40 GB SSD. One TCP 443 ingress. scripts/ owns tooling. tests/{crypto,e2e,network_chaos,load} owns integration suites.

Never log IPs or keys. No server panic, fake implementations or silent crypto fallback. Never commit SSH passwords, private keys, live env files or vaults. No external SQLite journals. Web has lower assurances.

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
