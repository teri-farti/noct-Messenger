//go:build noctload

package transport

import (
	"context"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"

	"github.com/pion/turn/v5"
	"github.com/teri-farti/noct-Messenger/server/internal/auth"
	"github.com/teri-farti/noct-Messenger/server/internal/mux"
	"github.com/teri-farti/noct-Messenger/server/internal/storage"
)

// Exercise chat and a TURN allocation on the same TLS listener. Only the
// client source address is shaped by the isolated Docker test.
func TestChatAndTURN(t *testing.T) {
	check := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	serverIP := net.ParseIP("127.0.0.1")
	clientIP := net.ParseIP("127.0.0.2")
	if runtime.GOOS != "linux" {
		clientIP = serverIP
	}
	dial := &net.Dialer{LocalAddr: &net.TCPAddr{IP: clientIP}, Timeout: 15 * time.Second}
	front, err := net.Listen("tcp4", "127.0.0.1:443")
	if err != nil && os.Getenv("NOCT_NETEM") == "" {
		front, err = net.Listen("tcp4", "127.0.0.1:0")
	}
	check(err)
	defer front.Close()
	back, err := net.Listen("tcp4", "127.0.0.1:0")
	check(err)
	defer back.Close()
	if os.Getenv("NOCT_NETEM") != "" {
		if unexpected, e := dial.Dial("tcp4", back.Addr().String()); e == nil {
			unexpected.Close()
			t.Fatal("TURN backend reachable directly")
		}
	}
	const realm = "noct.test"
	pass := rand.Text()
	backend, err := turn.NewServer(turn.ServerConfig{Realm: realm,
		AuthHandler: func(r *turn.RequestAttributes) (string, []byte, bool) {
			return r.Username, turn.GenerateAuthKey(r.Username, realm, pass), r.Username == "loopback" && r.Realm == realm
		},
		ListenerConfigs: []turn.ListenerConfig{{Listener: back, RelayAddressGenerator: &turn.RelayAddressGeneratorStatic{RelayAddress: serverIP, Address: "127.0.0.1"}}},
	})
	check(err)
	defer backend.Close()
	cfg, _, err := mux.Development(serverIP)
	check(err)
	db, err := storage.Open(filepath.Join(t.TempDir(), "relay.db"))
	check(err)
	defer db.DB.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	srv := &Server{Context: ctx, Path: "/" + rand.Text() + rand.Text(), Store: db, Admission: auth.NewBucket(10, 10), Difficulty: 4}
	r := mux.Router{TLS: cfg, TURNAddress: back.Addr().String(), Handler: srv}
	done := make(chan error, 1)
	go func() { done <- r.Serve(ctx, front) }()
	defer func() { cancel(); check(<-done) }()
	pool := x509.NewCertPool()
	pool.AddCert(cfg.Certificates[0].Leaf)
	c, err := tls.DialWithDialer(dial, "tcp4", front.Addr().String(), &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS13, NextProtos: []string{"stun.turn"}})
	check(err)
	defer c.Close()
	client, err := turn.NewClient(&turn.ClientConfig{TURNServerAddr: front.Addr().String(), Conn: turn.NewSTUNConn(c), Realm: realm, Username: "loopback", Password: pass, RTO: time.Second})
	check(err)
	defer client.Close()
	check(client.Listen())
	relayed, err := client.Allocate()
	check(err)
	defer relayed.Close()
	httpClient := &http.Client{Transport: &http.Transport{DialContext: dial.DialContext, TLSClientConfig: &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS13}}}
	chat, err := openLocal(ctx, httpClient, endpoint{Port: front.Addr().(*net.TCPAddr).Port, Path: srv.Path})
	check(err)
	defer chat.ws.CloseNow()
	peer, err := net.ListenPacket("udp4", "127.0.0.1:0")
	check(err)
	defer peer.Close()
	deadline := time.Now().Add(20 * time.Second)
	check(peer.SetDeadline(deadline))
	check(relayed.SetReadDeadline(deadline))
	delivery := make(chan error, 1)
	go func() { delivery <- roundTrip(chat) }()
	_, err = relayed.WriteTo([]byte("voice"), peer.LocalAddr())
	check(err)
	buf := make([]byte, 128)
	n, from, err := peer.ReadFrom(buf)
	check(err)
	if string(buf[:n]) != "voice" || from.String() != relayed.LocalAddr().String() {
		t.Fatal("unexpected media")
	}
	_, err = peer.WriteTo([]byte("answer"), from)
	check(err)
	n, _, err = relayed.ReadFrom(buf)
	check(err)
	if string(buf[:n]) != "answer" {
		t.Fatal("unexpected reply")
	}
	check(<-delivery)
	t.Logf("chat + bidirectional TURN data on %s", front.Addr())
}
