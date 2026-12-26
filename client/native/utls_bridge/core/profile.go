package core

import (
	"bytes"
	"crypto/ed25519"
	"database/sql"
	"errors"
	"time"

	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

// Provisioning remains inside the native dispatcher until enrollment or cancellation.
type Provisioning struct{ identity *Identity }

func Prepare(samples []byte) *Provisioning {
	i := NewIdentity()
	// Touch samples are supplemental. Never derive a secret from gestures alone.
	if len(samples) > 0 {
		seed := digest(i.Ed[:ed25519.SeedSize], samples)
		clear(i.Ed)
		i.Ed = ed25519.NewKeyFromSeed(seed)
		clear(seed)
	}
	return &Provisioning{i}
}
func (p *Provisioning) Clear() {
	if p != nil && p.identity != nil {
		p.identity.wipe()
		p.identity = nil
	}
}

func (v *Vault) Profile() ([]byte, error) {
	if v.db == nil {
		return nil, ErrInvalid
	}
	var data []byte
	e := load(v.db, "ui-v1", &data)
	if errors.Is(e, sql.ErrNoRows) {
		return []byte("{}"), nil
	}
	return data, e
}
func (v *Vault) SaveProfile(data []byte) error {
	if len(data) > 256<<10 {
		return ErrInvalid
	}
	return v.Update(func(tx *sql.Tx) error { return save(tx, "ui-v1", data) })
}
func (v *Vault) Activity() (bool, error) {
	if v.db == nil || !v.Decoy {
		return false, ErrInvalid
	}
	var due int64
	e := load(v.db, "next-note", &due)
	if errors.Is(e, sql.ErrNoRows) {
		return false, nil
	}
	return due > 0, e
}
func (v *Vault) SetActivity(enabled bool) error {
	if !v.Decoy {
		return ErrInvalid
	}
	return v.Update(func(tx *sql.Tx) error {
		if enabled {
			return save(tx, "next-note", time.Now().Add(7*24*time.Hour).Unix())
		}
		_, e := tx.Exec("DELETE FROM state WHERE k='next-note'")
		return e
	})
}

// Stage just one replacement. No plaintext slot key leaves Go. Only a
// primary mount may change PINs. Verify the current target without mounting it.
type replacement struct {
	index    int
	data, id []byte
}

func (v *Vault) StagePIN(index int, old, next []byte) ([]byte, error) {
	if v.db == nil || v.Decoy || index < 0 || index > 2 || len(next) < 6 || len(next) > 128 {
		return nil, ErrInvalid
	}
	v.staged = nil
	header := make([]byte, 3*wrapSize)
	if _, e := v.file.ReadAt(header, 0); e != nil {
		return nil, e
	}
	unwrap := func(n int, pin []byte) ([]byte, error) {
		b := header[n*wrapSize : (n+1)*wrapSize]
		k := pinKey(pin, b[:16])
		defer clear(k)
		return decrypt(k, b[16:], []byte{byte(n)})
	}
	key, e := unwrap(index, old)
	if e != nil {
		return nil, ErrPIN
	}
	defer clear(key)
	for n := range 3 {
		if existing, err := unwrap(n, next); err == nil {
			clear(existing)
			return nil, ErrInvalid
		}
	}
	data := wrap(next, key, byte(index))
	copy(header[index*wrapSize:], data)
	id := digest(header[wrapSize:])
	v.staged = &replacement{index, data, id}
	return id, nil
}
func (v *Vault) CommitPIN(id []byte) error {
	r := v.staged
	v.staged = nil
	if v.db == nil || r == nil || !bytes.Equal(r.id, id) {
		return ErrInvalid
	}
	if _, e := v.file.WriteAt(r.data, int64(r.index*wrapSize)); e != nil {
		return e
	}
	return v.file.Sync()
}
func Matches(dir string, id []byte) bool {
	f, _, e := checked(dir, id)
	if e != nil {
		return false
	}
	f.Close()
	return true
}

type Entry struct {
	Seq, Expires int64
	Sent         bool
	Data         []byte
}

const timelineSchema = `
CREATE TABLE IF NOT EXISTS timeline(seq INTEGER PRIMARY KEY AUTOINCREMENT,peer BLOB NOT NULL,id BLOB NOT NULL,sent INTEGER NOT NULL, UNIQUE(id,sent));
CREATE INDEX IF NOT EXISTS thread_seq ON timeline(peer,seq);
CREATE TRIGGER IF NOT EXISTS sent_cleanup AFTER DELETE ON sent BEGIN DELETE FROM timeline WHERE id=OLD.id AND sent=1; END;
CREATE TRIGGER IF NOT EXISTS inbox_cleanup AFTER DELETE ON inbox BEGIN DELETE FROM timeline WHERE id=OLD.id AND sent=0; END;
`

func indexPayload(tx *sql.Tx, p *pb.DecryptedPayload, peer []byte, sent bool) error {
	if p.GetMedia() == nil && p.GetText() == "" {
		return nil
	}
	_, e := tx.Exec("INSERT OR IGNORE INTO timeline(peer,id,sent) VALUES(?,?,?)", peer, p.MessageId, sent)
	return e
}
func (v *Vault) Page(peer []byte, before int64) ([]Entry, error) {
	if v.db == nil || len(peer) != 64 || before < 0 {
		return nil, ErrInvalid
	}
	if before == 0 {
		before = 1<<63 - 1
	}
	rows, e := v.db.Query(`SELECT t.seq,t.sent,COALESCE(s.data,i.data),COALESCE(s.expires,i.expires)
 FROM timeline t LEFT JOIN sent s ON t.sent=1 AND s.id=t.id AND s.peer=t.peer
 LEFT JOIN inbox i ON t.sent=0 AND i.id=t.id AND i.peer=t.peer
 WHERE t.peer=? AND t.seq<? AND COALESCE(s.data,i.data) IS NOT NULL AND COALESCE(s.expires,i.expires)>?
 ORDER BY t.seq DESC LIMIT 50`, peer, before, time.Now().UnixMilli())
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	list := make([]Entry, 0, 50)
	for rows.Next() {
		var row Entry
		if e = rows.Scan(&row.Seq, &row.Sent, &row.Data, &row.Expires); e != nil {
			return nil, e
		}
		list = append(list, row)
	}
	return list, rows.Err()
}
