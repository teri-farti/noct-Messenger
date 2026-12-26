package main

import (
	"errors"
	"io"
	"log"
	"net/http"
	"os"
	"time"
)

func health(w http.ResponseWriter, _ *http.Request) {
	w.WriteHeader(http.StatusNoContent)
}

func main() {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", health)
	s := &http.Server{Handler: mux, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 30 * time.Second, ErrorLog: log.New(io.Discard, "", 0)}
	var err error
	if os.Getenv("NOCT_LISTEN_TLS") == "1" {
		s.Addr = ":8443"
		err = s.ListenAndServeTLS("/run/secrets/relay.crt", "/run/secrets/relay.key")
	} else {
		s.Addr = "127.0.0.1:8080"
		err = s.ListenAndServe()
	}
	if err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Print("server failed")
		os.Exit(1)
	}
}
