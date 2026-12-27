# Noct engineering map

Read docs/ARCHITECTURE.md and docs/PROTOCOL_SPEC.md before changes. The implementation is under review and has no independent security audit.

## Client keys and storage

The Go 1.26+ cgo module in client/native/utls_bridge/core owns the private keys, signed prekey pools, hybrid handshake, ratchet and envelope authentication. It imports server/pkg/keyset and the generated public wire types via a local module replacement. Generate bindings before compiling. Dart invokes the library from isolates. Provide NOCT_LIBRARY as an absolute shared library path for host tests. Run client/test/native_test.dart for the tests/crypto suite. The tests use temporary directories and an in-memory secure storage plugin backend.

VaultContainer creates one 64 or 128 MiB vault.bin in an existing private directory. Use one process and one mounted profile at a time. SQLite runs entirely in memory. Two alternating, authenticated snapshots per profile replace the proposed custom VFS. Each snapshot holds just under one quarter of the file. The 48-byte encrypted wrapped key has a separate salt and nonce. A write failure locks the database. Test crash recovery on each device before release. Multiple disk images, OS backups, flash remapping and managed memory copies preclude guarantees of deniability or erasure.

Call startup before unlock. Enrollment binds the container to platform secure storage. Attempt and inactivity policies are opt-in. The panic PIN destroys only the primary key wrap and opens the other profile. No primary master key is stored in the OS keychain. Large clock jumps defer expiration until confirmed. The decoy timer requires an authorized decoy session and stops on lock or an error. Secure storage rollback and offline PIN guessing remain possible.

- server/cmd/server and server/cmd/bridge are process entry points. server/internal/mux.Router selects TLS routes, transport.Server handles application records, relay tracks active sessions and storage.Store persists encrypted mailboxes. See auth, media and obfuscation for admission, temporary uploads and framing.
- proto/ owns wire definitions, server/pkg/proto and client/lib/generated receive generated bindings.
- client/native/utls_bridge owns cgo. client/lib/core/{crypto,network,storage,audio,media,theme,widgets} owns shared code including Vault and Transport. client/lib/features/{onboarding,chats,calls,bridges,stealth,settings} owns UI.
- deploy/ targets Debian 13 Trixie, 2 vCPU, 4 GB RAM, 40 GB SSD. One TCP 443 ingress. scripts/ owns tooling. tests/{crypto,e2e,network_chaos,load} owns integration suites.

Never log IPs or keys. No server panic, fake implementations or silent crypto fallback. Never commit SSH passwords, private keys, live env files or vaults. No external SQLite journals. Web has lower assurances.

## Relay

The Go server terminates TLS 1.3, serves HTTP/2, upgrades authenticated WebSocket paths and forwards TURN to a private TCP listener. See DEVELOPMENT for configuration. Media charges include per-record overhead. Enforce a host volume quota as bbolt retains free pages. The relay sees recipient tokens, authenticated connection identities and timing. It has no client private keys. A separate bridge redeems signed, single-use invitations before tunneling nested TLS to a fixed upstream.

The schema adds RelayControl and BridgeConfig fields access_key, invite_id, upstream and upstream_spki_sha256. Regenerate both languages. Login signatures cover the server nonce and both identity keys. Mailbox receipt is independent of encrypted read receipts. Storage tests cover concurrent prekey consumption, quota and expiry. Loopback tests exercise HTTP/2, TURN TCP forwarding, WebSocket challenge, delivery and ACK.

## Client runtime

Native Dart runs NoctInvoke in isolates and releases responses with NoctFree. Each operation carries a mount generation. Lock invalidates outstanding work and closes native sockets. The native entry uses the application support directory and exposes enrollment, notes, manual contact verification and text messaging. The browser build supports an ephemeral profile, an offline configuration inspector and a reduced protection warning. Its WebSocket adapter cannot enforce custom pins, ECH or proxy settings.

MessageEngine serializes delivery via JitteredOutbox. Commit outgoing ratchet state and pending_outbox together. Retry sealed records by delivery ID. Confirm relay receipt after local persistence. Read receipts are opt-in. BridgeManager tries verified invitations on connection failure. Keep BridgeProvisioning private. Forward only its signed BridgeInviteToken to the bridge. ECH targets the inner origin on bridged routes. The uTLS presets use HTTP/1.1 for WebSocket and do not guarantee an exact match to current browsers.

client/lib/providers.dart owns profile, route, contact, message, media, LAN discovery, WebRTC and recording dependencies. The media and call engines are mounted by the chat and call screens. Test permissions and routing on each device. LocalMesh uses single-hop TCP and DNS-SD discovery. Always pass received envelopes through authenticated message processing. Read docs/PROTOCOL_SPEC.md for chunk and signaling formats.

## Build and verification

Run make lint test-all from the root with a working cgo compiler. It regenerates bindings, builds the host library and relay, then runs the Go race and Flutter tests. See docs/DEVELOPMENT.md. client/test/transport_test.dart launches a loopback relay with fresh keys, checks offline delivery and resumes encrypted uploads. The Go tests cover ECH negotiation and rotation, bridge redemption, nested TLS and TURN allocation through the mux. Device builds, public ACME, live coturn calls, multicast across devices and independent review are separate release checks.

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
- CallSignal — call_id, sdp, ice_candidate, force_turn_443, kind, sdp_mid, sdp_mline_index, part, parts
- BridgeConfig — host, port, ech_config_list, utls_profile, sni_cover, pinned_spki_sha256, access_key, invite_id, upstream, upstream_spki_sha256, access_key_sha256
- BridgeInviteToken — encoded_config, expires_unix_ms, signature_ed25519
- BridgeProvisioning — invite, access_key
- RelayControl — op, id, offset, proof, counter
- LocalMeshPacket — packet_id, hops_left, sealed_envelope
- PaddingJitterFrame — delay_ms, padding

## UI foundations

NoctTheme caches the dark, black and light palettes. LayoutSize switches at 720 and 1080 logical pixels. Keep animated surfaces local to repaint boundaries and honor reduced motion. SafetyGridWidget is a visual aid. Compare the full native safety number out of band. The web banner uses the conditional transport flag and links to GitHub releases.

Run python scripts/generate_assets.py with resvg-py and Pillow to rebuild the launcher PNGs, multi-resolution ICOs and web icons from assets/vectors. Run flutter test test/graphics_test.dart in client for a widget smoke test. Measure frame times in profile mode on target hardware.

## Adaptive messenger

NativeEntry owns a separate Navigator and ScaffoldMessenger per unlock. HomeShell drives real providers, listens to authenticated relay and LAN events and owns keyboard shortcuts. The Web entry creates a temporary Go WASM worker and terminates it at logout. It cannot mount a native vault. Run python scripts/build_web_core.py after binding generation and node scripts/test_web_core.cjs before packaging the Web client.

Touch samples optionally supplement the native RNG during enrollment. Absent secondary PINs use random setup credentials retained only inside the encrypted primary profile until assignment. StagePIN checks the previous slot PIN without mounting it. Secure storage holds both possible bindings during replacement. A torn write within a wrap can still damage it. Profile preferences, verified contacts and TURN credentials live inside the mounted snapshot. Shell choices live in platform storage. The note scheduler can be changed inside an authorized second session. A sequence cursor reads 50 messages per page, including expiry. An accepted IP endpoint needs a trusted SPKI pin. Signed bridge invitations are single use and held in session memory only.

Re-encode images before preview. The relay removes completed downloads. The open chat keeps at most four attachments in RAM. Device media pickers have their own cache lifetimes.

## Voice and calls

VoiceRecorderEngine requests platform NS, AGC and AEC for a 16 kHz mono stream (support depends on device), meters at 60 Hz and caps input at 120 seconds. Voice analysis uses energy VAD with 60 ms margins and 48 RMS bins. Tap the equalizer to mask or hold to adjust independent pitch and formant ratios. Native DSP runs in an isolate, warps the smoothed spectral envelope and uses resampling plus WSOLA to preserve duration. Web uses the main thread. Never promise speaker anonymity or perfect intelligibility. Test with consenting speakers before deployment.

VoiceCodec writes Ogg Opus at 20 kb/s CBR on native and a 20 kb/s ceiling on Web. It still reads the old length-prefixed packets. Linux and macOS require libopus. Audio goes from authenticated Download to a memory WAV and SoLoud loadMem. Never use a temporary media file. Wipe owned PCM and release mixer sources on disposal. The OS, managed copies and plugin buffers are outside secureZero's control. Recheck storage traces on each platform.

VoicePlayerEngine advances through adjacent timeline entries, with speech time stretching and mobile proximity routing. CallAudioConfig sets the WebRTC communication session before opening the microphone and tunes audio Opus only. RTCP remote loss controls 24/16/12 kb/s sender caps when supported. Keep relay-only filtering after SDP tuning. Run flutter test test/voice_dsp_test.dart test/call_audio_test.dart test/profile_data_test.dart. Verify live TURN/443, Bluetooth permissions, route changes, screen blanking and focus recovery on hardware.

## UI sounds and haptics

Rebuild the eight original cues with `python scripts/generate_noct_sounds.py` (numpy, scipy, imageio-ffmpeg). The script pipes synthetic PCM through libopus, decodes each result, checks peaks, duration, seam and strict decimal byte budgets. Keep the 16 kHz mono, 20 ms frames and 312-sample pre-skip compatible with the in-memory decoder. Run `flutter test test/ui_sound_test.dart` for asset and feedback checks.

Each profile owns a UiSoundEngine. Only the unlocked primary profile preloads cues. Android uses separate static notification AudioTracks, other platforms use SoLoud memory sources. Ringer mode and interruption filter gate Android feedback. iOS uses the ambient category for Ring/Silent and system haptic policy. Desktop and web rely on output mute. Measure actual warm latency on devices, including wired and Bluetooth outputs. On Windows or Linux with an output device, run `flutter test tool/mixer_probe_test.dart` for muted warm dispatch, seeking and chained playback. This measures software dispatch only. The generator and host tests do not establish acoustic latency.

Use authenticated text/media events only. Background means another chat or page while unlocked. Hiding or locking cancels sounds, ringtone and delayed haptics. Closing the engine is permanent. A decoy emits nothing and the calculator has a separate local selection click only. The shared quiet toggle persists with shell settings. Never use global notification callbacks outside the session gate.

## Lock, graphics and platform entry points

NativeEntry calls VaultContainer.startup before showing a lock screen. Both lock screens call the same unlock method and persistent PanicController. The calculator only submits a bare 6–32 digit string followed by equals. Such an entry counts toward Auto-Panic even when entered as a number. Arithmetic expressions do not. New PINs are numeric. Change legacy text codes before enabling calculator mode. Ctrl/Cmd+L selects the calculator for the current lock. A persisted shell preference controls subsequent launches.

The foreground curtain hides content immediately. The delayed lock rechecks elapsed time on resume, removes the nested navigator, invalidates the mount and stops services. Android uses FLAG_SECURE and two launcher aliases. UIKit uses a scene cover and alternate icons. iOS keeps the bundle display name. Covering previews does not guarantee screenshot prevention. See DEVELOPMENT for build steps and device checks.

VoiceWaveform renders 48 levels and supports pointer and accessibility seeking. QrCardWidget sends long ECH invitations in indexed parts. The scanner reassembles them before signature and expiry verification. Tests in client/test/stealth_test.dart exercise a temporary native vault, calculator, shuffled keypad, foreground transitions, waveform and QR reassembly.
