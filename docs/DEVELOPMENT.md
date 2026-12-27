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

The hook scans staged snapshots locally and checks Go, Dart and proto formatting. Patterns are heuristic. Review the index before pushing. Use gofmt, dart format and clang-format --style=Google. Keep private files outside the checkout. Generated bindings are ignored. Generate them before building Go or Flutter directly. With grpcio-tools installed, use `make lint test-all PROTOC="python -m grpc_tools.protoc"` as an alternative to system protoc.

Native tests load build/libnoct.dll, libnoct.so or libnoct.dylib. The Makefile exports NOCT_LIBRARY and NOCT_SERVER as absolute paths and builds both for tests. The loopback relay also requires local port 8080. For manual checks run go test -race ./... in each Go module and flutter test and dart analyze from client with the same variables. Use a compiler supporting the Go race runtime.

The native entry uses path_provider for vault.bin. Exclude its directory from backups. Package the c-shared library alongside the host runner or use MODE=c-archive and link the symbols into the iOS host process. The repository includes native runners. Validate release signing, backup exclusions, permissions, secure storage entitlements and OS privacy behavior on each target. For browser sessions run python scripts/build_web_core.py after make proto, then node scripts/test_web_core.cjs and flutter build web from client (run the scripts from the repo root). Serve the complete build including the runtime directory. The worker uses Go WebAssembly with an in-memory SQL.js database. The build downloads SQL.js with a pinned digest.

## UI captures

From `client/`, run `flutter test --no-pub test/screenshots.dart` after generating the bindings and resolving Flutter dependencies. This opt-in test renders the app with synthetic data and fake call metrics. It writes the six PNG files under `docs/screenshots/`. It uses Segoe UI, Segoe UI Bold, Segoe UI Symbol and Segoe UI Emoji from the Windows Fonts directory. Set `NOCT_SCREEN_FONTS` to an alternate local directory containing these fonts. The photo fixture is [Earthrise by NASA/Bill Anders](https://science.nasa.gov/resource/apollo-8s-iconic-earthrise/).

## Relay and bridge

Run make proto first. Supply NOCT_ACCESS_KEY as a fresh 32-byte random capability in unpadded base64url. Keep it out of logs. Run the server from server/ or set NOCT_SITE to the HTML file. NOCT_DATA defaults to ./data. Health is loopback-only on port 8080. Selfsigned mode reuses the development key in NOCT_DATA and prints the SPKI pin at startup. Use only a pin provisioned out of band. Set NOCT_TLS_MODE=acme, NOCT_DOMAIN and NOCT_TURN_HOST with public DNS and TCP 443 for production. The operator must accept the ACME terms before enabling this mode.

Set NOCT_EXPORT_CONFIG=1 to export a standard Base64 BridgeConfig to NOCT_DATA/client.noct at startup. It includes the access key and available SPKI or ECH data. Transfer this file to the native client privately and enter its contents in the trusted configuration field. Never log or commit it. Protect existing copies even after disabling export. Redistribute the trusted pin if the development key is replaced.

Optional NOCT_ECH_CONFIG_FILE and NOCT_ECH_KEY_FILE must refer to a single binary X25519 ECHConfig and its raw private key. Use a public DNS name with a valid certificate. The client rejects combined IP pinning and ECH. Both files reload every minute. Rotate to a new config ID. The server keeps one previous key in memory for up to 24 hours, until the next rotation or until restart. CONFIG serves the current list after authentication. Refresh trusted bootstrap data separately when keys change.

Compose exposes the Go listener directly. The old HAProxy configuration is unused. Precreate /var/lib/noct writable by UID 65532. Set a filesystem limit with headroom above the logical media quota. Mount a private coturn configuration at /etc/noct/turn.conf based on deploy/turnserver.conf. Configure the actual realm, credentials, external address and firewall. Never expose the plaintext TURN backend. Test allocation and relay traffic from outside the network before deploying.

Run the bridge separately on another host, with its own writable NOCT_DATA directory, NOCT_BRIDGE_HOST for ACME, NOCT_ISSUER_ED25519 in standard base64 and NOCT_UPSTREAM set to the fixed origin on port 443. Each invitation is valid for at most seven days and one connection. Use a new invitation after disconnect.

## Native runners and device checks

Run make proto and flutter pub get first. Run Python scripts from the repository root. Generated libraries, toolchains and SDK paths stay local.

- Android requires NDK r28c. Run python scripts/build_android_core.py --ndk /path/to/ndk/28.2.13676358 before flutter build apk. Specify --abi x86_64 for an emulator-only build, then pass --target-platform android-x64 to Flutter. For arm64-v8a use android-arm64. The app ID is org.noct.noct. Use your release signing setup for distribution.
- iOS links build/libnoct.a from the repository root. Build it on macOS with a matching iOS c-archive compiler and SDK. Xcode compiles both AppIcon and Calculator. Verify the alternate icon and app-switcher shield on a physical device. macOS also needs libnoct.dylib and libopus.dylib embedded and signed in the app.
- Windows and Linux CMake package the desktop library from build/. Build it with make build-utls before the Flutter runner. Linux needs libopus.so.0.

Verify the operating system file picker with a nonzero lock delay. With immediate locking, a picker that backgrounds the app may require a new unlock. Test real cameras, audio routing, LAN discovery, delayed locking after suspension, screenshots, desktop shortcuts and frame times on budget devices. Never use an existing vault when testing deletion policies.
