# Development

Use Go 1.24+ with cgo and a C compiler, Flutter with Dart 3.13+, GNU Make, POSIX sh and coreutils, Python 3 (python), clang-format, protoc and the two plugins below. On Windows include Git for Windows bin and usr/bin, the Dart SDK bin containing dart.exe and the compiler in PATH. Put Go and Dart executable cache directories on PATH.

```sh
go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.10
dart pub global activate protoc_plugin 25.1.0
sh scripts/install-hooks.sh
make proto
make build-utls
make lint test-all
```

The hook scans staged snapshots locally and checks Go, Dart and proto formatting. Patterns are heuristic. Review the index before pushing. Use gofmt, dart format and clang-format --style=Google. Keep private files outside the checkout. Generated bindings are ignored. Generate them before building Go or Flutter directly. The Go server manifest reserves WebSocket and bbolt for the relay phase.

- make server-run serves GET /healthz on 127.0.0.1:8080. The relay is not implemented.
- make client-run launches the offline Base64 BridgeConfig inspector on Flutter web-server. Platform runners and native Flutter bindings are future work.
- make build-utls writes the shared library and C header to build/. Use MODE=c-archive for static linking. NoctProbeTLS accepts NUL-terminated DNS host and lowercase chrome or firefox, followed by ECH bytes and length (NULL and zero to omit). It connects on 443 with system trust and returns only a status. No IP pinning path yet.
- make clean removes generated output. The schema compiler may be overridden with PROTOC="python -m grpc_tools.protoc".

## Deployment template

Do not expose this development stack publicly. Generate Go bindings first. Supply NOCT_DOMAIN and configure the TURN realm, authenticated users, peer restrictions, external IP and relay firewall before use. Each service needs its own /etc/noct/secrets/{relay,turn,cover} directory containing the corresponding name.crt and name.key readable by its container user. Include bridge DNS on the relay certificate because the TCP bridge passes TLS through. Provision certificates externally. ACME automation, ECH termination, media quotas and authenticated messaging remain pending. Only the health endpoint is implemented behind the relay route. The example env lists planned settings, some of which are not consumed yet.
