package phone_test

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"log/slog"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/ensignenterprises/enzign-runner/server/group"
	"github.com/ensignenterprises/enzign-runner/server/internal/testrelay"
	"github.com/ensignenterprises/enzign-runner/server/phone"
	"github.com/ensignenterprises/enzign-runner/server/tunnel"
)

func TestMain(m *testing.M) {
	testrelay.StayOffline()
	os.Exit(m.Run())
}

// join does what docs/groups.md says, with only what an app has.
func join(t *testing.T, link, name string) (address, secret string) {
	t.Helper()
	u, err := url.Parse(link)
	if err != nil {
		t.Fatal(err)
	}
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	public, _ := k.PublicKey.Bytes()
	sign := func(text []byte) []byte {
		digest := sha256.Sum256(text)
		b, err := ecdsa.SignASN1(rand.Reader, k, digest[:])
		if err != nil {
			t.Fatal(err)
		}
		return b
	}
	sum := sha256.Sum256(public)
	card, _ := json.Marshal(map[string]any{"version": 1, "id": uuid.UUID(sum[:16]), "name": name, "box": public})
	secret, err = phone.NewKey()
	if err != nil {
		t.Fatal(err)
	}
	tunnelKey, err := phone.PublicKey(secret)
	if err != nil || !strings.HasPrefix(tunnelKey, "nodekey:") || len(tunnelKey) != 72 {
		t.Fatal(tunnelKey, err)
	}
	code := u.Query().Get("code")
	body, _ := json.Marshal(group.Request{
		Code: code, Card: group.Card{Version: 1, Card: string(card), Key: public, Signature: sign(card)},
		Proof: sign([]byte("enzign-runner join 1\n" + code + "\n" + tunnelKey)),
	})
	l, err := phone.OpenForTest(u.Query().Get("addr"), secret)
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	answer, err := l.Send("POST", "/v1/join", body, 20)
	if err != nil || answer.Status != 200 {
		t.Fatal(answer, err)
	}
	var joined struct{ Address string }
	if err := json.Unmarshal(answer.Body, &joined); err != nil {
		t.Fatal(err)
	}
	return joined.Address, secret
}

func TestAPhoneJoinsAndFindsItsWayBack(t *testing.T) {
	relay, path := testrelay.Start(t), filepath.Join(t.TempDir(), "group.db")
	start := func() (*tunnel.Service, *group.Store) {
		store, err := group.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		s, err := tunnel.Start(t.Context(), store, relay, slog.New(slog.DiscardHandler))
		if err != nil {
			t.Fatal(err)
		}
		return s, store
	}
	s, store := start()
	link, _, _, err := s.InviteHost(t.Context(), time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	address, secret := join(t, link, "Rae")
	// Only tests may use a relay without a real certificate.
	if phone.CheckAddress(address) == nil {
		t.Fatal("an app would take a relay without TLS")
	}
	l, err := phone.OpenForTest(address, secret)
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	var all sync.WaitGroup
	for range 8 {
		all.Go(func() {
			if answer, err := l.Send("GET", "/v1/group", nil, 20); err != nil || answer.Status != 200 {
				t.Error(answer, err)
			}
		})
	}
	all.Wait()

	// The computer restarts. The first request can fail, and then it goes on.
	_ = s.Close()
	_ = store.Close()
	if _, err := l.Send("GET", "/v1/group", nil, 2); err == nil {
		t.Fatal("an answer from nobody")
	}
	s, store = start()
	defer func() { _ = s.Close(); _ = store.Close() }()
	var last error
	for range 5 {
		answer, err := l.Send("GET", "/v1/group", nil, 10)
		if last = err; err == nil {
			if answer.Status != 200 {
				t.Fatal(answer.Status)
			}
			break
		}
	}
	if last != nil {
		t.Fatal(last)
	}

	// It restarts again while the phone sleeps. Nobody waits for that.
	_ = s.Close()
	_ = store.Close()
	l.Sleep(time.Hour)
	s, store = start()
	if answer, err := l.Send("GET", "/v1/group", nil, 10); err != nil || answer.Status != 200 {
		t.Fatal(answer, err)
	}

	// Without requests, the tunnel closes by itself. One that takes longer than
	// that doesn't lose it.
	l.SetQuiet(50 * time.Millisecond)
	for _, back := range []time.Duration{0, 30 * time.Millisecond, time.Hour} {
		if answer, err := l.Send("GET", "/v1/group", nil, 10); err != nil || answer.Status != 200 {
			t.Fatal(answer, err)
		}
		l.SetClockBack(back)
		for range 100 {
			if !l.IsOpen() {
				break
			}
			time.Sleep(20 * time.Millisecond)
		}
		if l.IsOpen() {
			t.Fatal("a quiet tunnel stays open")
		}
	}
	l.Close()
	if _, err := l.Send("GET", "/v1/group", nil, 2); err == nil {
		t.Fatal("a closed link still works")
	}
}

func TestDamagedThingsAreRefused(t *testing.T) {
	secret, _ := phone.NewKey()
	for _, address := range []string{"", "tc", "https://example.com", strings.Repeat("x", 5000)} {
		if phone.CheckAddress(address) == nil {
			t.Errorf("%.20q is no address", address)
		}
		if _, err := phone.Open(address, secret); err == nil {
			t.Errorf("%.20q opens", address)
		}
	}
	for _, key := range []string{"", "nodekey:00", "privkey:" + strings.Repeat("0", 64)} {
		if _, err := phone.PublicKey(key); err == nil {
			t.Errorf("%q is no key", key)
		}
	}
}
