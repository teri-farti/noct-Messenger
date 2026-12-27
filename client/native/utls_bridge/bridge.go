//go:build !js

package main

import (
	"bufio"
	"context"
	"crypto/sha256"
	"crypto/subtle"
	standard "crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"io"

	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/coder/websocket"
	tls "github.com/refraction-networking/utls"
	"golang.org/x/net/proxy"
	"google.golang.org/protobuf/proto"

	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

var errTrust = errors.New("connection rejected")
var errNetwork = errors.New("network unavailable")

func tcp(ctx context.Context, address, via string) (net.Conn, error) {
	d := &net.Dialer{Timeout: 4 * time.Second}
	if via == "" {
		return d.DialContext(ctx, "tcp", address)
	}
	u, e := url.Parse(via)
	if e != nil || u.Hostname() == "" || u.Port() == "" {
		return nil, errTrust
	}
	switch u.Scheme {
	case "socks5":
		p, e := proxy.FromURL(u, d)
		if e != nil {
			return nil, e
		}
		dialer, ok := p.(proxy.ContextDialer)
		if !ok {
			return nil, errTrust
		}
		return dialer.DialContext(ctx, "tcp", address)
	case "http":
		c, e := d.DialContext(ctx, "tcp", u.Host)
		if e != nil {
			return nil, e
		}
		deadline, _ := ctx.Deadline()
		c.SetDeadline(deadline)
		req := &http.Request{Method: "CONNECT", Host: address, URL: &url.URL{Opaque: address}, Header: make(http.Header)}
		if u.User != nil {
			pw, _ := u.User.Password()
			req.Header.Set("Proxy-Authorization", "Basic "+base64.StdEncoding.EncodeToString([]byte(u.User.Username()+":"+pw)))
		}
		if e = req.Write(c); e != nil {
			c.Close()
			return nil, e
		}
		res, e := http.ReadResponse(bufio.NewReader(io.LimitReader(c, 16384)), req)
		if e != nil || res.StatusCode != 200 {
			c.Close()
			return nil, errTrust
		}
		return c, nil
	default:
		return nil, errTrust
	}
}

func pinVerifier(host string, pin []byte) func(tls.ConnectionState) error {
	return func(st tls.ConnectionState) error {
		if len(st.PeerCertificates) != 1 {
			return errTrust
		}
		leaf := st.PeerCertificates[0]
		hash := sha256.Sum256(leaf.RawSubjectPublicKeyInfo)
		if subtle.ConstantTimeCompare(pin, hash[:]) != 1 || leaf.CheckSignature(leaf.SignatureAlgorithm, leaf.RawTBSCertificate, leaf.Signature) != nil {
			return errTrust
		}
		roots := x509.NewCertPool()
		roots.AddCert(leaf)
		_, e := leaf.Verify(x509.VerifyOptions{Roots: roots, DNSName: host})
		return e
	}
}

// A local preset construction failure occurs before any bytes are sent.
// Never retry a failed verification or a rejected ECH handshake as plain TLS.
func standardHandshake(ctx context.Context, c net.Conn, cfg *tls.Config) (net.Conn, error) {
	if len(cfg.EncryptedClientHelloConfigList) != 0 {
		return nil, errTrust
	}
	fallback := &standard.Config{ServerName: cfg.ServerName, MinVersion: standard.VersionTLS13, RootCAs: cfg.RootCAs, NextProtos: []string{"http/1.1"}}
	if cfg.InsecureSkipVerify {
		if cfg.VerifyConnection == nil {
			return nil, errTrust
		}
		fallback.InsecureSkipVerify = true
		fallback.VerifyConnection = func(st standard.ConnectionState) error {
			return cfg.VerifyConnection(tls.ConnectionState{PeerCertificates: st.PeerCertificates})
		}
	}
	conn := standard.Client(c, fallback)
	if err := conn.HandshakeContext(ctx); err != nil {
		return nil, err
	}
	return conn, nil
}

func handshake(ctx context.Context, c net.Conn, host, browser string, pin, ech []byte) (net.Conn, error) {
	return verified(ctx, c, host, browser, pin, ech, nil)
}
func verified(ctx context.Context, c net.Conn, host, browser string, pin, ech []byte, roots *x509.CertPool) (net.Conn, error) {
	id, ok := profile(browser)
	if !ok || host == "" || len(host) > 253 || strings.ContainsAny(host, " /?#@\\\r\n") || len(ech) > 65537 {
		return nil, errTrust
	}
	cfg := &tls.Config{ServerName: host, MinVersion: tls.VersionTLS13, NextProtos: []string{"http/1.1"}}
	cfg.RootCAs = roots
	if len(ech) > 0 {
		cfg.EncryptedClientHelloConfigList = ech
	}
	if net.ParseIP(host) != nil {
		if len(pin) != 32 || len(ech) != 0 {
			return nil, errTrust
		}
		// Only the explicit development IP path uses a pinned self-signed leaf.
		cfg.InsecureSkipVerify = true
		cfg.VerifyConnection = pinVerifier(host, pin)
	} else if len(pin) != 0 {
		return nil, errTrust
	}
	spec, e := tls.UTLSIdToSpec(id)
	if e != nil {
		return standardHandshake(ctx, c, cfg)
	}
	exts := spec.Extensions[:0]
	for _, ext := range spec.Extensions {
		switch v := ext.(type) {
		case *tls.ALPNExtension:
			v.AlpnProtocols = []string{"http/1.1"}
		case *tls.ApplicationSettingsExtension, *tls.ApplicationSettingsExtensionNew:
			continue
		}
		exts = append(exts, ext)
	}
	spec.Extensions = exts
	conn := tls.UClient(c, cfg, tls.HelloCustom)
	if e = conn.ApplyPreset(&spec); e != nil {
		return standardHandshake(ctx, c, cfg)
	}
	if e = conn.HandshakeContext(ctx); e != nil {
		return nil, e
	}
	st := conn.ConnectionState()
	if st.Version != tls.VersionTLS13 || st.NegotiatedProtocol != "" && st.NegotiatedProtocol != "http/1.1" || len(ech) > 0 && !st.ECHAccepted {
		return nil, errTrust
	}
	return conn, nil
}

func connect(ctx context.Context, cfg *pb.BridgeConfig, via string, invite []byte) (*websocket.Conn, error) {
	if cfg.Port == 0 || cfg.Port > 65535 || len(cfg.AccessKey) != 32 {
		return nil, errTrust
	}
	address := net.JoinHostPort(cfg.Host, strconv.Itoa(int(cfg.Port)))
	target := address
	if len(invite) > 0 {
		if len(invite) > 8192 || cfg.Upstream == "" || cfg.Port != 443 {
			return nil, errTrust
		}
		target = net.JoinHostPort(cfg.Upstream, "443")
	}
	tr := &http.Transport{ResponseHeaderTimeout: 4 * time.Second, MaxResponseHeaderBytes: 16384, DialTLSContext: func(_ context.Context, _, _ string) (net.Conn, error) {
		raw, e := tcp(ctx, address, via)
		if e != nil {
			return nil, e
		}
		success := false
		defer func() {
			if !success {
				raw.Close()
			}
		}()
		deadline, _ := ctx.Deadline()
		if e = raw.SetDeadline(deadline); e != nil {
			return nil, e
		}
		var conn net.Conn
		if len(invite) > 0 {
			outer, e := handshake(ctx, raw, cfg.Host, cfg.UtlsProfile, cfg.PinnedSpkiSha256, nil)
			if e != nil {
				return nil, e
			}
			packet := binary.BigEndian.AppendUint16(nil, uint16(len(invite)))
			if _, e = outer.Write(append(packet, invite...)); e != nil {
				return nil, e
			}
			var ack [1]byte
			if _, e = io.ReadFull(outer, ack[:]); e != nil || ack[0] != 1 {
				return nil, errTrust
			}
			conn, e = handshake(ctx, outer, cfg.Upstream, cfg.UtlsProfile, cfg.UpstreamSpkiSha256, cfg.EchConfigList)
			if e != nil {
				return nil, e
			}
		} else {
			conn, e = handshake(ctx, raw, cfg.Host, cfg.UtlsProfile, cfg.PinnedSpkiSha256, cfg.EchConfigList)
			if e != nil {
				return nil, e
			}
		}
		if e = raw.SetDeadline(time.Time{}); e != nil {
			return nil, e
		}
		success = true
		return conn, nil
	}}
	client := &http.Client{Transport: tr, CheckRedirect: func(*http.Request, []*http.Request) error { return errTrust }}
	path := "wss://" + target + "/" + base64.RawURLEncoding.EncodeToString(cfg.AccessKey)
	ws, _, e := websocket.Dial(ctx, path, &websocket.DialOptions{HTTPClient: client})
	if e != nil {
		var ne net.Error
		if errors.Is(e, context.DeadlineExceeded) || errors.Is(e, syscall.ECONNRESET) || errors.Is(e, syscall.ECONNREFUSED) || errors.Is(e, syscall.ENETUNREACH) || errors.As(e, &ne) && ne.Timeout() {
			return nil, errNetwork
		}
		return nil, errTrust
	}
	ws.SetReadLimit(4096)
	return ws, nil
}

var sockets sync.Map
var serial atomic.Int64
var socketEpoch atomic.Uint64

func releaseSocket(id int64) {
	if value, ok := sockets.LoadAndDelete(id); ok {
		value.(*websocket.Conn).CloseNow()
	}
}

func closeSockets() {
	socketEpoch.Add(1)
	sockets.Range(func(k, v any) bool {
		releaseSocket(k.(int64))
		return true
	})
}

func socket(r *request) (any, error) {
	if r.Op == "connect" {
		epoch := socketEpoch.Load()
		var cfg pb.BridgeConfig
		if proto.Unmarshal(r.Data, &cfg) != nil {
			return nil, errTrust
		}
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		ws, e := connect(ctx, &cfg, r.Proxy, r.Invite)
		if e != nil {
			return nil, e
		}
		id := serial.Add(1)
		sockets.Store(id, ws)
		if socketEpoch.Load() != epoch {
			releaseSocket(id)
			return nil, errTrust
		}
		return id, nil
	}
	value, ok := sockets.Load(r.Handle)
	if !ok {
		if r.Op == "close" {
			return true, nil
		}
		return nil, errTrust
	}
	ws := value.(*websocket.Conn)
	switch r.Op {
	case "read":
		ctx, cancel := context.WithTimeout(context.Background(), 65*time.Second)
		defer cancel()
		typ, data, e := ws.Read(ctx)
		if e != nil {
			releaseSocket(r.Handle)
			return nil, errNetwork
		}
		if typ != websocket.MessageBinary || len(data) != 4096 {
			releaseSocket(r.Handle)
			return nil, errTrust
		}
		return data, nil
	case "write":
		if len(r.Data) != 4096 {
			return nil, errTrust
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if ws.Write(ctx, websocket.MessageBinary, r.Data) != nil {
			releaseSocket(r.Handle)
			return nil, errNetwork
		}
		return true, nil
	case "close":
		releaseSocket(r.Handle)
		return true, nil
	}
	return nil, errTrust
}
