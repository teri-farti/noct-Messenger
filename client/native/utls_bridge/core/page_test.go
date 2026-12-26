package core

import (
	"database/sql"
	"testing"
	"time"
)

func TestPageCursor(t *testing.T) {
	dir := t.TempDir()
	codes := [][]byte{[]byte("123456"), []byte("234567"), []byte("345678")}
	id, e := Create(dir, 64, codes)
	if e != nil {
		t.Fatal(e)
	}
	v, e := Unlock(dir, id, codes[0])
	if e != nil {
		t.Fatal(e)
	}
	defer v.Close()
	peer := random(64)
	e = v.Update(func(tx *sql.Tx) error {
		for i := range 102 {
			msg := random(16)
			if _, e := tx.Exec("INSERT INTO sent VALUES (?,?,?,?)", msg, peer, []byte{byte(i)}, time.Now().Add(time.Hour).UnixMilli()); e != nil {
				return e
			}
			if _, e := tx.Exec("INSERT INTO timeline(peer,id,sent) VALUES (?,?,1)", peer, msg); e != nil {
				return e
			}
		}
		return nil
	})
	if e != nil {
		t.Fatal(e)
	}
	var cursor int64
	for page, n := range []int{50, 50, 2} {
		rows, e := v.Page(peer, cursor)
		if e != nil || len(rows) != n || int(rows[0].Data[0]) != 101-page*50 {
			t.Fatalf("page %d: %v, %d rows", page, e, len(rows))
		}
		cursor = rows[n-1].Seq
	}
}
