# Development

Use Go 1.26+ with cgo and a C compiler, Flutter with Dart 3.13+, GNU Make, POSIX sh and coreutils, Python 3 (python), clang-format, protoc and the two plugins below. On Windows include Git for Windows bin and usr/bin, the Dart SDK bin containing dart.exe and the compiler in PATH. Put Go and Dart executable cache directories on PATH.

```sh
go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.10
dart pub global activate protoc_plugin 25.1.0
sh scripts/install-hooks.sh
make proto
make build-utls
make lint test-all
```

The hook scans staged snapshots locally and checks Go, Dart and proto formatting. Patterns are heuristic. Review the index before pushing. Use gofmt, dart format and clang-format --style=Google. Keep private files outside the checkout. Generated bindings are ignored. Generate them before building Go or Flutter directly. The Go server manifest reserves WebSocket and bbolt for the relay phase.

Native tests load build/libnoct.dll, libnoct.so or libnoct.dylib. Set NOCT_LIBRARY to an absolute path after building. Run go test -race ./... in each Go module. Run flutter test and dart analyze from client. Use a compiler supporting the Go race runtime.

## Relay and bridge

Run make proto first. Supply NOCT_ACCESS_KEY as a fresh 32-byte random capability in unpadded base64url. Keep it out of logs. Run the server from server/ or set NOCT_SITE to the HTML file. NOCT_DATA defaults to ./data. Health is loopback-only on port 8080. Selfsigned mode prints a new SPKI pin each start. Use only a pin provisioned out of band. Set NOCT_TLS_MODE=acme, NOCT_DOMAIN and NOCT_TURN_HOST with public DNS and TCP 443 for production. The operator must accept the ACME terms before enabling this mode.

Optional NOCT_ECH_CONFIG_FILE and NOCT_ECH_KEY_FILE must refer to a single binary X25519 ECHConfig and its raw private key. Both reload every minute. Keep the public cover name on a valid certificate. Config distribution after login does not bootstrap ECH trust.

Compose exposes the Go listener directly. The old HAProxy configuration is unused. Precreate /var/lib/noct writable by UID 65532. Set a filesystem limit with headroom above the logical media quota. Mount a private coturn configuration at /etc/noct/secrets/turn/turnserver.conf based on deploy/turnserver.conf. Configure the actual realm, credentials, external address and firewall. Never expose the plaintext TURN backend. Test allocation and relay traffic from outside the network before deploying.

Run the bridge separately on another host, with its own writable NOCT_DATA directory, NOCT_BRIDGE_HOST for ACME, NOCT_ISSUER_ED25519 in standard base64 and NOCT_UPSTREAM set to the fixed origin on port 443. Each invitation is valid for at most seven days and one connection. Use a new invitation after disconnect.
