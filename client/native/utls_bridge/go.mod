module github.com/teri-farti/noct-Messenger/client/native/utls_bridge

go 1.26.0

require github.com/refraction-networking/utls v1.8.2

require (
	github.com/coder/websocket v1.8.14
	github.com/mattn/go-sqlite3 v1.14.55
	golang.org/x/net v0.65.0
	google.golang.org/protobuf v1.36.10
)

require (
	github.com/andybalholm/brotli v1.0.6 // indirect
	github.com/klauspost/compress v1.17.4 // indirect
	github.com/teri-farti/noct-Messenger/server v0.0.0
	golang.org/x/crypto v0.62.0
	golang.org/x/sys v0.51.0 // indirect
)

replace github.com/teri-farti/noct-Messenger/server => ../../../server
