package mux

import (
	"context"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"net"
	"net/http"
	"testing"
	"time"

	"github.com/pion/turn/v5"
)

// A full authenticated allocation and UDP round trip, with the TURN TCP
// listener accessible to the client only through Router's TLS endpoint.
func TestTURNAllocation(t *testing.T) {
	check := func(e error) {
		t.Helper()
		if e != nil {
			t.Fatal(e)
		}
	}
	const loopback = "127.0.0.1"
	const realm = "noct.test"
	ip := net.ParseIP(loopback)
	bind := func() net.Listener {
		ln, e := net.Listen("tcp4", loopback+":0")
		check(e)
		t.Cleanup(func() { ln.Close() })
		return ln
	}
	front, back := bind(), bind()
	pass := rand.Text()
	srv, e := turn.NewServer(turn.ServerConfig{Realm: realm,
		AuthHandler: func(r *turn.RequestAttributes) (string, []byte, bool) {
			return r.Username, turn.GenerateAuthKey(r.Username, realm, pass), r.Username == "loopback" && r.Realm == realm
		},
		ListenerConfigs: []turn.ListenerConfig{{Listener: back, RelayAddressGenerator: &turn.RelayAddressGeneratorStatic{RelayAddress: ip, Address: loopback}}},
	})
	check(e)
	defer srv.Close()
	cfg, _, e := Development(ip)
	check(e)
	router := Router{TLS: cfg, TURNAddress: back.Addr().String(), Handler: http.NotFoundHandler()}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	done := make(chan error, 1)
	go func() { done <- router.Serve(ctx, front) }()
	defer func() { cancel(); check(<-done) }()
	pool := x509.NewCertPool()
	pool.AddCert(cfg.Certificates[0].Leaf)
	c, e := tls.DialWithDialer(&net.Dialer{Timeout: 3 * time.Second}, "tcp", front.Addr().String(), &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS13, NextProtos: []string{"stun.turn"}})
	check(e)
	defer c.Close()
	check(c.SetDeadline(time.Now().Add(6 * time.Second)))
	client, e := turn.NewClient(&turn.ClientConfig{TURNServerAddr: front.Addr().String(), Conn: turn.NewSTUNConn(c), Realm: realm, Username: "loopback", Password: pass, RTO: 100 * time.Millisecond})
	check(e)
	defer client.Close()
	check(client.Listen())
	relayed, e := client.Allocate()
	check(e)
	defer relayed.Close()
	peer, e := net.ListenPacket("udp4", loopback+":0")
	check(e)
	defer peer.Close()
	deadline := time.Now().Add(3 * time.Second)
	check(peer.SetDeadline(deadline))
	check(relayed.SetReadDeadline(deadline))
	_, e = relayed.WriteTo([]byte("voice"), peer.LocalAddr())
	check(e)
	buf := make([]byte, 128)
	n, from, e := peer.ReadFrom(buf)
	check(e)
	if string(buf[:n]) != "voice" || from.String() != relayed.LocalAddr().String() {
		t.Fatal("unexpected origin")
	}
	_, e = peer.WriteTo([]byte("answer"), from)
	check(e)
	n, _, e = relayed.ReadFrom(buf)
	check(e)
	if string(buf[:n]) != "answer" {
		t.Fatal("unexpected return data")
	}
}
