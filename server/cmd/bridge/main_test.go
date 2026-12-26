package main

import (
	"bufio"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"github.com/teri-farti/noct-Messenger/server/internal/mux"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	bolt "go.etcd.io/bbolt"
	"google.golang.org/protobuf/proto"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestRedeem(t *testing.T) {
	db, e := bolt.Open(t.TempDir()+"/invites", 0600, nil)
	if e != nil {
		t.Fatal(e)
	}
	defer db.Close()
	pub, sk, _ := ed25519.GenerateKey(rand.Reader)
	host := "bridge.example.org"
	raw, _ := proto.Marshal(&pb.BridgeConfig{Host: host, Port: 443, InviteId: make([]byte, 16)})
	now := time.Now()
	expiry := uint64(now.Add(time.Hour).UnixMilli())
	signature := ed25519.Sign(sk, binary.BigEndian.AppendUint64(append([]byte("Noct/Invite/v1"), raw...), expiry))
	data, _ := proto.Marshal(&pb.BridgeInviteToken{EncodedConfig: raw, ExpiresUnixMs: expiry, SignatureEd25519: signature})
	if redeem(db, pub, host, data, now.Add(time.Hour)) == nil || redeem(db, pub, host, data, now) != nil || redeem(db, pub, host, data, now) == nil {
		t.Fatal("expiry or reuse")
	}
}

func TestNestedTLS(t *testing.T) {
	check := func(e error) {
		t.Helper()
		if e != nil {
			t.Fatal(e)
		}
	}
	upstream := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("inner")) }))
	defer upstream.Close()
	db, e := bolt.Open(t.TempDir()+"/invites", 0600, nil)
	check(e)
	defer db.Close()
	issuer, sk, e := ed25519.GenerateKey(rand.Reader)
	check(e)
	const host = "127.0.0.1"
	cert, _, e := mux.Development(net.ParseIP(host))
	check(e)
	listener, e := tls.Listen("tcp", host+":0", cert)
	check(e)
	defer listener.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	go func() {
		c, err := listener.Accept()
		if err == nil {
			serve(ctx, c, db, issuer, host, upstream.Listener.Addr().String())
		}
	}()
	raw, e := proto.Marshal(&pb.BridgeConfig{Host: host, Port: 443, InviteId: make([]byte, 16)})
	check(e)
	expiry := uint64(time.Now().Add(time.Minute).UnixMilli())
	sig := ed25519.Sign(sk, binary.BigEndian.AppendUint64(append([]byte("Noct/Invite/v1"), raw...), expiry))
	data, e := proto.Marshal(&pb.BridgeInviteToken{EncodedConfig: raw, ExpiresUnixMs: expiry, SignatureEd25519: sig})
	check(e)
	roots := x509.NewCertPool()
	roots.AddCert(cert.Certificates[0].Leaf)
	outer, e := tls.Dial("tcp", listener.Addr().String(), &tls.Config{RootCAs: roots, MinVersion: tls.VersionTLS13})
	check(e)
	defer outer.Close()
	check(outer.SetDeadline(time.Now().Add(4 * time.Second)))
	_, e = outer.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(data))), data...))
	check(e)
	var accepted [1]byte
	_, e = io.ReadFull(outer, accepted[:])
	check(e)
	if accepted[0] != 1 {
		t.Fatal("invite rejected")
	}
	originRoots := x509.NewCertPool()
	originRoots.AddCert(upstream.Certificate())
	inner := tls.Client(outer, &tls.Config{RootCAs: originRoots, ServerName: host, MinVersion: tls.VersionTLS13})
	check(inner.HandshakeContext(ctx))
	_, e = io.WriteString(inner, "GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
	check(e)
	response, e := http.ReadResponse(bufio.NewReader(inner), nil)
	check(e)
	defer response.Body.Close()
	got, e := io.ReadAll(response.Body)
	check(e)
	if string(got) != "inner" {
		t.Fatal("incorrect origin response")
	}
}
