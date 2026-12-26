package main

import "C"
import (
	"context"
	"net"
	"time"
	"unsafe"

	tls "github.com/refraction-networking/utls"
)

func profile(name string) (tls.ClientHelloID, bool) {
	switch name {
	case "chrome":
		return tls.HelloChrome_Auto, true
	case "firefox":
		return tls.HelloFirefox_Auto, true
	default:
		return tls.ClientHelloID{}, false
	}
}

// NoctProbeTLS verifies a TLS handshake with system roots. Inputs are borrowed.
// 0 success, 1 invalid argument, 2 connection error, 3 handshake failure.
//
//export NoctProbeTLS
func NoctProbeTLS(host, browser *C.char, ech *C.char, size C.int) C.int {
	if host == nil || browser == nil || size < 0 || size > 65537 || (ech == nil) != (size == 0) {
		return 1
	}
	name := C.GoString(host)
	id, ok := profile(C.GoString(browser))
	if !ok || name == "" || len(name) > 253 || net.ParseIP(name) != nil {
		return 1
	}
	cfg := &tls.Config{ServerName: name, MinVersion: tls.VersionTLS13}
	if size > 0 {
		cfg.EncryptedClientHelloConfigList = C.GoBytes(unsafe.Pointer(ech), size)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	raw, err := (&net.Dialer{}).DialContext(ctx, "tcp", net.JoinHostPort(name, "443"))
	if err != nil {
		return 2
	}
	defer raw.Close()
	conn := tls.UClient(raw, cfg, id)
	if conn.HandshakeContext(ctx) != nil || (size > 0 && !conn.ConnectionState().ECHAccepted) {
		return 3
	}
	return 0
}

func main() {}
