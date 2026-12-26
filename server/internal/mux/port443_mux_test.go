package mux

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"io"
	"net"
	"net/http"
	"testing"
	"time"
)

func TestSharedTLS(t *testing.T) {
	cfg, _, e := Development(net.ParseIP("127.0.0.1"))
	if e != nil {
		t.Fatal(e)
	}
	roots := x509.NewCertPool()
	roots.AddCert(cfg.Certificates[0].Leaf)
	client := &tls.Config{RootCAs: roots, MinVersion: tls.VersionTLS13}
	bind := func() net.Listener {
		l, e := net.Listen("tcp", "127.0.0.1:0")
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(func() { l.Close() })
		return l
	}
	ln, turn := bind(), bind()
	go func() {
		c, e := turn.Accept()
		if e == nil {
			defer c.Close()
			io.Copy(c, c)
		}
	}()
	r := Router{TLS: cfg, TURNAddress: turn.Addr().String(), Handler: http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("sky")) })}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	done := make(chan error, 1)
	go func() { done <- r.Serve(ctx, ln) }()
	tr := &http.Transport{TLSClientConfig: client, ForceAttemptHTTP2: true}
	h := &http.Client{Transport: tr, Timeout: 3 * time.Second}
	response, e := h.Get("https://" + ln.Addr().String() + "/")
	if e != nil {
		t.Fatal(e)
	}
	response.Body.Close()
	tr.CloseIdleConnections()
	if response.ProtoMajor != 2 {
		t.Fatal(response.Proto)
	}
	voice := client.Clone()
	voice.NextProtos = []string{"stun.turn"}
	c, e := tls.Dial("tcp", ln.Addr().String(), voice)
	if e != nil {
		t.Fatal(e)
	}
	c.SetDeadline(time.Now().Add(3 * time.Second))
	c.Write([]byte("turn"))
	buf := make([]byte, 4)
	if _, e = io.ReadFull(c, buf); e != nil || string(buf) != "turn" {
		t.Fatal(e)
	}
	c.Close()
	cancel()
	if e = <-done; e != nil {
		t.Fatal(e)
	}
}
