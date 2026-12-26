package transport

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"google.golang.org/protobuf/proto"

	"github.com/teri-farti/noct-Messenger/server/internal/auth"
	"github.com/teri-farti/noct-Messenger/server/internal/storage"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

func TestWebsocketRelay(t *testing.T) {
	db, e := storage.Open(t.TempDir() + "/relay")
	if e != nil {
		t.Fatal(e)
	}
	defer db.DB.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	s := &Server{Context: ctx, Path: "/" + strings.Repeat("a", 43), Store: db, Admission: auth.NewBucket(10, 10), Difficulty: 5}
	h := httptest.NewServer(s)
	defer h.Close()
	connect := func() *link {
		ws, _, e := websocket.Dial(ctx, "ws"+h.URL[4:]+s.Path, nil)
		if e != nil {
			t.Fatal(e)
		}
		t.Cleanup(func() { ws.CloseNow() })
		l := &link{ctx: ctx, ws: ws}
		_, data, e := l.read(time.Second)
		var challenge pb.RelayControl
		if e != nil || proto.Unmarshal(data, &challenge) != nil {
			t.Fatal(e)
		}
		pub, sk, _ := ed25519.GenerateKey(rand.Reader)
		pair := append(pub, pub...)
		msg := append([]byte("Noct/Auth/v1"), challenge.Id...)
		login := &pb.RelayControl{Op: pb.RelayControl_LOGIN, Id: pair, Proof: ed25519.Sign(sk, append(msg, pair...))}
		for !auth.Verify(challenge.Id, login, 5) {
			login.Counter++
		}
		if e = l.send(6, login); e != nil {
			t.Fatal(e)
		}
		_, data, e = l.read(time.Second)
		var ready pb.RelayControl
		if e != nil || proto.Unmarshal(data, &ready) != nil || ready.Op != pb.RelayControl_READY {
			t.Fatal(e)
		}
		l.owner = ready.Id
		return l
	}
	a, b := connect(), connect()
	env := &pb.SealedEnvelope{RecipientToken: b.owner, DeliveryId: make([]byte, 16), SealedBody: make([]byte, 400), ExpiresUnixMs: uint64(time.Now().Add(time.Hour).UnixMilli())}
	if e = a.send(2, env); e != nil {
		t.Fatal(e)
	}
	k, data, e := b.read(time.Second)
	var got pb.SealedEnvelope
	if e != nil || k != 2 || proto.Unmarshal(data, &got) != nil || !proto.Equal(env, &got) {
		t.Fatal(e)
	}
	if e = b.control(pb.RelayControl_RECEIVED, env.DeliveryId, 0); e != nil {
		t.Fatal(e)
	}
	deadline := time.Now().Add(time.Second)
	for {
		rows, _, e := db.Pending(b.owner, nil, time.Now())
		if e != nil {
			t.Fatal(e)
		}
		if len(rows) == 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("ack timeout")
		}
		time.Sleep(time.Millisecond)
	}
}
