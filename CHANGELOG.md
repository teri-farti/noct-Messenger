# Changelog

## [1.2.0] - 2026-12-30

### Chat keyboard shortcuts

- Press **Enter** or **Numpad Enter** to send a message. The on-screen keyboard now offers a Send action too.
- Press **Shift+Enter**, **Ctrl+Enter** or **Alt+Enter** to insert a new line at the cursor or replace the selected text.
- Shortcuts only apply while the message field has focus. Using Ctrl+Enter in search no longer sends a draft.

Verify downloads against `SHA256SUMS.txt`. The unsigned iOS package requires signing and provisioning.

## [1.1.0] - 2026-12-27

### Getting connected

- Paste the operator's private `client.noct` during setup to configure the relay, SPKI pin and access key together. A profile without a configuration stays local.
- Use **Проверить подключение** in network settings to check the authenticated session, route and latency. The connection indicator now waits for login. Interrupted requests stop promptly and transient timeouts trigger a retry.
- Native clients use uTLS when no ECH configuration is available. If ECH is provisioned, the handshake must accept it. The standard TLS fallback retains IP pinning.
- Two Flutter clients exercised registration, PQXDH, encrypted delivery, acknowledgements, call signaling and reconnect on the development relay. Relay-only WebRTC audio was tested separately with a trusted development certificate. Calls in the app require TURN credentials and a WebRTC-trusted certificate.

### Client fixes

- Check free space before creating the vault. Load the native library relative to the installed desktop application and bundle Windows Opus. Remove the unused SQLCipher plugin. Encrypted snapshots still use in-memory SQLite.
- Avoid an illegal CPU register read during first-time key setup on Android ARM64 when running under translation. Verified local enrollment and unlocking after a cold start on an Android 16 emulator.
- Release recording state after a microphone permission denial and show a manual entry option when the QR camera is unavailable.
- Preview a sent photo from the in-memory cache. Six [Flutter screenshots](https://github.com/teri-farti/noct-Messenger#screenshots) show synthetic conversations, call verification, security settings and the calculator.

### Downloads

- Android ARM64 and ARMv7 APKs for installation, plus an Android App Bundle for distribution.
- Windows x64 installer and portable ZIP. Linux amd64 and arm64 DEB and AppImage packages.
- macOS disk image with an ad hoc signature and no notarization. The unsigned iOS IPA requires signing and provisioning. The XCFramework contains the iOS native bridge.
- Web ZIP for HTTPS hosting. Browser TLS and storage have a [reduced threat model](https://github.com/teri-farti/noct-Messenger#security-boundaries).

Verify the downloaded files against `SHA256SUMS.txt`. Independent security review and testing on physical phones are still pending.
