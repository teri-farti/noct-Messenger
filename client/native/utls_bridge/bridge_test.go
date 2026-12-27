package main

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	"google.golang.org/protobuf/proto"
)

func TestVerifiedWebSocket(t *testing.T) {
	server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, e := websocket.Accept(w, r, nil)
		if e != nil {
			return
		}
		defer ws.CloseNow()
		ws.Write(r.Context(), websocket.MessageBinary, make([]byte, 4096))
		ws.Read(r.Context())
	}))
	server.TLS = &tls.Config{MinVersion: tls.VersionTLS13}
	server.Config.ErrorLog = log.New(io.Discard, "", 0)
	server.StartTLS()
	defer server.Close()
	port, _ := strconv.Atoi(strings.Split(server.Listener.Addr().String(), ":")[1])
	pin := sha256.Sum256(server.Certificate().RawSubjectPublicKeyInfo)
	for _, browser := range []string{"chrome", "firefox"} {
		cfg := &pb.BridgeConfig{Host: "127.0.0.1", Port: uint32(port), UtlsProfile: browser, AccessKey: make([]byte, 32), PinnedSpkiSha256: pin[:]}
		ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
		ws, e := connect(ctx, cfg, "", nil)
		if e != nil {
			cancel()
			t.Fatalf("%s %v", browser, e)
		}
		_, data, e := ws.Read(ctx)
		ws.CloseNow()
		if e != nil || len(data) != 4096 {
			cancel()
			t.Fatal("failed frame read")
		}
		cfg.PinnedSpkiSha256 = make([]byte, 32)
		_, e = connect(ctx, cfg, "", nil)
		cancel()
		if e != errTrust {
			t.Fatal("accepted wrong pin")
		}
	}
}

func TestECH(t *testing.T) {
	key, e := ecdh.X25519().GenerateKey(rand.Reader)
	if e != nil {
		t.Fatal(e)
	}
	outer := "public.example.org"
	contents := append([]byte{1, 0, 32, 0, 32}, key.PublicKey().Bytes()...)
	contents = append(contents, 0, 4, 0, 1, 0, 1, 0, byte(len(outer)))
	contents = append(append(contents, outer...), 0, 0)
	cfg := append(binary.BigEndian.AppendUint16([]byte{0xfe, 0x0d}, uint16(len(contents))), contents...)
	list := append(binary.BigEndian.AppendUint16(nil, uint16(len(cfg))), cfg...)
	server := httptest.NewUnstartedServer(http.NotFoundHandler())
	server.Config.ErrorLog = log.New(io.Discard, "", 0)
	server.TLS = &tls.Config{MinVersion: tls.VersionTLS13, EncryptedClientHelloKeys: []tls.EncryptedClientHelloKey{{Config: cfg, PrivateKey: key.Bytes()}}}
	server.StartTLS()
	defer server.Close()
	roots := x509.NewCertPool()
	roots.AddCert(server.Certificate())
	for _, name := range []string{"chrome", "firefox"} {
		raw, e := net.DialTimeout("tcp", server.Listener.Addr().String(), time.Second)
		if e != nil {
			t.Fatal(e)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		_, e = verified(ctx, raw, "example.com", name, nil, list, roots)
		cancel()
		raw.Close()
		if e != nil {
			t.Errorf("%s ECH: %v", name, e)
		}
	}
}

func TestReconnectHandleOwnership(t *testing.T) {
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ws, err := websocket.Accept(w, r, nil)
		if err == nil {
			ws.CloseNow()
		}
	}))
	srv.TLS = &tls.Config{MinVersion: tls.VersionTLS13}
	srv.StartTLS()
	defer srv.Close()
	defer closeSockets()
	pin := sha256.Sum256(srv.Certificate().RawSubjectPublicKeyInfo)
	for j := range 64 {
		cfg := &pb.BridgeConfig{Host: "127.0.0.1", Port: uint32(srv.Listener.Addr().(*net.TCPAddr).Port), UtlsProfile: []string{"chrome", "firefox"}[j%2], AccessKey: make([]byte, 32), PinnedSpkiSha256: pin[:]}
		raw, err := proto.Marshal(cfg)
		if err != nil {
			t.Fatal(err)
		}
		result, err := socket(&request{Op: "connect", Data: raw})
		if err != nil {
			t.Fatal(err)
		}
		id := result.(int64)
		if j%2 == 0 {
			if _, err = socket(&request{Op: "read", Handle: id}); err == nil {
				t.Fatal("expected disconnect")
			}
		} else {
			closeSockets()
		}
		if _, ok := sockets.Load(id); ok {
			t.Fatal("retained disconnected handle")
		}
		if _, err = socket(&request{Op: "close", Handle: id}); err != nil {
			t.Fatal(err)
		}
	}
}
