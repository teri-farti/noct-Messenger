package main

import (
	"net/http/httptest"
	"testing"
)

func TestHealth(t *testing.T) {
	w := httptest.NewRecorder()
	health(w, httptest.NewRequest("GET", "/healthz", nil))
	if w.Code != 204 || w.Body.Len() != 0 {
		t.Fatal("expected empty 204")
	}
}
