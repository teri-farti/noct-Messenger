package relay

import "sync"

type shard struct {
	sync.Mutex
	online map[string]chan struct{}
}
type Registry struct{ parts [32]shard }

// Wakeups coalesce. The durable queue remains authoritative during reconnects.
func (r *Registry) Register(id []byte) (<-chan struct{}, func()) {
	s := &r.parts[id[0]&31]
	s.Lock()
	defer s.Unlock()
	if s.online == nil {
		s.online = map[string]chan struct{}{}
	}
	k := string(id)
	if prev := s.online[k]; prev != nil {
		close(prev)
	}
	ch := make(chan struct{}, 1)
	s.online[k] = ch
	ch <- struct{}{}
	return ch, func() {
		s.Lock()
		defer s.Unlock()
		if s.online[k] == ch {
			delete(s.online, k)
		}
	}
}
func (r *Registry) Notify(id []byte) {
	s := &r.parts[id[0]&31]
	s.Lock()
	defer s.Unlock()
	select {
	case s.online[string(id)] <- struct{}{}:
	default:
	}
}
