package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/binary"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
	bolt "go.etcd.io/bbolt"
	"google.golang.org/protobuf/proto"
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
