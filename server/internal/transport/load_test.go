//go:build noctload

package transport

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
	bolt "go.etcd.io/bbolt"
	"google.golang.org/protobuf/proto"

	"github.com/teri-farti/noct-Messenger/server/internal/auth"
	"github.com/teri-farti/noct-Messenger/server/internal/mux"
	"github.com/teri-farti/noct-Messenger/server/internal/obfuscation"
	"github.com/teri-farti/noct-Messenger/server/internal/storage"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

const connections = 5000
const targetRate = 500

type endpoint struct {
	Port int
	Cert []byte
	Path string
}
type sample struct {
	Baseline, Online, After int
	PeakMiB                 float64
}

// The fixture owns the listener, credentials and database. It cannot be pointed
// at a remote server. Limit only the server process, not the client driver.
func TestFixtureProcess(t *testing.T) {
	if os.Getenv("NOCT_LOAD_CHILD") != "1" {
		t.Skip("child only")
	}
	db, err := storage.Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.DB.Close()
	ln, err := net.Listen("tcp4", "127.0.0.1:443")
	if err != nil {
		ln, err = net.Listen("tcp4", "127.0.0.1:0")
	}
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	cfg, _, err := mux.Development(net.ParseIP("127.0.0.1"))
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	// Measure steady-state relay performance without production enrollment pacing.
	srv := &Server{Context: ctx, Path: "/" + rand.Text() + rand.Text(), Store: db, Admission: auth.NewBucket(connections, connections), Difficulty: 4}
	r := mux.Router{TLS: cfg, Handler: srv}
	done := make(chan error, 1)
	go func() { done <- r.Serve(ctx, ln) }()
	in, out := json.NewDecoder(os.Stdin), json.NewEncoder(os.Stdout)
	var command string
	if out.Encode(endpoint{ln.Addr().(*net.TCPAddr).Port, cfg.Certificates[0].Certificate[0], srv.Path}) != nil || in.Decode(&command) != nil {
		return
	}
	time.Sleep(100 * time.Millisecond)
	m := sample{Baseline: runtime.NumGoroutine()}
	if out.Encode(m) != nil || in.Decode(&command) != nil {
		return
	}
	m.Online = runtime.NumGoroutine()
	if out.Encode(m) != nil || in.Decode(&command) != nil {
		return
	}
	deadline := time.Now().Add(10 * time.Second)
	for runtime.NumGoroutine() > m.Baseline && time.Now().Before(deadline) {
		time.Sleep(50 * time.Millisecond)
	}
	m.After = runtime.NumGoroutine()
	// Inspect durable state after all handlers have processed their final ACKs.
	if err := db.DB.View(func(tx *bolt.Tx) error {
		pending := tx.Bucket([]byte("queue"))
		if pending == nil || pending.Stats().KeyN != 0 {
			return fmt.Errorf("durable queue did not drain")
		}
		return nil
	}); err != nil {
		fmt.Fprintln(os.Stderr, err)
		t.Fatal(err)
	}
	m.PeakMiB = peakMiB()
	cancel()
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if err := out.Encode(m); err != nil {
		t.Fatal(err)
	}
}

func openLocal(ctx context.Context, client *http.Client, ep endpoint) (*link, error) {
	url := fmt.Sprintf("wss://127.0.0.1:%d%s", ep.Port, ep.Path)
	ws, _, err := websocket.Dial(ctx, url, &websocket.DialOptions{HTTPClient: client})
	if err != nil {
		return nil, err
	}
	l := &link{ctx: ctx, ws: ws}
	ok := false
	defer func() {
		if !ok {
			ws.CloseNow()
		}
	}()
	_, raw, err := l.read(10 * time.Second)
	var c pb.RelayControl
	if err != nil || proto.Unmarshal(raw, &c) != nil || c.Op != pb.RelayControl_CHALLENGE {
		return nil, fmt.Errorf("challenge: %v", err)
	}
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	pair := append(pub, pub...)
	msg := append([]byte("Noct/Auth/v1"), c.Id...)
	login := &pb.RelayControl{Op: pb.RelayControl_LOGIN, Id: pair, Proof: ed25519.Sign(priv, append(msg, pair...))}
	for !auth.Verify(c.Id, login, 4) {
		login.Counter++
	}
	if err = l.send(6, login); err != nil {
		return nil, err
	}
	_, raw, err = l.read(10 * time.Second)
	if err != nil || proto.Unmarshal(raw, &c) != nil || c.Op != pb.RelayControl_READY || !bytes.Equal(c.Id, auth.Address(pair)) {
		return nil, fmt.Errorf("login: %v", err)
	}
	l.owner = c.Id
	ok = true
	return l, nil
}

func roundTrip(l *link) error {
	id := make([]byte, 16)
	rand.Read(id)
	env := &pb.SealedEnvelope{RecipientToken: l.owner, DeliveryId: id, SealedBody: make([]byte, 400), ExpiresUnixMs: uint64(time.Now().Add(time.Hour).UnixMilli())}
	if err := l.send(2, env); err != nil {
		return err
	}
	var stored, delivered bool
	for !stored || !delivered {
		readCtx, cancel := context.WithTimeout(l.ctx, 15*time.Second)
		typ, raw, err := l.ws.Read(readCtx)
		cancel()
		if err != nil || typ != websocket.MessageBinary {
			return fmt.Errorf("await delivery: %v", err)
		}
		k, b, err := obfuscation.Parse(raw, true)
		if err != nil {
			return err
		}
		switch k {
		case 0:
			continue
		case 2:
			var got pb.SealedEnvelope
			if proto.Unmarshal(b, &got) != nil || !proto.Equal(env, &got) {
				return fmt.Errorf("delivery mismatch")
			}
			delivered = true
		case 6:
			var c pb.RelayControl
			if proto.Unmarshal(b, &c) != nil || c.Op != pb.RelayControl_STORED || !bytes.Equal(c.Id, id) {
				return fmt.Errorf("store mismatch")
			}
			stored = true
		default:
			return fmt.Errorf("unexpected frame %d", k)
		}
	}
	return l.control(pb.RelayControl_RECEIVED, id, 0)
}

func TestLocalLoad(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 150*time.Second)
	defer cancel()
	child := exec.CommandContext(ctx, os.Args[0], "-test.run=^TestFixtureProcess$")
	child.Env = append(os.Environ(), "NOCT_LOAD_CHILD=1", "GOMAXPROCS=2", "GOMEMLIMIT=768MiB")
	child.Stderr = os.Stderr
	stdin, err := child.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	stdout, err := child.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	if err = child.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		stdin.Close()
		if child.ProcessState == nil {
			child.Wait()
		}
	}()
	dec, enc := json.NewDecoder(stdout), json.NewEncoder(stdin)
	var ep endpoint
	if err = dec.Decode(&ep); err != nil {
		t.Fatal(err)
	}
	cert, err := x509.ParseCertificate(ep.Cert)
	if err != nil {
		t.Fatal(err)
	}
	pool := x509.NewCertPool()
	pool.AddCert(cert)
	client := &http.Client{Transport: &http.Transport{TLSClientConfig: &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS13}}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	step := func(cmd string) sample {
		var m sample
		if err := enc.Encode(cmd); err != nil {
			t.Fatal(err)
		}
		if err := dec.Decode(&m); err != nil {
			t.Fatal(err)
		}
		return m
	}
	step("start")
	peers := make([]*link, connections)
	var wg sync.WaitGroup
	sem := make(chan struct{}, 64)
	var once sync.Once
	var failure error
	record := func(err error) {
		if err != nil {
			once.Do(func() { failure = err })
		}
	}
	for j := range peers {
		sem <- struct{}{}
		wg.Go(func() { defer func() { <-sem }(); l, e := openLocal(ctx, client, ep); record(e); peers[j] = l })
	}
	wg.Wait()
	closeAll := sync.OnceFunc(func() {
		for _, p := range peers {
			if p != nil {
				sem <- struct{}{}
				wg.Go(func() { defer func() { <-sem }(); p.ws.CloseNow() })
			}
		}
		wg.Wait()
	})
	defer closeAll()
	if failure != nil {
		t.Fatal(failure)
	}
	online := step("online")
	t.Logf("sessions ready after %v", time.Since(start))
	if online.Online < 2*connections {
		t.Fatalf("only %d goroutines for %d connections", online.Online, connections)
	}
	times := make([]time.Duration, connections)
	begin := time.Now()
	for j, l := range peers {
		due := begin.Add(time.Duration(j) * time.Second / targetRate)
		time.Sleep(time.Until(due))
		wg.Go(func() { now := time.Now(); record(roundTrip(l)); times[j] = time.Since(now) })
	}
	wg.Wait()
	elapsed := time.Since(begin)
	t.Logf("delivery phase %v", elapsed)
	if failure != nil {
		t.Fatal(failure)
	}
	closeAll()
	m := step("stop")
	if err := child.Wait(); err != nil {
		t.Fatal(err)
	}
	cpu := child.ProcessState.UserTime() + child.ProcessState.SystemTime()
	slices.Sort(times)
	t.Logf("port=%d sessions=%d delivered=%d rate=%.2f/s p50=%v p95=%v p99=%v peakRSS=%.1fMiB avgCPU=%.2f cores goroutines=%d/%d/%d", ep.Port, connections, len(times), float64(len(times))/elapsed.Seconds(), times[len(times)/2-1], times[len(times)*95/100-1], times[len(times)*99/100-1], m.PeakMiB, cpu.Seconds()/time.Since(start).Seconds(), m.Baseline, m.Online, m.After)
	if m.After > m.Baseline || m.PeakMiB >= 768 || elapsed > 11*time.Second {
		t.Error("relay load budget exceeded")
	}
}
