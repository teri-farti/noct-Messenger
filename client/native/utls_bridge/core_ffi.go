package main

/*
#include <stdlib.h>
#include <string.h>
*/
import "C"
import (
	"encoding/json"
	"errors"
	"sync"
	"unsafe"

	"github.com/teri-farti/noct-Messenger/client/native/utls_bridge/core"
)

var errSpace = errors.New("insufficient free disk space")
var vaultMu sync.Mutex
var active *core.Vault
var pending *core.Provisioning
var mount uint64

func dispatch(r *request) (any, error) {
	if r.Op == "work" {
		return solve(r)
	}
	switch r.Op {
	case "connect", "read", "write", "close":
		return socket(r)
	}
	vaultMu.Lock()
	defer vaultMu.Unlock()
	defer clear(r.Pin)
	for _, pin := range r.Pins {
		defer clear(pin)
	}
	if r.Op == "lock" || r.Op == "unlock" || r.Op == "erase" {
		mount++
		closeSockets()
		if active != nil {
			active.Close()
			active = nil
		}
	}
	switch r.Op {
	case "lock", "cancelSetup":
		pending.Clear()
		pending = nil
		return true, nil
	case "prepare":
		if active != nil {
			return nil, core.ErrInvalid
		}
		pending.Clear()
		pending = core.Prepare(r.Data)
		return true, nil
	case "matches":
		return core.Matches(r.Dir, r.ID), nil
	case "create":
		defer func() { pending.Clear(); pending = nil }()
		free, err := availableSpace(r.Dir)
		if err != nil {
			return nil, err
		}
		if free < uint64(r.Size)<<20 {
			return nil, errSpace
		}
		return core.EnrollPrepared(r.Dir, r.Size, r.Pins, r.Activity, pending, r.Data)
	case "erase":
		return true, core.ErasePrimary(r.Dir, r.ID)
	case "unlock":
		v, e := core.Unlock(r.Dir, r.ID, r.Pin)
		if e != nil {
			return nil, e
		}
		active = v
		return map[string]any{"mount": mount, "decoy": v.Decoy}, nil
	}
	if active == nil || r.Mount != mount {
		return nil, core.ErrInvalid
	}
	return mounted(active, r)
}

//export NoctInvoke
func NoctInvoke(input *C.char, n C.int) *C.char {
	if input == nil || n <= 0 || n > 1<<20 {
		return nil
	}
	b := C.GoBytes(unsafe.Pointer(input), n)
	defer clear(b)
	var r request
	if json.Unmarshal(b, &r) != nil {
		return nil
	}
	defer clear(r.Data)
	value, e := dispatch(&r)
	if errors.Is(e, errSpace) {
		return C.CString(`{"error":"space"}`)
	}
	if errors.Is(e, errNetwork) {
		return C.CString(`{"error":"network"}`)
	}
	if errors.Is(e, core.ErrPIN) {
		return C.CString(`{"error":"pin"}`)
	}
	if e != nil {
		return C.CString(`{"error":"rejected"}`)
	}
	out, e := json.Marshal(map[string]any{"value": value})
	if e != nil {
		return nil
	}
	defer clear(out)
	// Copy once into the caller-owned result, including room for the C terminator.
	mem := C.malloc(C.size_t(len(out) + 1))
	dst := unsafe.Slice((*byte)(mem), len(out)+1)
	copy(dst, out)
	dst[len(out)] = 0
	return (*C.char)(mem)
}

//export NoctFree
func NoctFree(p *C.char) {
	if p != nil {
		clear(unsafe.Slice((*byte)(unsafe.Pointer(p)), int(C.strlen(p))))
		C.free(unsafe.Pointer(p))
	}
}
