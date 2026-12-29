package group

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/google/uuid"
)

// phone is a made-up member.
type phone struct {
	t      *testing.T
	key    *ecdsa.PrivateKey
	id     uuid.UUID
	tunnel string
	card   Card
}

func newPhone(t *testing.T, name string) *phone {
	t.Helper()
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	p := &phone{t: t, key: k, tunnel: "nodekey:" + rand.Text()}
	p.id = personID(p.public())
	p.card = p.signed(name)
	return p
}

func (p *phone) public() []byte {
	b, err := p.key.PublicKey.Bytes()
	if err != nil {
		p.t.Fatal(err)
	}
	return b
}

func (p *phone) sign(text []byte) []byte {
	digest := sha256.Sum256(text)
	b, err := ecdsa.SignASN1(rand.Reader, p.key, digest[:])
	if err != nil {
		p.t.Fatal(err)
	}
	return b
}

func (p *phone) signed(name string) Card {
	text, err := json.Marshal(cardText{Version: 1, ID: p.id, Name: name, Box: p.public()})
	if err != nil {
		p.t.Fatal(err)
	}
	return Card{Version: 1, Card: string(text), Key: p.public(), Signature: p.sign(text)}
}

func (p *phone) request() Request {
	return Request{Code: "CODE", Card: p.card, Proof: p.sign(ProofText("CODE", p.tunnel))}
}

type fakeInviter struct{ closed []string }

func (f *fakeInviter) Invite(_ context.Context, validFor time.Duration) (string, time.Time, func(), error) {
	return "enzign-runner://join?x", time.Unix(0, 0).Add(validFor), func() {}, nil
}
func (f *fakeInviter) Disconnect(tunnel string) { f.closed = append(f.closed, tunnel) }

func (p *phone) caller() Caller { return Caller{ID: p.id, Tunnel: p.tunnel} }

type world struct {
	t       *testing.T
	store   *Store
	handler http.Handler
	inviter *fakeInviter
}

func newWorld(t *testing.T) *world {
	t.Helper()
	store, err := Open(filepath.Join(t.TempDir(), "group.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	inviter := &fakeInviter{}
	api := &API{Store: store, Inviter: inviter, Log: slog.New(slog.DiscardHandler), Now: time.Now}
	return &world{t: t, store: store, handler: api.Handler(), inviter: inviter}
}

func (w *world) join(p *phone, asHost bool) bool {
	w.t.Helper()
	isIn, _, err := w.store.Join(p.request(), p.tunnel, asHost, time.Now())
	if err != nil {
		w.t.Fatal(err)
	}
	return isIn
}

// in adds a member whom the host let in.
func (w *world) in(name string) *phone {
	w.t.Helper()
	p := newPhone(w.t, name)
	w.join(p, false)
	err := w.store.db.Update(func(tx *boltTx) error {
		m, _ := read(tx.Bucket(waitingBucket), p.id)
		return errors.Join(tx.Bucket(waitingBucket).Delete(p.id[:]), write(tx.Bucket(memberBucket), m))
	})
	if err != nil {
		w.t.Fatal(err)
	}
	return p
}

func (w *world) call(p *phone, method, path string, body []byte, want int) []byte {
	w.t.Helper()
	r := httptest.NewRequest(method, path, bytes.NewReader(body))
	if p != nil {
		r = r.WithContext(WithTunnel(r.Context(), p.tunnel))
	}
	answer := httptest.NewRecorder()
	w.handler.ServeHTTP(answer, r)
	if answer.Code != want {
		w.t.Fatalf("%s %s = %d, want %d", method, path, answer.Code, want)
	}
	return answer.Body.Bytes()
}

func (w *world) boxes(p *phone, after uint64) (boxes []Box, more bool) {
	w.t.Helper()
	var answer struct {
		Boxes []Box
		More  bool
	}
	if err := json.Unmarshal(w.call(p, "GET", fmt.Sprintf("/v1/boxes?after=%d", after), nil, 200), &answer); err != nil {
		w.t.Fatal(err)
	}
	return answer.Boxes, answer.More
}

// lastRevision goes up with each box, as a phone would do it.
var lastRevision atomic.Uint64

func boxAt(to *phone, outing uuid.UUID) string {
	return fmt.Sprintf("/v1/boxes/%s/%s?revision=%d", to.id, outing, lastRevision.Add(1))
}

func TestJoiningNeedsTheHost(t *testing.T) {
	w := newWorld(t)
	host, maya := newPhone(t, "Rae"), newPhone(t, "Maya")
	if !w.join(host, true) || w.join(maya, false) {
		t.Fatal("only the host comes in at once")
	}
	w.call(maya, "GET", "/v1/boxes?after=0", nil, 403)
	w.call(maya, "PUT", boxAt(host, uuid.New()), []byte("x"), 403)
	var view groupView
	_ = json.Unmarshal(w.call(maya, "GET", "/v1/group", nil, 200), &view)
	if view.IsIn || view.Members != nil || view.Waiting != nil {
		t.Fatalf("someone who waits sees %+v", view)
	}
	// Nobody lets themselves in.
	w.call(maya, "POST", "/v1/members/"+maya.id.String()+"/approve", nil, 403)
	_ = json.Unmarshal(w.call(host, "GET", "/v1/group", nil, 200), &view)
	if len(view.Members) != 1 || len(view.Waiting) != 1 || view.Waiting[0].Card.Card != maya.card.Card {
		t.Fatalf("the host sees %+v", view)
	}
	w.call(host, "POST", "/v1/members/"+maya.id.String()+"/approve", nil, 204)
	view = groupView{}
	_ = json.Unmarshal(w.call(maya, "GET", "/v1/group", nil, 200), &view)
	if !view.IsIn || len(view.Members) != 2 || view.Waiting != nil {
		t.Fatalf("a member sees %+v", view)
	}
	w.call(nil, "GET", "/v1/group", nil, 401)
	w.call(newPhone(t, "X"), "GET", "/v1/group", nil, 401)
}

func TestNobodyJoinsAsSomeoneElse(t *testing.T) {
	w := newWorld(t)
	host, thief := newPhone(t, "Rae"), newPhone(t, "Thief")
	w.join(host, true)
	ownProof, otherTunnel := thief.request(), host.request()
	ownProof.Card = host.card
	otherCode := host.request()
	otherCode.Code = "OTHER"
	renamed := thief.request()
	renamed.Card.Card = strings.Replace(renamed.Card.Card, "Thief", "Rae", 1)
	for name, request := range map[string]Request{
		"the host's card": ownProof, "the host's old proof": otherTunnel, "another invite's proof": otherCode,
		"a changed card": renamed, "nothing": {},
	} {
		if _, _, err := w.store.Join(request, thief.tunnel, false, time.Now()); !errors.Is(err, errCard) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if view, err := w.store.Look(host.tunnel); err != nil || view.Me.ID != host.id {
		t.Fatal("the host lost their place")
	}
	// The host's own new phone keeps their place, and the old tunnel closes.
	old := host.tunnel
	host.tunnel = "nodekey:new"
	isIn, closed, err := w.store.Join(host.request(), host.tunnel, false, time.Now())
	if err != nil || !isIn || len(closed) != 1 || closed[0] != old {
		t.Fatal(isIn, closed, err)
	}
	if view, _ := w.store.Look(host.tunnel); !view.Me.Host {
		t.Fatal("no host anymore")
	}
}

func TestCardsAreChecked(t *testing.T) {
	w := newWorld(t)
	host, maya := newPhone(t, "Rae"), w.in("Maya")
	w.join(host, true)
	put := func(card Card, want int) {
		t.Helper()
		body, _ := json.Marshal(card)
		w.call(maya, "PUT", "/v1/card", body, want)
	}
	put(maya.signed("Maya R"), 204)
	put(host.card, 400)
	for _, name := range []string{"", " Maya", "a\nb", "\x1b[2J", strings.Repeat("x", 41), "\u2028"} {
		put(maya.signed(name), 400)
	}
	w.call(maya, "PUT", "/v1/card", []byte("{"), 400)
}

func TestBoxesArriveInOrder(t *testing.T) {
	w := newWorld(t)
	maya, theo, priya := w.in("Maya"), w.in("Theo"), w.in("Priya")
	first, second := uuid.New(), uuid.New()
	w.call(maya, "PUT", boxAt(theo, first), []byte("one"), 204)
	w.call(priya, "PUT", boxAt(theo, first), []byte("two"), 204)
	w.call(maya, "PUT", boxAt(theo, second), []byte("three"), 204)
	got, _ := w.boxes(theo, 0)
	if len(got) != 3 || string(got[0].Body) != "one" || got[0].From != maya.id || got[1].From != priya.id {
		t.Fatalf("%+v", got)
	}
	last := got[2].Number
	if again, _ := w.boxes(theo, last); len(again) != 0 {
		t.Fatal("old boxes came again")
	}
	w.call(maya, "PUT", boxAt(theo, first), []byte("new"), 204)
	got, _ = w.boxes(theo, last)
	if len(got) != 1 || string(got[0].Body) != "new" || got[0].Number <= last {
		t.Fatalf("%+v", got)
	}
	if all, _ := w.boxes(theo, 0); len(all) != 3 {
		t.Fatalf("%d boxes, and an old version may not stay", len(all))
	}
	if other, _ := w.boxes(priya, 0); len(other) != 0 {
		t.Fatal("someone got another one's boxes")
	}
	w.call(maya, "PUT", boxAt(maya, first), []byte("x"), 404)
	w.call(maya, "PUT", boxAt(newPhone(t, "X"), first), []byte("x"), 404)
	w.call(maya, "PUT", boxAt(theo, first), nil, 400)
	w.call(maya, "PUT", boxAt(theo, first), make([]byte, MaxBox+1), 413)
	w.call(maya, "PUT", "/v1/boxes/x/y?revision=1", []byte("x"), 400)
	for _, revision := range []string{"", "0", "-1", "x", "9223372036854775808"} {
		w.call(maya, "PUT", "/v1/boxes/"+theo.id.String()+"/"+first.String()+"?revision="+revision, []byte("x"), 400)
	}
	for _, after := range []string{"", "-1", "x"} {
		w.call(theo, "GET", "/v1/boxes?after="+after, nil, 400)
	}
	w.call(theo, "GET", "/v1/boxes?after=18446744073709551615", nil, 200)
}

func TestManyBoxesComeInParts(t *testing.T) {
	w := newWorld(t)
	maya, theo := w.in("Maya"), w.in("Theo")
	for range 12 {
		w.call(maya, "PUT", boxAt(theo, uuid.New()), make([]byte, 200<<10), 204)
	}
	var after uint64
	parts, count := 0, 0
	for more := true; more; parts++ {
		var got []Box
		got, more = w.boxes(theo, after)
		if len(got) == 0 {
			t.Fatal("an empty part")
		}
		after, count = got[len(got)-1].Number, count+len(got)
	}
	if count != 12 || parts < 3 {
		t.Fatalf("%d boxes in %d parts", count, parts)
	}
}

func TestRemovingForgetsEverything(t *testing.T) {
	w := newWorld(t)
	host := newPhone(t, "Rae")
	w.join(host, true)
	maya, theo := w.in("Maya"), w.in("Theo")
	for _, way := range [][2]*phone{{maya, theo}, {theo, maya}, {maya, host}, {host, maya}, {theo, host}} {
		w.call(way[0], "PUT", boxAt(way[1], uuid.New()), []byte("x"), 204)
	}
	w.call(theo, "DELETE", "/v1/members/"+maya.id.String(), nil, 403)
	w.call(host, "DELETE", "/v1/members/"+host.id.String(), nil, 409)
	w.call(host, "DELETE", "/v1/members/"+maya.id.String(), nil, 204)
	w.call(maya, "GET", "/v1/group", nil, 401)
	if len(w.inviter.closed) != 1 || w.inviter.closed[0] != maya.tunnel {
		t.Fatal("their tunnel stays open")
	}
	if got, _ := w.boxes(theo, 0); len(got) != 0 {
		t.Fatalf("%+v", got)
	}
	if got, _ := w.boxes(host, 0); len(got) != 1 || got[0].From != theo.id {
		t.Fatalf("%+v", got)
	}
	// Someone who comes back starts over.
	w.join(maya, false)
	w.call(maya, "GET", "/v1/boxes?after=0", nil, 403)
	w.call(host, "POST", "/v1/members/"+maya.id.String()+"/approve", nil, 204)
	if got, _ := w.boxes(maya, 0); len(got) != 0 {
		t.Fatalf("%+v", got)
	}
	// Anybody can leave.
	w.call(theo, "DELETE", "/v1/members/"+theo.id.String(), nil, 204)
}

func TestNobodyFillsTheDisk(t *testing.T) {
	w := newWorld(t)
	maya, theo := w.in("Maya"), w.in("Theo")
	used := func() (n int64) {
		_ = w.store.db.View(func(tx *boltTx) error {
			if v := tx.Bucket(sentBucket).Get(maya.id[:]); v != nil {
				n = int64(v[7]) | int64(v[6])<<8 | int64(v[5])<<16 | int64(v[4])<<24
			}
			return nil
		})
		return n
	}
	outing := uuid.New()
	w.call(maya, "PUT", boxAt(theo, outing), make([]byte, 1000), 204)
	w.call(maya, "PUT", boxAt(theo, outing), make([]byte, 300), 204)
	if used() != 300 {
		t.Fatalf("%d bytes for a box of 300", used())
	}
	if _, err := w.store.Remove(theo.caller(), theo.id); err != nil {
		t.Fatal(err)
	}
	if used() != 0 {
		t.Fatalf("%d bytes for nothing", used())
	}
	for i := range maxWaiting {
		w.join(newPhone(t, fmt.Sprint("Someone ", i)), false)
	}
	late := newPhone(t, "Late")
	if _, _, err := w.store.Join(late.request(), late.tunnel, false, time.Now()); !errors.Is(err, ErrFull) {
		t.Fatal(err)
	}
	if _, _, err := w.store.Join(late.request(), late.tunnel, false, time.Now().Add(2*waitingFor)); err != nil {
		t.Fatal("the ones from long ago still take the place:", err)
	}
}

func TestInvitesAndNames(t *testing.T) {
	w := newWorld(t)
	host := newPhone(t, "Rae")
	w.join(host, true)
	maya := w.in("Maya")
	w.call(maya, "POST", "/v1/invites", []byte(`{"minutes":60}`), 403)
	for minutes, want := range map[int]int{4: 400, 5: 200, 1440: 200, 1441: 400, -1: 400, 1 << 40: 400, -200000000: 400} {
		w.call(host, "POST", "/v1/invites", fmt.Appendf(nil, `{"minutes":%d}`, minutes), want)
	}
	w.call(maya, "PUT", "/v1/group", []byte(`{"name":"Mine"}`), 403)
	w.call(host, "PUT", "/v1/group", []byte(`{"name":"Sunday crew"}`), 204)
	w.call(host, "PUT", "/v1/group", []byte(`{"name":"\u001b[2J"}`), 400)
	if !strings.Contains(string(w.call(maya, "GET", "/v1/group", nil, 200)), "Sunday crew") {
		t.Fatal("the name didn't change")
	}
}

// A request can still be on its way when the host removes someone.
func TestARemovedMemberChangesNothing(t *testing.T) {
	w := newWorld(t)
	host := newPhone(t, "Rae")
	w.join(host, true)
	maya, theo, late := w.in("Maya"), w.in("Theo"), newPhone(t, "Late")
	w.join(late, false)
	if _, err := w.store.Remove(host.caller(), maya.id); err != nil {
		t.Fatal(err)
	}
	old := maya.caller()
	// The same person with a new tunnel doesn't make the old one good again.
	w.join(maya, false)
	if err := w.store.Approve(host.caller(), maya.id, time.Now()); err != nil {
		t.Fatal(err)
	}
	old.Tunnel = "nodekey:old"
	for name, err := range map[string]error{
		"put": w.store.Put(old, theo.id, uuid.New(), 1, []byte("x")), "card": w.store.SetCard(old, maya.card),
		"read": func() error { _, _, err := w.store.After(old, 0); return err }(), "rename": w.store.Rename(theo.caller(), "Mine"), "approve": w.store.Approve(theo.caller(), late.id, time.Now()),
		"invite": w.store.CheckHost(theo.caller()), "remove": func() error { _, err := w.store.Remove(theo.caller(), late.id); return err }(),
		"stranger": w.store.Put(newPhone(t, "X").caller(), theo.id, uuid.New(), 1, []byte("x")), "waiting": w.store.Put(late.caller(), theo.id, uuid.New(), 1, []byte("x")),
	} {
		if !errors.Is(err, ErrRefused) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if got, _ := w.boxes(theo, 0); len(got) != 0 {
		t.Fatalf("%+v", got)
	}
	// Someone who waits can go by themselves.
	w.call(late, "DELETE", "/v1/members/"+late.id.String(), nil, 204)
	w.call(late, "GET", "/v1/group", nil, 401)
}

func TestANewHostReplacesTheLostPhone(t *testing.T) {
	w := newWorld(t)
	lost, found, maya := newPhone(t, "Rae"), newPhone(t, "Rae"), newPhone(t, "Maya")
	w.join(lost, true)
	w.join(maya, false)
	w.call(lost, "POST", "/v1/members/"+maya.id.String()+"/approve", nil, 204)
	w.call(lost, "PUT", boxAt(maya, uuid.New()), []byte("x"), 204)
	isIn, closing, err := w.store.Join(found.request(), found.tunnel, true, time.Now())
	if err != nil || !isIn || len(closing) != 1 || closing[0] != lost.tunnel {
		t.Fatal(isIn, closing, err)
	}
	w.call(lost, "GET", "/v1/group", nil, 401)
	w.call(found, "POST", "/v1/invites", []byte(`{"minutes":60}`), 200)
	if got, _ := w.boxes(maya, 0); len(got) != 0 {
		t.Fatalf("%+v", got)
	}
}

// A slow request can't bring back what was replaced.
func TestAnOldRevisionStaysOut(t *testing.T) {
	w := newWorld(t)
	maya, theo, outing := w.in("Maya"), w.in("Theo"), uuid.New()
	at := func(revision int) string {
		return fmt.Sprintf("/v1/boxes/%s/%s?revision=%d", theo.id, outing, revision)
	}
	w.call(maya, "PUT", at(10), []byte("taken back"), 204)
	for _, revision := range []int{9, 10} {
		if got := w.call(maya, "PUT", at(revision), []byte("old"), 409); !strings.Contains(string(got), `"latest":10`) {
			t.Fatalf("%s", got)
		}
	}
	w.call(maya, "PUT", at(11), []byte("again"), 204)
	if got, _ := w.boxes(theo, 0); len(got) != 1 || string(got[0].Body) != "again" || got[0].Revision != 11 {
		t.Fatalf("%+v", got)
	}
}

// A phone asks for what is after the last number it saw, also after it was out.
func TestNumbersGoOnAfterComingBack(t *testing.T) {
	w := newWorld(t)
	host, theo := newPhone(t, "Rae"), w.in("Theo")
	w.join(host, true)
	for range 3 {
		w.call(host, "PUT", boxAt(theo, uuid.New()), []byte("x"), 204)
	}
	got, _ := w.boxes(theo, 0)
	last := got[len(got)-1].Number
	w.call(host, "DELETE", "/v1/members/"+theo.id.String(), nil, 204)
	w.join(theo, false)
	w.call(host, "POST", "/v1/members/"+theo.id.String()+"/approve", nil, 204)
	w.call(host, "PUT", boxAt(theo, uuid.New()), []byte("new"), 204)
	if got, _ := w.boxes(theo, last); len(got) != 1 || string(got[0].Body) != "new" {
		t.Fatalf("%+v", got)
	}
}

func TestATunnelIsOnePerson(t *testing.T) {
	w := newWorld(t)
	host, maya := newPhone(t, "Rae"), w.in("Maya")
	w.join(host, true)
	waiting := newPhone(t, "Waits")
	w.join(waiting, false)
	second := newPhone(t, "Someone else")
	for _, tunnel := range []string{maya.tunnel, waiting.tunnel} {
		second.tunnel = tunnel
		if _, _, err := w.store.Join(second.request(), second.tunnel, false, time.Now()); !errors.Is(err, ErrTunnel) {
			t.Fatal(err)
		}
		if _, _, err := w.store.Join(second.request(), second.tunnel, true, time.Now()); !errors.Is(err, ErrTunnel) {
			t.Fatal(err)
		}
	}
	// A refused host invite leaves the old host in place.
	w.call(host, "GET", "/v1/boxes?after=0", nil, 200)
}

func TestAFullGroupCanReplaceItsHost(t *testing.T) {
	w := newWorld(t)
	lost, found := newPhone(t, "Rae"), newPhone(t, "Rae")
	w.join(lost, true)
	for i := range maxMembers - 1 {
		w.in(fmt.Sprint("Member ", i))
	}
	late := newPhone(t, "Late")
	w.join(late, false)
	w.call(lost, "POST", "/v1/members/"+late.id.String()+"/approve", nil, 507)
	if isIn, _, err := w.store.Join(found.request(), found.tunnel, true, time.Now()); err != nil || !isIn {
		t.Fatal(isIn, err)
	}
	w.call(lost, "GET", "/v1/group", nil, 401)
}

func TestTheGroupKeepsItsID(t *testing.T) {
	path := filepath.Join(t.TempDir(), "group.db")
	var ids []uuid.UUID
	for range 2 {
		store, err := Open(path)
		if err != nil {
			t.Fatal(err)
		}
		id, err := store.ID()
		if err != nil || id == uuid.Nil {
			t.Fatal(id, err)
		}
		ids = append(ids, id)
		_ = store.Close()
	}
	if ids[0] != ids[1] {
		t.Fatal(ids)
	}
}
