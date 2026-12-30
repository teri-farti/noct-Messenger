package main

import (
	"context"
	"crypto/tls"
	"encoding/base64"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"google.golang.org/protobuf/proto"

	"github.com/teri-farti/noct-Messenger/server/internal/auth"
	"github.com/teri-farti/noct-Messenger/server/internal/media"
	"github.com/teri-farti/noct-Messenger/server/internal/mux"
	"github.com/teri-farti/noct-Messenger/server/internal/storage"
	"github.com/teri-farti/noct-Messenger/server/internal/transport"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

const AppVersion = "1.2.0"

func health(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) }
func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func run(parent context.Context) error {
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	dir := env("NOCT_DATA", "./data")
	if e := os.MkdirAll(dir, 0700); e != nil {
		return e
	}
	raw := os.Getenv("NOCT_ACCESS_KEY")
	access, e := base64.RawURLEncoding.DecodeString(raw)
	if e != nil || len(access) != 32 {
		return errors.New("NOCT_ACCESS_KEY must be 32 bytes encoded as unpadded base64url")
	}
	site, e := os.ReadFile(env("NOCT_SITE", "../deploy/decoy-site/index.html"))
	if e != nil {
		return e
	}
	port, e := strconv.ParseUint(env("NOCT_PORT", "443"), 10, 16)
	if e != nil || port == 0 {
		return errors.New("invalid listener port")
	}
	host, turn := os.Getenv("NOCT_DOMAIN"), os.Getenv("NOCT_TURN_HOST")
	var cfg *tls.Config
	var pin []byte
	switch env("NOCT_TLS_MODE", "selfsigned") {
	case "selfsigned":
		host = env("NOCT_PUBLIC_IP", "94.249.171.83")
		var encoded string
		cfg, encoded, e = mux.DevelopmentFile(net.ParseIP(host), filepath.Join(dir, "development.key"))
		if e != nil {
			return e
		}
		log.Print("development SPKI SHA-256 ", encoded)
		pin, e = base64.StdEncoding.DecodeString(encoded)
		if e != nil {
			return e
		}
	case "acme":
		if !strings.Contains(host, ".") || net.ParseIP(host) != nil {
			return errors.New("set DNS name")
		}
		if turn == "" {
			turn = "turn." + host
		}
		cfg = mux.Production(filepath.Join(dir, "acme"), host, turn, "relay."+host)
	default:
		return errors.New("invalid TLS mode")
	}
	var ech mux.ECH
	conf, key := os.Getenv("NOCT_ECH_CONFIG_FILE"), os.Getenv("NOCT_ECH_KEY_FILE")
	if conf != "" || key != "" {
		if e = ech.Reload(conf, key); e != nil {
			return e
		}
		cfg.GetEncryptedClientHelloKeys = ech.Keys
	}
	limit := uint64(media.DefaultQuota)
	if v := os.Getenv("NOCT_MEDIA_QUOTA"); v != "" && v != "4GB" {
		limit, e = strconv.ParseUint(v, 10, 64)
		if e != nil || limit == 0 || limit > media.DefaultQuota {
			return errors.New("invalid media quota")
		}
	}
	db, e := storage.Open(filepath.Join(dir, "relay.db"))
	if e != nil {
		return e
	}
	defer db.DB.Close()
	files, e := media.New(db.DB, limit)
	if e != nil {
		return e
	}
	handler := &transport.Server{Context: ctx, Path: "/" + raw, Site: site, SiteDir: filepath.Dir(env("NOCT_SITE", "../deploy/decoy-site/index.html")), Store: db, Media: files, Admission: auth.NewBucket(8, 32), Difficulty: 18, Config: func() *pb.BridgeConfig {
		return &pb.BridgeConfig{Host: host, Port: uint32(port), UtlsProfile: "chrome", EchConfigList: ech.List(), PinnedSpkiSha256: pin, AccessKey: access}
	}}
	if os.Getenv("NOCT_EXPORT_CONFIG") == "1" {
		// Treat the capability as a secret. Never write it to stdout or logs.
		blob, err := proto.Marshal(handler.Config())
		if err != nil {
			return err
		}
		if err = exportConfig(dir, blob); err != nil {
			return err
		}
	}
	router := mux.Router{TLS: cfg, TURNHost: turn, TURNAddress: env("NOCT_TURN_ADDR", "127.0.0.1:3478"), Handler: handler}
	ln, e := net.Listen("tcp", net.JoinHostPort(os.Getenv("NOCT_BIND"), strconv.Itoa(int(port))))
	if e != nil {
		return e
	}
	defer ln.Close()
	local, e := net.Listen("tcp", "127.0.0.1:8080")
	if e != nil {
		return e
	}
	h := http.NewServeMux()
	h.HandleFunc("GET /healthz", health)
	admin := &http.Server{Handler: h, ReadHeaderTimeout: 3 * time.Second, IdleTimeout: 10 * time.Second, ErrorLog: log.New(io.Discard, "", 0)}
	defer admin.Close()
	go func() {
		if err := admin.Serve(local); err != nil && !errors.Is(err, http.ErrServerClosed) {
			cancel()
		}
	}()
	go func() {
		tick := time.NewTicker(time.Minute)
		defer tick.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case now := <-tick.C:
				if db.Purge(now) != nil || files.Purge(now) != nil {
					log.Print("retention maintenance failed")
				}
				if conf != "" && ech.Reload(conf, key) != nil {
					log.Print("ECH reload rejected")
				} else if conf != "" && os.Getenv("NOCT_EXPORT_CONFIG") == "1" {
					blob, err := proto.Marshal(handler.Config())
					if err != nil || exportConfig(dir, blob) != nil {
						log.Print("config export failed")
					}
				}
			}
		}
	}()
	return router.Serve(ctx, ln)
}
func exportConfig(dir string, blob []byte) error {
	f, e := os.CreateTemp(dir, ".client-*.tmp")
	if e != nil {
		return e
	}
	defer os.Remove(f.Name())
	_, e = io.WriteString(f, base64.StdEncoding.EncodeToString(blob))
	if err := f.Close(); err != nil {
		return err
	}
	if e != nil {
		return e
	}
	return os.Rename(f.Name(), filepath.Join(dir, "client.noct"))
}
func main() {
	if len(os.Args) == 2 && os.Args[1] == "--version" {
		_, _ = io.WriteString(os.Stdout, "Noct "+AppVersion+"\n")
		return
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if run(ctx) != nil {
		log.Print("startup or listener failure, check environment, files and ports")
		os.Exit(1)
	}
}
