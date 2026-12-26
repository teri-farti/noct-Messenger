package main

import "testing"

func TestProfiles(t *testing.T) {
	for _, s := range []string{"chrome", "firefox"} {
		if _, ok := profile(s); !ok {
			t.Error(s)
		}
	}
	if _, ok := profile(""); ok {
		t.Error("empty profile accepted")
	}
	if NoctProbeTLS(nil, nil, nil, 0) != 1 {
		t.Error("null arguments accepted")
	}
}
