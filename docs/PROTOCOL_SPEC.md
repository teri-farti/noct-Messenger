# Noct v1 draft

This is a Noct-specific design based on [PQXDH rev 3](https://signal.org/docs/specifications/pqxdh/). Independent review and interoperable test vectors are required before use.

## Record layer

Inside TLS 1.3, one binary WebSocket message carries exactly 4096 bytes. All fixed integers are unsigned big endian.

| Offset | Bytes | Value |
|---|---:|---|
|0|2|0x4e43|
|2|1|version 1|
|3|1|kind|
|4|2|protobuf length L, 0..4090|
|6|L|one raw proto3 message, no length prefix|
|6+L|4090-L|fresh random padding|

Kinds 0 empty cover (L=0), 1 PreKeyBundle, 2 SealedEnvelope, 3 MediaChunkUpload, 4 LocalMeshPacket, 5 PaddingJitterFrame. Require L>0 for 1..5. Reject wrong sizes, versions, kinds and invalid fields before dispatch. Limit encrypted media chunks to 3900 bytes. Split larger media before encryption. PaddingJitterFrame is a queue control message, never a recursive wrapper. TLS and TCP segmentation can change observed sizes.

Kind 6 carries RelayControl. The path is / followed by unpadded base64url of a 32-byte access capability. CHALLENGE supplies a fresh 32-byte id and difficulty in offset. LOGIN includes the 64-byte identity pair in id, Ed25519 signature over ASCII Noct/Auth/v1 || challenge || pair in proof and a uint64 counter such that SHA-256(challenge || pair || counter) has sufficient leading zero bits. READY returns the mailbox address. Publish signed bundles in increasing key ID order. LOOKUP by mailbox returns a bundle or MISSING. STORED confirms durable relay acceptance. RECEIVED acknowledges the authenticated recipient's delivery ID. Upload OFFSET is the next chunk index, FETCH requests an index, COMPLETE deletes the finished file after authenticated download. CONFIG returns serialized BridgeConfig in id.

## Session start

1. B publishes a bundle. Ed25519 and X25519 public keys are 32 bytes, signatures 64, ML-KEM-768 public keys 1184 and ciphertexts 1088 ([Go API](https://pkg.go.dev/crypto/mlkem)). Key IDs are nonzero uint32. Sign with identity_ed25519 over ASCII noct1 followed by type byte (1 signed, 2 last resort, 3 one-time KEM), identity_x25519, ID and public key. Bind optional one-time DH via type 4. Reject incomplete optional tuples, failed signatures and unconfirmed identity changes.
2. A generates fresh ephemeral E. Compute X25519 DH1=IKa×SPKb, DH2=E×IKb, DH3=E×SPKb and DH4=E×OPKb if present. Reject all-zero results. Encapsulate to B's one-time KEM if supplied, else the signed last resort. Never fall back on validation failure.
3. HKDF-SHA256 with 32 zero salt bytes, IKM = 32 bytes of FF || DH1 || DH2 || DH3 || optional DH4 || KEM secret and ASCII info Noct/PQXDH/v1 yields a 32-byte root. Carry E, sender identity keys, selected IDs, KEM type and ciphertext in PqxdhInitHeader inside the sealed body. Bind both verified identity pairs (A then B, Ed then DH), E, signed/DH/KEM IDs (zero for absent DH), type byte and KEM ciphertext as ordered fixed-width associated data for the first ratchet message. B reconstructs the root and consumes one-time keys atomically only on successful authenticated delivery. Reject replayed starts even for last-resort keys.
4. The initiator starts with a new ratchet key against B's signed prekey. Each DH step uses HKDF-SHA256 with the previous root as salt and Noct/Ratchet/v1 as info, yielding root and chain (32 bytes each). HMAC-SHA256 of single bytes 1 and 2 under the chain yields message and successor keys respectively. The 40-byte header is DH public key, previous send count and message number (uint32 each). Authenticate the full session AD followed by the header. Append 24-byte random nonce and XChaCha20-Poly1305 ciphertext with tag. Up to 512 skipped keys survive seven days.
5. Address is SHA-256 of Noct/Address/v1 followed by recipient Ed and DH public keys. Outer AD is Noct/Envelope/v1, address, 16-byte delivery ID, expiry in milliseconds (uint64) and a fresh X25519 public key. Derive a 32-byte key from ephemeral-to-recipient DH using HKDF-SHA256 with SHA-256 of AD as salt and Noct/Sealed/v1 as info. sealed_body contains ephemeral public key, 24-byte nonce, XChaCha20-Poly1305 ciphertext and tag. Plaintext contains Ed25519 signature over AD and remaining plaintext, sender pair, uint32 init length, serialized init and ratchet packet. Repeat the init until first reply. Trust comes from previously confirmed identity pairs. Simultaneous competing session starts are rejected. This design does not provide signature deniability.

## Delivery

Encode DecryptedPayload, ratchet encrypt, seal for recipient and enqueue by opaque delivery ID. Relay stores ciphertext until expiry or receipt. Retry the same envelope after reconnect. Before each outbox send, draw a uniform target of 150..1200 ms and wait for the integer average of one previous delay and three target delays. Initialize the previous delay to 650 ms.

The recipient authenticates, deduplicates by ID, commits ratchet and payload together, then sends RECEIVED over the authenticated relay session. A duplicate receives another receipt without reapplying effects. An optional encrypted DeliveryAck carries a read receipt. Honor SelfDestructSignal only from the authenticated author for that conversation. Destruction cannot recall copies.

## Media and calls

Decode the first image frame, apply orientation, rebuild from RGBA pixels and encode PNG allowing only IHDR, IDAT and IEND. Ignore the original filename. Use a random UUID as media_id and send the descriptor inside DecryptedPayload. For each file generate a new 32-byte key and random 16-byte nonce prefix. Encrypt up to 3884 bytes per chunk using XChaCha20-Poly1305. Append the 16-byte tag to the ciphertext. The nonce is nonce_prefix || uint64(index). Associated data is media_id || uint32(index) || uint32(total). Resume by zero-based chunk index with the same ciphertext. Never reuse the key and prefix for changed content. Client resume state lives in memory.

New VoiceMeta.OPUS attachments use a single Ogg Opus stream (RFC 7845), mono 16 kHz input, 20 ms packets, 312 samples of pre-skip on the 48 kHz granule clock. The final granule equals duration_ms × 48 + 312. The Noct subset uses one lacing value per packet and no continuation pages. Waveform_48 stores 48 unsigned levels. For compatibility, readers also accept the previous uint16 big-endian packet lengths without Ogg. Older readers cannot play the new container.

CallSignal travels inside the ratchet with a 16-byte call_id. OFFER and ANSWER carry 1..32 fragments of up to 1700 characters, indexed from zero. Reassemble before applying SDP. Buffer early ICE for the remote description. Relay-only mode uses iceTransportPolicy relay and a single [TURN URI](https://www.rfc-editor.org/rfc/rfc7065.html#section-3.1) of the form `turns:turn.example.org:443?transport=tcp`. Remove host and reflexive candidates and related addresses from outgoing signaling. The TURN host sees the connecting endpoint.

## TCP 443

Production ACME certificates require real DNS. The Go terminator supports h2 and http/1.1. WebSocket requires http/1.1. TURN uses dedicated SNI or stun.turn ALPN without SNI. Decrypted TURN bytes travel only on the private backend. [ECH](https://www.rfc-editor.org/rfc/rfc9849.html) uses the inner SNI for routing. Fail closed if required ECH is unavailable.

Exchange base64url-encoded BridgeProvisioning privately between clients. Its signed BridgeConfig contains access_key_sha256 instead of the origin access_key. Verify the issuer, expiry and SHA-256 of the separately provisioned 32-byte capability before connecting. Send only the uint16 length and BridgeInviteToken on the outer verified TLS socket. The issuer signs ASCII Noct/Invite/v1 || encoded_config || uint64 expiry milliseconds. After a single acceptance byte 1, start a separate TLS session to the origin within that stream. Authenticate the origin independently. Invitation expiry limits bridge redemption. The shared origin capability has its own lifecycle.

Development only, connect directly to 94.249.171.83:443 using a dedicated listener or isolated config without SNI routing. Trust only the provisioned self-signed leaf with matching IP SAN, validity and constant-time comparison of SHA-256(DER SubjectPublicKeyInfo) to the 32-byte out-of-band pin. Reject absent/mismatched pins. Never disable verification globally.

Allow 2200 ms for each native connection attempt. On transport timeout or reset shuffle unexpired verified invite endpoints and try each once. Stop on trust or pin failure. The first fallback can start within five seconds. Handshake success and end-to-end delay depend on network conditions. Reconnect with full jitter and an exponentially increasing upper bound from 1 to 60 seconds.
