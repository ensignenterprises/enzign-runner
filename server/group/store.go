// Package group keeps who is in a group, and the locked results they send each
// other. It can't open any of those.
package group

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/google/uuid"
	bolt "go.etcd.io/bbolt"
)

// Limits keep one member from filling the host's disk.
const (
	MaxBox        = 256 << 10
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
)

// Member is someone in the group, or someone who waits for the host.
type Member struct {
	ID     uuid.UUID `json:"id"`
	Card   Card      `json:"card"`
	Tunnel string    `json:"tunnel"` // the public key of their tunnel
	Host   bool      `json:"host,omitempty"`
	Since  time.Time `json:"since"`
}

// Box is one locked result. Without a body it was taken back.
type Box struct {
	Number uint64    `json:"number"`
	From   uuid.UUID `json:"from"`
	Outing uuid.UUID `json:"outing"`
	Body   []byte    `json:"box,omitempty"`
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
	return &Store{db: db}, nil
}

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

// ByTunnel finds who has a tunnel key, and whether the host let them in.
func (s *Store) ByTunnel(key string) (found Member, isIn bool, err error) {
	err = s.db.View(func(tx *bolt.Tx) error {
		for _, name := range [][]byte{memberBucket, waitingBucket} {
			members, err := all(tx.Bucket(name))
			if err != nil {
				return err
			}
			for _, m := range members {
				if m.Tunnel == key {
					found, isIn = m, bytes.Equal(name, memberBucket)
					return nil
				}
			}
		}
		return ErrNotFound
	})
	return found, isIn, err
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

// Join adds someone with an invite, whose code was already checked. A host comes
// in at once. A member who joins again only gets a new tunnel, and the old one
// comes back to be closed.
func (s *Store) Join(request Request, tunnel string, asHost bool, now time.Time) (isIn bool, oldTunnel string, err error) {
	text, err := request.open(tunnel)
	if err != nil {
		return false, "", err
	}
	card := request.Card
	err = s.db.Update(func(tx *bolt.Tx) error {
		members, waiting := tx.Bucket(memberBucket), tx.Bucket(waitingBucket)
		m := Member{ID: text.ID, Card: card, Tunnel: tunnel, Since: now}
		if old, ok := read(members, m.ID); ok || asHost {
			if ok {
				m.Since, m.Host = old.Since, old.Host
				if old.Tunnel != tunnel {
					oldTunnel = old.Tunnel
				}
			}
			if !ok && members.Stats().KeyN >= maxMembers {
				return ErrFull
			}
			m.Host, isIn = m.Host || asHost, true
			if err := waiting.Delete(m.ID[:]); err != nil {
				return err
			}
			return write(members, m)
		}
		// Someone who never got an answer makes room.
		old, err := all(waiting)
		if err != nil {
			return err
		}
		count := 0
		for _, w := range old {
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
	return isIn, oldTunnel, err
}

// Approve lets someone in who waits.
func (s *Store) Approve(id uuid.UUID, now time.Time) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		members, waiting := tx.Bucket(memberBucket), tx.Bucket(waitingBucket)
		m, ok := read(waiting, id)
		if !ok {
			return ErrNotFound
		}
		if members.Stats().KeyN >= maxMembers {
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
func (s *Store) SetCard(id uuid.UUID, card Card) error {
	text, err := card.open()
	if err != nil {
		return err
	}
	if text.ID != id {
		return errCard
	}
	return s.db.Update(func(tx *bolt.Tx) error {
		members := tx.Bucket(memberBucket)
		m, ok := read(members, id)
		if !ok {
			return ErrNotFound
		}
		m.Card = card
		return write(members, m)
	})
}

// Remove forgets someone, with everything from them and for them. It returns
// their tunnel key, to close it.
func (s *Store) Remove(id uuid.UUID) (tunnel string, err error) {
	err = s.db.Update(func(tx *bolt.Tx) error {
		members, waiting := tx.Bucket(memberBucket), tx.Bucket(waitingBucket)
		if m, ok := read(waiting, id); ok {
			tunnel = m.Tunnel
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
		in, err := all(members)
		if err != nil {
			return err
		}
		for _, other := range in {
			if other.ID == id {
				continue
			}
			if err := forget(tx, other.ID, id); err != nil {
				return err
			}
		}
		// Others can send to them no more, so what they sent counts for less.
		if err := refund(tx, id); err != nil {
			return err
		}
		for _, name := range [][]byte{boxBucket, indexBucket} {
			if err := tx.Bucket(name).DeleteBucket(id[:]); err != nil && !errors.Is(err, bolt.ErrBucketNotFound) {
				return err
			}
		}
		if err := tx.Bucket(sentBucket).Delete(id[:]); err != nil {
			return err
		}
		return members.Delete(id[:])
	})
	return tunnel, err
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

// Put saves a box for a member, in the place of an older one of the same
// outing. An empty body takes it back.
func (s *Store) Put(recipient, sender, outing uuid.UUID, body []byte) error {
	if len(body) > MaxBox {
		return ErrFull
	}
	return s.db.Update(func(tx *bolt.Tx) error {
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
			change -= int64(len(box.Body))
			if err := boxes.Delete(old); err != nil {
				return err
			}
		} else if len(body) == 0 {
			return ErrNotFound
		} else if count(index, sender) >= maxBoxes {
			return ErrFull
		}
		if err := addSent(tx, sender, change); err != nil {
			return err
		}
		number, err := boxes.NextSequence()
		if err != nil {
			return err
		}
		v, err := json.Marshal(Box{Number: number, From: sender, Outing: outing, Body: body})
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
func (s *Store) After(recipient uuid.UUID, number uint64) (boxes []Box, more bool, err error) {
	err = s.db.View(func(tx *bolt.Tx) error {
		b := tx.Bucket(boxBucket).Bucket(recipient[:])
		if b == nil || number == ^uint64(0) {
			return nil
		}
		size, c := 0, b.Cursor()
		for k, v := c.Seek(binary.BigEndian.AppendUint64(nil, number+1)); k != nil; k, v = c.Next() {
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
