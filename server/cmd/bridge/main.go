package main

import (
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"io"
	"log"
	"net"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	bolt "go.etcd.io/bbolt"
	"google.golang.org/protobuf/proto"

	"github.com/teri-farti/noct-Messenger/server/internal/mux"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

var used = []byte("used")
var denied = errors.New("invalid invite")

func redeem(db *bolt.DB, issuer []byte, host string, data []byte, now time.Time) error {
	var inv pb.BridgeInviteToken
	if len(issuer) != 32 || proto.Unmarshal(data, &inv) != nil || inv.ExpiresUnixMs <= uint64(now.UnixMilli()) || inv.ExpiresUnixMs > uint64(now.Add(7*24*time.Hour).UnixMilli()) {
		return denied
	}
	signed := append([]byte("Noct/Invite/v1"), inv.EncodedConfig...)
	if !ed25519.Verify(issuer, binary.BigEndian.AppendUint64(signed, inv.ExpiresUnixMs), inv.SignatureEd25519) {
		return denied
	}
	var cfg pb.BridgeConfig
	if proto.Unmarshal(inv.EncodedConfig, &cfg) != nil || cfg.Host != host || len(cfg.InviteId) != 16 || cfg.Port != 443 {
		return denied
	}
	return db.Update(func(tx *bolt.Tx) error {
		b, e := tx.CreateBucketIfNotExists(used)
		if e != nil {
			return e
		}
		if b.Get(cfg.InviteId) != nil {
			return denied
		}
		return b.Put(cfg.InviteId, binary.BigEndian.AppendUint64(nil, inv.ExpiresUnixMs))
	})
}
func serve(ctx context.Context, c net.Conn, db *bolt.DB, issuer []byte, host, target string) {
	defer c.Close()
	if c.SetDeadline(time.Now().Add(8*time.Second)) != nil {
		return
	}
	var head [2]byte
	if _, e := io.ReadFull(c, head[:]); e != nil {
		return
	}
	n := binary.BigEndian.Uint16(head[:])
	if n == 0 || n > 8192 {
		return
	}
	data := make([]byte, n)
	if _, e := io.ReadFull(c, data); e != nil || redeem(db, issuer, host, data, time.Now()) != nil {
		return
	}
	if _, e := c.Write([]byte{1}); e != nil {
		return
	}
	mux.Tunnel(ctx, c, target)
}
func run(ctx context.Context) error {
	host, target := os.Getenv("NOCT_BRIDGE_HOST"), os.Getenv("NOCT_UPSTREAM")
	issuer, e := base64.StdEncoding.DecodeString(os.Getenv("NOCT_ISSUER_ED25519"))
	if e != nil || len(issuer) != 32 || host == "" {
		return denied
	}
	if _, port, e := net.SplitHostPort(target); e != nil || port != "443" {
		return denied
	}
	dir := os.Getenv("NOCT_DATA")
	if dir == "" {
		dir = "./data"
	}
	if e = os.MkdirAll(dir, 0700); e != nil {
		return e
	}
	db, e := bolt.Open(dir+"/invites.db", 0600, &bolt.Options{Timeout: time.Second})
	if e != nil {
		return e
	}
	defer db.Close()
	cfg := mux.Production(dir+"/acme", host)
	ln, e := tls.Listen("tcp", ":443", cfg)
	if e != nil {
		return e
	}
	defer ln.Close()
	go func() { <-ctx.Done(); ln.Close() }()
	var wg sync.WaitGroup
	defer wg.Wait()
	slots := make(chan struct{}, 128)
	for {
		c, e := ln.Accept()
		if e != nil {
			if ctx.Err() != nil {
				return nil
			}
			return e
		}
		select {
		case slots <- struct{}{}:
			wg.Add(1)
			go func() { defer wg.Done(); defer func() { <-slots }(); serve(ctx, c, db, issuer, host, target) }()
		default:
			c.Close()
		}
	}
}
func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if run(ctx) != nil {
		log.Print("bridge startup or listener failure")
		os.Exit(1)
	}
}
