# Noct engineering map

Read docs/ARCHITECTURE.md and docs/PROTOCOL_SPEC.md before changes. Planned interfaces below define ownership for future implementations.

- server/cmd/server and server/cmd/bridge are process entry points. server/internal/mux.Router selects TLS routes, transport.Transport exchanges records, obfuscation.Padder frames them, relay.Queue holds ciphertext, auth.Verifier checks credentials, media.Quota reserves bytes and storage.Store persists state.
- proto/ owns wire definitions, server/pkg/proto and client/lib/generated receive generated bindings.
- client/native/utls_bridge owns cgo. client/lib/core/{crypto,network,storage,audio,media,theme,widgets} owns shared code including Vault and Transport. client/lib/features/{onboarding,chats,calls,bridges,stealth,settings} owns UI.
- deploy/ targets Debian 13 Trixie, 2 vCPU, 4 GB RAM, 40 GB SSD. One TCP 443 ingress. scripts/ owns tooling. tests/{crypto,e2e,network_chaos,load} owns integration suites.

Never log IPs or keys. No server panic, fake implementations or silent crypto fallback. Never commit SSH passwords, private keys, live env files or vaults. No external SQLite journals. Web has lower assurances.
