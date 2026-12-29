// Package group keeps who is in a group, and the locked results they send each
// other. It can't open any of those.
package group

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"time"

	"github.com/google/uuid"
	bolt "go.etcd.io/bbolt"
)

// Limits keep one member from filling the host's disk.
const (
	MaxBox        = 512 << 10
	maxMembers    = 100
	maxWaiting    = 20
	maxBoxes      = 20_000  // from one member to another
	maxSent       = 1 << 30 // bytes from one member in all
	partSize      = 1 << 20 // bytes in one answer, about
	waitingFor    = 7 * 24 * time.Hour
	schemaVersion = 1
)

var (
	ErrNotFound = errors.New("group: not found")
	ErrFull     = errors.New("group: full")
	ErrHost     = errors.New("group: the host can't be removed")
	// ErrRefused means that the caller may not do this, or not anymore.
	ErrRefused = errors.New("group: refused")
	// ErrTunnel means that another member has the same tunnel key.
	ErrTunnel = errors.New("group: this tunnel belongs to someone else")
)

// Member is someone in the group, or someone who waits for the host.
type Member struct {
	ID     uuid.UUID `json:"id"`
	Card   Card      `json:"card"`
	Tunnel string    `json:"tunnel"` // the public key of their tunnel
	Host   bool      `json:"host,omitempty"`
	Since  time.Time `json:"since"`
}

// Caller is who asks for a change. Each change looks them up again in its own
// transaction: they may have been removed since the request began.
type Caller struct {
	ID     uuid.UUID
	Tunnel string
}

func (c Caller) check(tx *bolt.Tx, asHost bool) error {
	m, ok := read(tx.Bucket(memberBucket), c.ID)
	if !ok || m.Tunnel != c.Tunnel || asHost && !m.Host {
		return ErrRefused
	}
	return nil
}

// CheckHost says whether someone is the host right now.
func (s *Store) CheckHost(c Caller) error {
	return s.db.View(func(tx *bolt.Tx) error { return c.check(tx, true) })
}

// Rename is for the host.
func (s *Store) Rename(c Caller, name string) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		if err := c.check(tx, true); err != nil {
			return err
		}
		return tx.Bucket(metaBucket).Put([]byte("name"), []byte(name))
	})
}

// Box is one locked result.
type Box struct {
	Number uint64    `json:"number"`
	From   uuid.UUID `json:"from"`
	Outing uuid.UUID `json:"outing"`
	// Revision is what the sender says. The signed one inside is what counts.
	Revision uint64 `json:"revision"`
	Body     []byte `json:"box"`
}

var (
	metaBucket    = []byte("meta")    // name, identity
	memberBucket  = []byte("members") // id -> Member
	waitingBucket = []byte("waiting") // id -> Member
	boxBucket     = []byte("boxes")   // recipient -> number -> Box
	indexBucket   = []byte("index")   // recipient -> sender and outing -> number
	sentBucket    = []byte("sent")    // sender -> bytes
)

// Store is one group in one file.
type Store struct{ db *bolt.DB }

// Open makes the file when there is none.
func Open(path string) (*Store, error) {
	db, err := bolt.Open(path, 0o600, &bolt.Options{Timeout: 2 * time.Second})
	if err != nil {
		return nil, fmt.Errorf("group: open %s: %w", path, err)
	}
	err = db.Update(func(tx *bolt.Tx) error {
		for _, name := range [][]byte{metaBucket, memberBucket, waitingBucket, boxBucket, indexBucket, sentBucket} {
			if _, err := tx.CreateBucketIfNotExists(name); err != nil {
				return err
			}
		}
		meta := tx.Bucket(metaBucket)
		if v := meta.Get([]byte("schema")); v != nil && (len(v) != 1 || v[0] > schemaVersion) {
			return errors.New("made by a newer version of this server")
		}
		return meta.Put([]byte("schema"), []byte{schemaVersion})
	})
	if err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("group: open %s: %w", path, err)
	}
	s := &Store{db: db}
	if _, err := s.ID(); err != nil {
		_ = db.Close()
		return nil, err
	}
	return s, nil
}

// ID is the group's own, made once. Phones sign it with everything they send, so
// nothing from one group counts in another.
func (s *Store) ID() (id uuid.UUID, err error) {
	err = s.db.Update(func(tx *bolt.Tx) error {
		meta := tx.Bucket(metaBucket)
		if v := meta.Get([]byte("id")); v != nil {
			id, err = uuid.FromBytes(v)
			return err
		}
		id = uuid.New()
		return meta.Put([]byte("id"), id[:])
	})
	return id, err
}

// OldRevisionError means that the server has a box for the outing that is as new
// or newer, such as when a slow request arrives late.
type OldRevisionError struct{ Latest uint64 }

func (e OldRevisionError) Error() string { return "group: there is a newer box" }

func (s *Store) Close() error { return s.db.Close() }

// Meta returns a saved value, or nil.
func (s *Store) Meta(key string) (value []byte, err error) {
	err = s.db.View(func(tx *bolt.Tx) error {
		value = bytes.Clone(tx.Bucket(metaBucket).Get([]byte(key)))
		return nil
	})
	return value, err
}

func (s *Store) SetMeta(key string, value []byte) error {
	return s.db.Update(func(tx *bolt.Tx) error { return tx.Bucket(metaBucket).Put([]byte(key), value) })
}

func read(b *bolt.Bucket, id uuid.UUID) (Member, bool) {
	var m Member
	v := b.Get(id[:])
	return m, v != nil && json.Unmarshal(v, &m) == nil
}

func write(b *bolt.Bucket, m Member) error {
	v, err := json.Marshal(m)
	if err != nil {
		return err
	}
	return b.Put(m.ID[:], v)
}

func all(b *bolt.Bucket) (members []Member, err error) {
	err = b.ForEach(func(_, v []byte) error {
		var m Member
		if err := json.Unmarshal(v, &m); err != nil {
			return err
		}
		members = append(members, m)
		return nil
	})
	return members, err
}

// View is what someone may see of the group.
type View struct {
	ID      uuid.UUID
	Name    string
	Me      Member
	IsIn    bool
	Members []Member // for members
	Waiting []Member // for the host
}

// Look finds who has a tunnel key, and what they may see. All of it is from one
// moment, so nobody sees more than they still may.
func (s *Store) Look(tunnel string) (view View, err error) {
	err = s.db.View(func(tx *bolt.Tx) error {
		in, err := all(tx.Bucket(memberBucket))
		if err != nil {
			return err
		}
		waiting, err := all(tx.Bucket(waitingBucket))
		if err != nil {
			return err
		}
		isMe := func(m Member) bool { return m.Tunnel == tunnel }
		if i := slices.IndexFunc(in, isMe); i >= 0 {
			view.Me, view.IsIn, view.Members = in[i], true, in
			if in[i].Host {
				view.Waiting = waiting
			}
		} else if i := slices.IndexFunc(waiting, isMe); i >= 0 {
			view.Me = waiting[i]
		} else {
			return ErrNotFound
		}
		meta := tx.Bucket(metaBucket)
		view.Name = string(meta.Get([]byte("name")))
		view.ID, err = uuid.FromBytes(meta.Get([]byte("id")))
		return err
	})
	return view, err
}

// Members returns who is in the group and who waits.
func (s *Store) Members() (in, waiting []Member, err error) {
	err = s.db.View(func(tx *bolt.Tx) error {
		if in, err = all(tx.Bucket(memberBucket)); err != nil {
			return err
		}
		waiting, err = all(tx.Bucket(waitingBucket))
		return err
	})
	return in, waiting, err
}

// Join adds someone with an invite, whose code was already checked. A member who
// joins again only gets a new tunnel. With asHost, they come in at once and take
// the place of the host before, who is gone: that is the way back after a phone
// was lost. It returns the tunnels that must be closed.
func (s *Store) Join(request Request, tunnel string, asHost bool, now time.Time) (isIn bool, closing []string, err error) {
	text, err := request.open(tunnel)
	if err != nil {
		return false, nil, err
	}
	err = s.db.Update(func(tx *bolt.Tx) error {
		closing = nil
		members, waiting := tx.Bucket(memberBucket), tx.Bucket(waitingBucket)
		m := Member{ID: text.ID, Card: request.Card, Tunnel: tunnel, Since: now}
		old, isKnown := read(members, m.ID)
		if isKnown {
			m.Since, m.Host = old.Since, old.Host
			if old.Tunnel != tunnel {
				closing = append(closing, old.Tunnel)
			}
		}
		if asHost {
			in, err := all(members)
			if err != nil {
				return err
			}
			for _, before := range in {
				if before.Host && before.ID != m.ID {
					if err := drop(tx, before); err != nil {
						return err
					}
					closing = append(closing, before.Tunnel)
				}
			}
			m.Host = true
		}
		// One tunnel for two people would leave open who is asking.
		in, err := all(members)
		if err != nil {
			return err
		}
		others, err := all(waiting)
		if err != nil {
			return err
		}
		for _, other := range append(in[:len(in):len(in)], others...) {
			if other.Tunnel == tunnel && other.ID != m.ID {
				return ErrTunnel
			}
		}
		if isKnown || asHost {
			if !isKnown && len(in) >= maxMembers {
				return ErrFull
			}
			isIn = true
			if err := waiting.Delete(m.ID[:]); err != nil {
				return err
			}
			return write(members, m)
		}
		// Someone who never got an answer makes room.
		count := 0
		for _, w := range others {
			if now.Sub(w.Since) > waitingFor {
				if err := waiting.Delete(w.ID[:]); err != nil {
					return err
				}
			} else if w.ID != m.ID {
				count++
			}
		}
		if count >= maxWaiting {
			return ErrFull
		}
		return write(waiting, m)
	})
	return isIn, closing, err
}

// Approve is for the host, and lets someone in who waits.
func (s *Store) Approve(c Caller, id uuid.UUID, now time.Time) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		if err := c.check(tx, true); err != nil {
			return err
		}
		members, waiting := tx.Bucket(memberBucket), tx.Bucket(waitingBucket)
		m, ok := read(waiting, id)
		if !ok {
			return ErrNotFound
		}
		if in, err := all(members); err != nil {
			return err
		} else if len(in) >= maxMembers {
			return ErrFull
		}
		m.Since = now
		if err := waiting.Delete(id[:]); err != nil {
			return err
		}
		return write(members, m)
	})
}

// SetCard takes a member's own new card, such as with another name.
func (s *Store) SetCard(c Caller, card Card) error {
	text, err := card.open()
	if err != nil {
		return err
	}
	if text.ID != c.ID {
		return errCard
	}
	return s.db.Update(func(tx *bolt.Tx) error {
		if err := c.check(tx, false); err != nil {
			return err
		}
		members := tx.Bucket(memberBucket)
		m, _ := read(members, c.ID)
		m.Card = card
		return write(members, m)
	})
}

// Remove forgets someone, with everything from them and for them. The host can
// remove anybody else, and everybody themselves. It returns their tunnel key, to
// close it.
func (s *Store) Remove(c Caller, id uuid.UUID) (tunnel string, err error) {
	err = s.db.Update(func(tx *bolt.Tx) error {
		members, waiting := tx.Bucket(memberBucket), tx.Bucket(waitingBucket)
		w, isWaiting := read(waiting, id)
		// Someone who waits can go, too.
		if isSelf := id == c.ID && isWaiting && w.Tunnel == c.Tunnel; !isSelf {
			if err := c.check(tx, id != c.ID); err != nil {
				return err
			}
		}
		if isWaiting {
			tunnel = w.Tunnel
			return waiting.Delete(id[:])
		}
		m, ok := read(members, id)
		switch {
		case !ok:
			return ErrNotFound
		case m.Host:
			return ErrHost
		}
		tunnel = m.Tunnel
		return drop(tx, m)
	})
	return tunnel, err
}

func drop(tx *bolt.Tx, m Member) error {
	members := tx.Bucket(memberBucket)
	in, err := all(members)
	if err != nil {
		return err
	}
	for _, other := range in {
		if other.ID != m.ID {
			if err := forget(tx, other.ID, m.ID); err != nil {
				return err
			}
		}
	}
	// What others sent to them doesn't count against those anymore.
	if err := refund(tx, m.ID); err != nil {
		return err
	}
	for _, name := range [][]byte{boxBucket, indexBucket} {
		if err := tx.Bucket(name).DeleteBucket(m.ID[:]); err != nil && !errors.Is(err, bolt.ErrBucketNotFound) {
			return err
		}
	}
	if err := tx.Bucket(sentBucket).Delete(m.ID[:]); err != nil {
		return err
	}
	return members.Delete(m.ID[:])
}

// forget deletes every box that one member sent to another.
func forget(tx *bolt.Tx, recipient, sender uuid.UUID) error {
	boxes, index := tx.Bucket(boxBucket).Bucket(recipient[:]), tx.Bucket(indexBucket).Bucket(recipient[:])
	if boxes == nil || index == nil {
		return nil
	}
	var keys, numbers [][]byte
	for c, k := index.Cursor(), []byte(nil); ; {
		var v []byte
		if k == nil {
			k, v = c.Seek(sender[:])
		} else {
			k, v = c.Next()
		}
		if k == nil || !bytes.HasPrefix(k, sender[:]) {
			break
		}
		keys, numbers = append(keys, bytes.Clone(k)), append(numbers, bytes.Clone(v))
	}
	for i := range keys {
		if err := index.Delete(keys[i]); err != nil {
			return err
		}
		if err := boxes.Delete(numbers[i]); err != nil {
			return err
		}
	}
	return nil
}

// refund takes the boxes for one member off what their senders have used.
func refund(tx *bolt.Tx, recipient uuid.UUID) error {
	boxes := tx.Bucket(boxBucket).Bucket(recipient[:])
	if boxes == nil {
		return nil
	}
	used := map[uuid.UUID]int64{}
	err := boxes.ForEach(func(_, v []byte) error {
		var box Box
		if err := json.Unmarshal(v, &box); err != nil {
			return err
		}
		used[box.From] += int64(len(box.Body))
		return nil
	})
	if err != nil {
		return err
	}
	for sender, size := range used {
		if err := addSent(tx, sender, -size); err != nil {
			return err
		}
	}
	return nil
}

func addSent(tx *bolt.Tx, sender uuid.UUID, change int64) error {
	b := tx.Bucket(sentBucket)
	var used int64
	if v := b.Get(sender[:]); len(v) == 8 {
		used = int64(binary.BigEndian.Uint64(v))
	}
	used = max(0, used+change)
	if change > 0 && used > maxSent {
		return ErrFull
	}
	return b.Put(sender[:], binary.BigEndian.AppendUint64(nil, uint64(used)))
}

// Put saves a box for a member, in the place of an older one of the same outing.
func (s *Store) Put(c Caller, recipient, outing uuid.UUID, revision uint64, body []byte) error {
	if len(body) > MaxBox {
		return ErrFull
	}
	sender := c.ID
	return s.db.Update(func(tx *bolt.Tx) error {
		if err := c.check(tx, false); err != nil {
			return err
		}
		if _, ok := read(tx.Bucket(memberBucket), recipient); !ok || recipient == sender {
			return ErrNotFound
		}
		boxes, err := tx.Bucket(boxBucket).CreateBucketIfNotExists(recipient[:])
		if err != nil {
			return err
		}
		index, err := tx.Bucket(indexBucket).CreateBucketIfNotExists(recipient[:])
		if err != nil {
			return err
		}
		key, change := append(bytes.Clone(sender[:]), outing[:]...), int64(len(body))
		if old := bytes.Clone(index.Get(key)); old != nil {
			var box Box
			if err := json.Unmarshal(boxes.Get(old), &box); err != nil {
				return err
			}
			if revision <= box.Revision {
				return OldRevisionError{Latest: box.Revision}
			}
			change -= int64(len(box.Body))
			if err := boxes.Delete(old); err != nil {
				return err
			}
		} else if count(index, sender) >= maxBoxes {
			return ErrFull
		}
		if err := addSent(tx, sender, change); err != nil {
			return err
		}
		// One count for everybody, which goes on when someone leaves and comes
		// back. Their phone only asks for what is after the last number it saw.
		number, err := tx.Bucket(boxBucket).NextSequence()
		if err != nil {
			return err
		}
		v, err := json.Marshal(Box{Number: number, From: sender, Outing: outing, Revision: revision, Body: body})
		if err != nil {
			return err
		}
		at := binary.BigEndian.AppendUint64(nil, number)
		if err := boxes.Put(at, v); err != nil {
			return err
		}
		return index.Put(key, at)
	})
}

func count(index *bolt.Bucket, sender uuid.UUID) (n int) {
	c := index.Cursor()
	for k, _ := c.Seek(sender[:]); k != nil && bytes.HasPrefix(k, sender[:]); k, _ = c.Next() {
		n++
	}
	return n
}

// After returns what came for a member after a number, oldest first, and
// whether there is more.
func (s *Store) After(c Caller, number uint64) (boxes []Box, more bool, err error) {
	recipient := c.ID
	err = s.db.View(func(tx *bolt.Tx) error {
		if err := c.check(tx, false); err != nil {
			return err
		}
		b := tx.Bucket(boxBucket).Bucket(recipient[:])
		if b == nil || number == ^uint64(0) {
			return nil
		}
		size, cursor := 0, b.Cursor()
		for k, v := cursor.Seek(binary.BigEndian.AppendUint64(nil, number+1)); k != nil; k, v = cursor.Next() {
			if size > 0 && size+len(v) > partSize {
				more = true
				return nil
			}
			var box Box
			if err := json.Unmarshal(v, &box); err != nil {
				return err
			}
			boxes, size = append(boxes, box), size+len(v)
		}
		return nil
	})
	return boxes, more, err
}
