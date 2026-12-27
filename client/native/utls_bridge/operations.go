package main

import (
	"crypto/sha256"
	"encoding/binary"
	"github.com/teri-farti/noct-Messenger/client/native/utls_bridge/core"
	"math/bits"
	"time"
)

type request struct {
	Activity                    bool
	Mount                       uint64
	Proxy                       string
	Invite                      []byte
	Handle                      int64
	Op, Dir                     string
	Size                        int
	ID, Pin, Peer, Bundle, Data []byte
	Pins, IDs                   [][]byte
	Expires                     int64
}

func solve(r *request) (uint64, error) {
	if len(r.Data) != 32 || len(r.Peer) != 64 || r.Size < 1 || r.Size > 22 {
		return 0, core.ErrInvalid
	}
	var b [104]byte
	copy(b[:], r.Data)
	copy(b[32:], r.Peer)
	for n := uint64(0); n < 1<<27; n++ {
		binary.BigEndian.PutUint64(b[96:], n)
		out := sha256.Sum256(b[:])
		if bits.LeadingZeros32(binary.BigEndian.Uint32(out[:])) >= r.Size {
			return n, nil
		}
	}
	return 0, core.ErrInvalid
}

func mounted(active *core.Vault, r *request) (any, error) {
	switch r.Op {
	case "primary":
		return !active.Decoy, nil
	case "profile":
		return active.Profile()
	case "saveProfile":
		return true, active.SaveProfile(r.Data)
	case "page":
		return active.Page(r.Peer, r.Handle)
	case "activity":
		return active.Activity()
	case "setActivity":
		return true, active.SetActivity(r.Activity)
	case "stagePin":
		if len(r.Pins) != 2 {
			return nil, core.ErrInvalid
		}
		return active.StagePIN(r.Size, r.Pins[0], r.Pins[1])
	case "commitPin":
		return true, active.CommitPIN(r.ID)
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
	case "ackMany":
		return true, active.AckMany(r.IDs)
	case "ack":
		return true, active.Ack(r.ID)
	case "note":
		return true, active.Note(time.Now())
	case "tick":
		return active.Tick(time.Now())
	}
	return nil, core.ErrInvalid
}
