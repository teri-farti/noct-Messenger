package transport

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"errors"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
	"google.golang.org/protobuf/proto"

	"github.com/teri-farti/noct-Messenger/server/internal/auth"
	"github.com/teri-farti/noct-Messenger/server/internal/media"
	"github.com/teri-farti/noct-Messenger/server/internal/obfuscation"
	"github.com/teri-farti/noct-Messenger/server/internal/relay"
	"github.com/teri-farti/noct-Messenger/server/internal/storage"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

type Server struct {
	Context    context.Context
	Path       string
	Site       []byte
	SiteDir    string
	Store      *storage.Store
	Media      *media.Quota
	Config     func() *pb.BridgeConfig
	Registry   relay.Registry
	Admission  *auth.Bucket
	Difficulty int
}
type link struct {
	srv   *Server
	ctx   context.Context
	ws    *websocket.Conn
	owner []byte
}

var frames = sync.Pool{New: func() any { return new([4096]byte) }}

func putFrame(b *[4096]byte) {
	clear(b[:])
	frames.Put(b)
}

func (l *link) write(k byte, data []byte) error {
	buf := frames.Get().(*[4096]byte)
	defer putFrame(buf)
	return l.writeFrame(buf, k, data)
}

func (l *link) writeFrame(buf *[4096]byte, k byte, data []byte) error {
	frame, e := obfuscation.FrameInto(buf[:], k, data, true)
	if e != nil {
		return e
	}
	ctx, cancel := context.WithTimeout(l.ctx, 10*time.Second)
	defer cancel()
	return l.ws.Write(ctx, websocket.MessageBinary, frame)
}
func (l *link) send(k byte, p proto.Message) error {
	buf := frames.Get().(*[4096]byte)
	defer putFrame(buf)
	data, e := (proto.MarshalOptions{}).MarshalAppend(buf[6:6], p)
	if e != nil {
		return e
	}
	return l.writeFrame(buf, k, data)
}
func (l *link) control(op pb.RelayControl_Operation, id []byte, offset uint32) error {
	return l.send(6, &pb.RelayControl{Op: op, Id: id, Offset: offset})
}
func (l *link) read(timeout time.Duration) (byte, []byte, error) {
	ctx, cancel := context.WithTimeout(l.ctx, timeout)
	defer cancel()
	typ, b, e := l.ws.Read(ctx)
	if e != nil || typ != websocket.MessageBinary {
		return 0, nil, obfuscation.ErrFrame
	}
	return obfuscation.Parse(b, true)
}
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != "GET" || !strings.EqualFold(r.Header.Get("Upgrade"), "websocket") || len(s.Path) < 44 || subtle.ConstantTimeCompare([]byte(r.URL.Path), []byte(s.Path)) != 1 || !s.Admission.Allow() {
		if s.SiteDir != "" && (r.Method == "HEAD" || r.Method == "GET") {
			switch r.URL.Path {
			case "/feed.xml", "/storage.html", "/light.html", "/style.css":
				http.ServeFile(w, r, filepath.Join(s.SiteDir, r.URL.Path))
				return
			}
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "public, max-age=300")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		_, _ = w.Write(s.Site)
		return
	}
	ws, e := websocket.Accept(w, r, nil)
	if e != nil {
		return
	}
	defer ws.CloseNow()
	ws.SetReadLimit(4096)
	ctx, cancel := context.WithCancel(s.Context)
	defer cancel()
	l := &link{srv: s, ctx: ctx, ws: ws}
	nonce := make([]byte, 32)
	rand.Read(nonce)
	if l.control(pb.RelayControl_CHALLENGE, nonce, uint32(s.Difficulty)) != nil {
		return
	}
	k, data, e := l.read(20 * time.Second)
	var c pb.RelayControl
	if e != nil || k != 6 || proto.Unmarshal(data, &c) != nil || !auth.Verify(nonce, &c, s.Difficulty) {
		return
	}
	l.owner = auth.Address(c.Id)
	if l.control(pb.RelayControl_READY, l.owner, 0) != nil {
		return
	}
	wake, unregister := s.Registry.Register(l.owner)
	defer unregister()
	done := make(chan struct{})
	go func() { defer close(done); defer cancel(); l.deliver(wake) }()
	defer func() { cancel(); <-done }()
	limiter := auth.NewBucket(128, 256)
	for {
		k, data, e = l.read(90 * time.Second)
		if e != nil || !limiter.Allow() || l.dispatch(k, data) != nil {
			return
		}
	}
}

// Only delivery IDs are retained here. Slow consumers are disconnected by
// write deadlines and can replay their unacknowledged queue on reconnect.
func (l *link) deliver(wake <-chan struct{}) {
	sent := map[string]bool{}
	timer := time.NewTimer(jitter())
	defer timer.Stop()
	for {
		select {
		case <-l.ctx.Done():
			return
		case <-timer.C:
			if l.write(0, nil) != nil {
				return
			}
			timer.Reset(jitter())
			clear(sent)
		case _, ok := <-wake:
			if !ok {
				return
			}
		}
		var cursor []byte
		for {
			batch, last, e := l.srv.Store.Pending(l.owner, cursor, time.Now())
			if e != nil {
				return
			}
			for _, data := range batch {
				var env pb.SealedEnvelope
				if proto.Unmarshal(data, &env) != nil {
					return
				}
				id := string(env.DeliveryId)
				if sent[id] {
					continue
				}
				if l.write(2, data) != nil {
					return
				}
				sent[id] = true
			}
			if last == nil {
				break
			}
			cursor = last
		}
	}
}
func jitter() time.Duration {
	var b [1]byte
	rand.Read(b[:])
	return time.Duration(25+b[0]%16) * time.Second
}
func (l *link) dispatch(k byte, data []byte) error {
	s := l.srv
	switch k {
	case 0:
		return nil
	case 1:
		var b pb.PreKeyBundle
		if proto.Unmarshal(data, &b) != nil || s.Store.Publish(l.owner, &b) != nil {
			return storage.ErrInvalid
		}
		return l.control(pb.RelayControl_PUBLISHED, nil, b.PqOneTimeId)
	case 2:
		var env pb.SealedEnvelope
		if proto.Unmarshal(data, &env) != nil || s.Store.Put(&env, time.Now()) != nil {
			return storage.ErrInvalid
		}
		s.Registry.Notify(env.RecipientToken)
		return l.control(pb.RelayControl_STORED, env.DeliveryId, 0)
	case 3:
		var m pb.MediaChunkUpload
		if proto.Unmarshal(data, &m) != nil {
			return storage.ErrInvalid
		}
		offset, e := s.Media.Upload(l.owner, &m, time.Now())
		if e != nil {
			return e
		}
		return l.control(pb.RelayControl_OFFSET, m.MediaId, offset)
	case 6:
		var c pb.RelayControl
		if proto.Unmarshal(data, &c) != nil {
			return storage.ErrInvalid
		}
		switch c.Op {
		case pb.RelayControl_LOOKUP:
			if len(c.Id) != 32 {
				return storage.ErrInvalid
			}
			b, e := s.Store.Take(c.Id)
			if errors.Is(e, storage.ErrMissing) {
				return l.control(pb.RelayControl_MISSING, c.Id, 0)
			}
			if e != nil {
				return e
			}
			return l.send(1, b)
		case pb.RelayControl_RECEIVED:
			return s.Store.Ack(l.owner, c.Id)
		case pb.RelayControl_FETCH:
			m, e := s.Media.Get(c.Id, c.Offset, time.Now())
			if e != nil {
				return l.control(pb.RelayControl_MISSING, c.Id, 0)
			}
			return l.send(3, m)
		case pb.RelayControl_COMPLETE:
			return s.Media.Complete(c.Id)
		case pb.RelayControl_CONFIG:
			conf, e := proto.Marshal(s.Config())
			if e != nil {
				return e
			}
			return l.control(pb.RelayControl_CONFIG, conf, 0)
		}
	}
	return io.ErrUnexpectedEOF
}
