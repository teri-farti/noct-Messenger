package mux

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"errors"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/acme"
	"golang.org/x/crypto/acme/autocert"
)

func Development(ip net.IP) (*tls.Config, string, error) {
	return DevelopmentFile(ip, "")
}

func DevelopmentFile(ip net.IP, file string) (*tls.Config, string, error) {
	if ip == nil {
		return nil, "", errors.New("missing IP SAN")
	}
	key, e := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if e != nil {
		return nil, "", e
	}
	if file != "" {
		raw, err := os.ReadFile(file)
		switch {
		case err == nil:
			key, e = x509.ParseECPrivateKey(raw)
		case os.IsNotExist(err):
			raw, e = x509.MarshalECPrivateKey(key)
			if e == nil {
				e = os.WriteFile(file, raw, 0600)
			}
		default:
			return nil, "", err
		}
		if e != nil {
			return nil, "", e
		}
	}
	serial, e := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if e != nil {
		return nil, "", e
	}
	now := time.Now()
	leaf := &x509.Certificate{SerialNumber: serial, NotBefore: now.Add(-time.Minute), NotAfter: now.Add(30 * 24 * time.Hour), IPAddresses: []net.IP{ip}, KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, e := x509.CreateCertificate(rand.Reader, leaf, leaf, &key.PublicKey, key)
	if e != nil {
		return nil, "", e
	}
	cert, e := x509.ParseCertificate(der)
	if e != nil {
		return nil, "", e
	}
	hash := sha256.Sum256(cert.RawSubjectPublicKeyInfo)
	return &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: key, Leaf: cert}}}, base64.StdEncoding.EncodeToString(hash[:]), nil
}
func Production(cache string, names ...string) *tls.Config {
	m := &autocert.Manager{Prompt: autocert.AcceptTOS, Cache: autocert.DirCache(cache), HostPolicy: autocert.HostWhitelist(names...)}
	cfg := m.TLSConfig()
	cfg.MinVersion = tls.VersionTLS13
	return cfg
}

type accepted struct {
	net.Listener
	ready chan net.Conn
	stop  chan struct{}
	once  sync.Once
}

func (l *accepted) Accept() (net.Conn, error) {
	select {
	case c := <-l.ready:
		return c, nil
	case <-l.stop:
		return nil, net.ErrClosed
	}
}
func (l *accepted) Close() error { l.once.Do(func() { close(l.stop); l.Listener.Close() }); return nil }

type Router struct {
	TLS                   *tls.Config
	TURNHost, TURNAddress string
	Handler               http.Handler
}

func (r *Router) Serve(ctx context.Context, ln net.Listener) error {
	cfg := r.TLS.Clone()
	cfg.MinVersion = tls.VersionTLS13
	cfg.NextProtos = []string{"h2", "http/1.1", acme.ALPNProto}
	cfg.GetConfigForClient = func(h *tls.ClientHelloInfo) (*tls.Config, error) {
		if r.isTurn(h.ServerName, "") || h.ServerName == "" && contains(h.SupportedProtos, "stun.turn") {
			alt := cfg.Clone()
			alt.NextProtos = []string{"stun.turn", acme.ALPNProto}
			return alt, nil
		}
		return nil, nil
	}
	l := &accepted{Listener: ln, ready: make(chan net.Conn), stop: make(chan struct{})}
	defer l.Close()
	s := &http.Server{Handler: r.Handler, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second, WriteTimeout: 20 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16384, ErrorLog: log.New(io.Discard, "", 0)}
	var wg sync.WaitGroup
	defer wg.Wait()
	wg.Add(1)
	work, stopWorkers := context.WithCancel(ctx)
	defer stopWorkers()
	slots := make(chan struct{}, 256)
	go func() {
		defer wg.Done()
		for {
			raw, e := ln.Accept()
			if e != nil {
				l.Close()
				return
			}
			select {
			case slots <- struct{}{}:
				wg.Add(1)
				go func() {
					defer wg.Done()
					defer func() { <-slots }()
					c := tls.Server(raw, cfg)
					if c.SetDeadline(time.Now().Add(8*time.Second)) != nil || c.HandshakeContext(work) != nil {
						raw.Close()
						return
					}
					st := c.ConnectionState()
					if st.NegotiatedProtocol == acme.ALPNProto {
						c.Close()
						return
					}
					if r.isTurn(st.ServerName, st.NegotiatedProtocol) {
						defer c.Close()
						Tunnel(work, c, r.TURNAddress)
						return
					}
					if c.SetDeadline(time.Time{}) != nil {
						c.Close()
						return
					}
					select {
					case l.ready <- c:
					case <-l.stop:
						c.Close()
					}
				}()
			default:
				raw.Close()
			}
		}
	}()
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		select {
		case <-ctx.Done():
		case <-l.stop:
		}
		l.Close()
		deadline, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if s.Shutdown(deadline) != nil {
			s.Close()
		}
	}()
	err := s.Serve(l)
	l.Close()
	<-stopped
	if ctx.Err() != nil {
		return nil
	}
	return err
}
func contains(p []string, name string) bool {
	for _, v := range p {
		if v == name {
			return true
		}
	}
	return false
}
func (r *Router) isTurn(host, proto string) bool {
	return r.TURNHost != "" && strings.EqualFold(host, r.TURNHost) || host == "" && proto == "stun.turn"
}

var tunnelBuffers = sync.Pool{New: func() any { return new([32 << 10]byte) }}

// Tunnel copies the already TLS-terminated TURN stream or a bridge's nested TLS stream.
func Tunnel(ctx context.Context, c net.Conn, target string) {
	dst, e := (&net.Dialer{Timeout: 4 * time.Second}).DialContext(ctx, "tcp", target)
	if e != nil {
		return
	}
	defer dst.Close()
	deadline := time.Now().Add(time.Hour)
	if dst.SetDeadline(deadline) != nil || c.SetDeadline(deadline) != nil {
		return
	}
	done := make(chan struct{}, 2)
	copyOne := func(to, from net.Conn) {
		// TLS requires a userspace buffer in both directions. Avoid TCP's
		// generic fallback allocation while preserving direct TCP splicing.
		if _, encrypted := c.(*tls.Conn); encrypted {
			buf := tunnelBuffers.Get().(*[32 << 10]byte)
			_, _ = io.CopyBuffer(struct{ io.Writer }{to}, struct{ io.Reader }{from}, buf[:])
			clear(buf[:])
			tunnelBuffers.Put(buf)
		} else {
			_, _ = io.Copy(to, from)
		}
		done <- struct{}{}
	}
	go copyOne(c, dst)
	go copyOne(dst, c)
	remaining := 2
	select {
	case <-ctx.Done():
	case <-done:
		remaining--
	}
	dst.Close()
	c.Close()
	for range remaining {
		<-done
	}
}
