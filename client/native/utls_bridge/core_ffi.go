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
	"time"
	"unsafe"

	"github.com/teri-farti/noct-Messenger/client/native/utls_bridge/core"
)

var vaultMu sync.Mutex
var active *core.Vault
var mount uint64

type request struct {
	Activity                    bool
	Mount                       uint64
	Proxy                       string
	Invite                      []byte
	Handle                      int64
	Op, Dir                     string
	Size                        int
	ID, Pin, Peer, Bundle, Data []byte
	Pins                        [][]byte
	Expires                     int64
}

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
	case "lock":
		return true, nil
	case "create":
		return core.Enroll(r.Dir, r.Size, r.Pins, r.Activity)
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
	switch r.Op {
	case "pair":
		return active.Pair()
	case "sender":
		return active.Sender(r.Data)
	case "refilled":
		return active.Refilled(), nil
	case "published":
		active.Published()
		return true, nil
	case "inbox", "sent":
		return active.History(r.Peer, r.Op == "sent")
	case "notes":
		return active.Notes()
	case "addNote":
		return true, active.AddNote(r.Data)
	case "hasSession":
		return active.HasSession(r.Peer)
	case "bundles":
		return active.Bundles()
	case "Auth", "Invite":
		return active.Sign(r.Op, r.Data)
	case "safety":
		p, e := active.Pair()
		if e != nil {
			return nil, e
		}
		return core.SafetyNumber(p, r.Peer)
	case "send":
		return active.Send(r.Peer, r.Bundle, r.Data, r.Expires)
	case "receive":
		return active.Receive(r.Peer, r.Data, time.Now())
	case "pending":
		return active.Pending()
	case "ack":
		return true, active.Ack(r.ID)
	case "note":
		return true, active.Note(time.Now())
	case "tick":
		return active.Tick(time.Now())
	}
	return nil, core.ErrInvalid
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
	return (*C.char)(C.CBytes(append(out, 0)))
}

//export NoctFree
func NoctFree(p *C.char) {
	if p != nil {
		clear(unsafe.Slice((*byte)(unsafe.Pointer(p)), int(C.strlen(p))))
		C.free(unsafe.Pointer(p))
	}
}
