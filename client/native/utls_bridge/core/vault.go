package core

import (
	"bytes"
	"crypto/rand"
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"time"

	"golang.org/x/crypto/argon2"
)

var ErrPIN = errors.New("invalid PIN")

const reserve = 4096
const wrapSize = 16 + 24 + 32 + 16

// A Vault is confined to the serialized native command dispatcher. One writer per directory.
type Vault struct {
	file       *os.File
	key        []byte
	arena      int64
	Decoy      bool
	generation uint64
	db         *sql.DB
	refilled   bool
	staged     *replacement
}

func (v *Vault) Close() {
	clear(v.key)
	if v.db != nil {
		v.db.Close()
		v.db = nil
	}
	if v.file != nil {
		v.file.Close()
		v.file = nil
	}
}

func pinKey(pin, salt []byte) []byte { return argon2.IDKey(pin, salt, 3, 64*1024, 4, 32) }
func wrap(pin, key []byte, n byte) []byte {
	salt := random(16)
	k := pinKey(pin, salt)
	defer clear(k)
	return join(salt, encrypt(k, key, []byte{n}))
}
func Create(dir string, mib int, pins [][]byte) ([]byte, error) {
	return Enroll(dir, mib, pins, false)
}
func Enroll(dir string, mib int, pins [][]byte, notes bool) ([]byte, error) {
	return EnrollPrepared(dir, mib, pins, notes, nil, nil)
}
func EnrollPrepared(dir string, mib int, pins [][]byte, notes bool, p *Provisioning, profile []byte) ([]byte, error) {
	if len(profile) > 256<<10 {
		return nil, ErrInvalid
	}
	if (mib != 64 && mib != 128) || len(pins) != 3 {
		return nil, ErrInvalid
	}
	for n, p := range pins {
		if len(p) < 6 || len(p) > 128 {
			return nil, ErrInvalid
		}
		for _, q := range pins[:n] {
			if bytes.Equal(p, q) {
				return nil, ErrInvalid
			}
		}
	}
	return createVaultFile(dir, func(f *os.File) ([]byte, error) {
		return populateVault(f, mib, pins, notes, p, profile)
	})
}

// O_EXCL gives this operation ownership of exactly one new file. A short
// write or failed sync must not strand a partial vault and block enrollment.
func createVaultFile(dir string, populate func(*os.File) ([]byte, error)) ([]byte, error) {
	path := filepath.Join(dir, "vault.bin")
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_RDWR, 0600)
	if err != nil {
		return nil, err
	}
	original, err := f.Stat()
	if err != nil {
		f.Close()
		return nil, err
	}
	id, err := populate(f)
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		if current, e := os.Lstat(path); e == nil && os.SameFile(original, current) {
			err = errors.Join(err, os.Remove(path))
		}
		return nil, err
	}
	return id, nil
}

func populateVault(f *os.File, mib int, pins [][]byte, notes bool, p *Provisioning, profile []byte) ([]byte, error) {
	var e error
	block := make([]byte, 1<<20)
	for range mib {
		rand.Read(block)
		if _, e = f.Write(block); e != nil {
			return nil, e
		}
	}
	real, other := random(32), random(32)
	defer clear(real)
	defer clear(other)
	for j, key := range [][]byte{real, other, other} {
		if _, e = f.WriteAt(wrap(pins[j], key, byte(j)), int64(j*wrapSize)); e != nil {
			return nil, e
		}
	}
	for j, k := range [][]byte{real, other} {
		v := &Vault{file: f, key: k, arena: int64(mib << 19), Decoy: j == 1}
		if e = v.restore(nil); e != nil {
			if v.db != nil {
				v.db.Close()
			}
			return nil, e
		}
		e = v.Update(func(tx *sql.Tx) error {
			_, err := tx.Exec(schema)
			if err != nil {
				return err
			}
			if !v.Decoy {
				if p != nil && p.identity != nil {
					if err = save(tx, "keys", p.identity); err != nil {
						return err
					}
				}
				if len(profile) > 0 {
					return save(tx, "ui-v1", profile)
				}
			}
			if v.Decoy {
				_, err = tx.Exec("INSERT INTO notes(body) VALUES ('Shopping list'), ('Remember to water the plants')")
				if err == nil && notes {
					err = save(tx, "next-note", time.Now().Add(7*24*time.Hour).Unix())
				}
			}
			return err
		})
		if v.db != nil {
			v.db.Close()
		}
		if e != nil {
			return nil, e
		}
	}
	return fingerprint(f)
}
func fingerprint(f *os.File) ([]byte, error) {
	b := make([]byte, wrapSize*2)
	_, e := f.ReadAt(b, wrapSize)
	return digest(b), e
}
func checked(dir string, id []byte) (*os.File, int64, error) {
	path := filepath.Join(dir, "vault.bin")
	st, e := os.Lstat(path)
	if e != nil || !st.Mode().IsRegular() || (st.Size() != 64<<20 && st.Size() != 128<<20) {
		return nil, 0, ErrInvalid
	}
	f, e := os.OpenFile(path, os.O_RDWR, 0)
	if e != nil {
		return nil, 0, e
	}
	current, e := fingerprint(f)
	if e != nil || !bytes.Equal(current, id) {
		f.Close()
		return nil, 0, ErrInvalid
	}
	return f, st.Size() / 2, nil
}
func ErasePrimary(dir string, id []byte) error {
	f, _, e := checked(dir, id)
	if e != nil {
		return e
	}
	defer f.Close()
	return erase(f)
}
func erase(f *os.File) error {
	if _, e := f.WriteAt(random(wrapSize), 0); e != nil {
		return e
	}
	return f.Sync()
}

func Unlock(dir string, id, pin []byte) (*Vault, error) {
	f, size, e := checked(dir, id)
	if e != nil {
		return nil, e
	}
	v := &Vault{file: f, arena: size}
	success := false
	defer func() {
		if !success {
			v.Close()
		}
	}()
	var match int
	for n := range 3 {
		b := make([]byte, wrapSize)
		if _, e = f.ReadAt(b, int64(n*wrapSize)); e != nil {
			return nil, e
		}
		k := pinKey(pin, b[:16])
		key, err := decrypt(k, b[16:], []byte{byte(n)})
		clear(k)
		if err == nil {
			match = n
			v.key = key
		}
	}
	if v.key == nil {
		return nil, ErrPIN
	}
	v.Decoy = match != 0
	if match == 2 {
		if e = erase(f); e != nil {
			return nil, e
		}
	}
	// Read both small descriptors before allocating a snapshot. A torn
	// newest body falls back to the last complete generation.
	var banks [2]bankInfo
	for n := range banks {
		banks[n], e = v.readDescriptor(n)
		if e != nil {
			return nil, e
		}
	}
	if banks[1].version > banks[0].version {
		banks[0], banks[1] = banks[1], banks[0]
	}
	var latest []byte
	defer func() { clear(latest) }()
	for _, bank := range banks {
		if bank.version == 0 {
			continue
		}
		latest, e = v.readBody(bank)
		if e != nil {
			return nil, e
		}
		if latest != nil {
			v.generation = bank.version
			break
		}
	}
	if latest == nil {
		return nil, ErrInvalid
	}
	if e = v.restore(latest); e != nil {
		return nil, e
	}
	success = true
	return v, nil
}

func (v *Vault) bank(n int) (int64, int64, []byte) {
	size := (v.arena - reserve) / 2
	off := reserve + size*int64(n)
	if v.Decoy {
		off += v.arena
	}
	return off, size, be.AppendUint64(nil, uint64(off))
}

// Each commit first syncs a fresh ciphertext in the inactive bank. The final
// authenticated descriptor commits its length, generation and ciphertext hash.
const descriptor = 40 + 8 + 4 + 32

type bankInfo struct {
	offset, length int64
	version        uint64
	ad, meta       []byte
}

func (v *Vault) readDescriptor(n int) (bankInfo, error) {
	off, size, ad := v.bank(n)
	header := make([]byte, descriptor)
	if _, e := v.file.ReadAt(header, off); e != nil {
		return bankInfo{}, e
	}
	meta, e := decrypt(v.key, header, ad)
	if e != nil {
		return bankInfo{}, nil
	}
	length := int64(be.Uint32(meta[8:]))
	if length < 40 || length > size-descriptor {
		return bankInfo{}, ErrInvalid
	}
	return bankInfo{off + descriptor, length, be.Uint64(meta), ad, meta}, nil
}

func (v *Vault) readBody(bank bankInfo) ([]byte, error) {
	body := make([]byte, bank.length)
	if _, e := v.file.ReadAt(body, bank.offset); e != nil {
		return nil, e
	}
	if !bytes.Equal(digest(body), bank.meta[12:]) {
		return nil, nil
	}
	return decrypt(v.key, body, join(bank.ad, bank.meta[:8]))
}

const schema = `
CREATE TABLE state(k TEXT PRIMARY KEY, v BLOB NOT NULL);
CREATE TABLE notes(id INTEGER PRIMARY KEY,body TEXT NOT NULL);
CREATE TABLE pending_outbox(id BLOB PRIMARY KEY, data BLOB NOT NULL, expires INTEGER NOT NULL);
CREATE TABLE inbox(id BLOB PRIMARY KEY,peer BLOB NOT NULL, data BLOB,expires INTEGER NOT NULL);
` + historySchema
const historySchema = `
CREATE TABLE IF NOT EXISTS scheduled(id INTEGER PRIMARY KEY);
CREATE TABLE IF NOT EXISTS sent(id BLOB PRIMARY KEY,peer BLOB NOT NULL, data BLOB,expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS recalled(peer BLOB NOT NULL,id BLOB NOT NULL,expires INTEGER NOT NULL,PRIMARY KEY(peer,id));
CREATE INDEX IF NOT EXISTS inbox_expiry ON inbox(expires);
CREATE INDEX IF NOT EXISTS sent_expiry ON sent(expires);
CREATE INDEX IF NOT EXISTS outbox_expiry ON pending_outbox(expires);
CREATE INDEX IF NOT EXISTS recalled_expiry ON recalled(expires);
CREATE INDEX IF NOT EXISTS received_peer ON inbox(peer,expires);
CREATE INDEX IF NOT EXISTS sent_peer ON sent(peer,expires);
` + timelineSchema

func (v *Vault) Update(fn func(*sql.Tx) error) error {
	if v.db == nil {
		return ErrInvalid
	}
	tx, e := v.db.Begin()
	if e != nil {
		return e
	}
	defer tx.Rollback()
	if v.generation != 0 {
		now := time.Now().UnixMilli()
		for _, q := range []string{"DELETE FROM inbox WHERE expires<=?", "DELETE FROM sent WHERE expires<=?", "DELETE FROM pending_outbox WHERE expires<=?", "DELETE FROM recalled WHERE expires<=?"} {
			if _, e = tx.Exec(q, now); e != nil {
				return e
			}
		}
	}
	if e = fn(tx); e != nil {
		return e
	}
	if e = tx.Commit(); e != nil {
		return e
	}
	if e = v.flush(); e != nil {
		v.Close()
	}
	return e
}
func (v *Vault) Note(now time.Time) error {
	if !v.Decoy {
		return ErrInvalid
	}
	return v.Update(func(tx *sql.Tx) error {
		_, e := tx.Exec("INSERT INTO notes(body) VALUES (?)", "Week of "+now.Format("02 Jan 2006")+" — groceries, laundry, plants")
		if e == nil {
			_, e = tx.Exec(`INSERT INTO scheduled VALUES(last_insert_rowid());
				DELETE FROM notes WHERE id IN (SELECT id FROM scheduled ORDER BY id DESC LIMIT -1 OFFSET 32);
				DELETE FROM scheduled WHERE id NOT IN (SELECT id FROM notes);`)
		}
		if e != nil {
			return e
		}
		return save(tx, "next-note", now.Add(7*24*time.Hour).Unix())
	})
}

// Tick never retains a PIN. On the first authorized session after a missed
// interval, generate one note and start a fresh interval.
func (v *Vault) Tick(now time.Time) (int64, error) {
	if v.db == nil || !v.Decoy {
		return 0, ErrInvalid
	}
	var due int64
	if e := load(v.db, "next-note", &due); errors.Is(e, sql.ErrNoRows) {
		return 0, nil
	} else if e != nil {
		return 0, e
	}
	if due <= now.Unix() {
		if e := v.Note(now); e != nil {
			return 0, e
		}
		return int64(7 * 24 * time.Hour / time.Second), nil
	}
	return due - now.Unix(), nil
}
