package tunnel

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/tailscale/tailcat"
	"tailscale.com/derp/derpserver"
	"tailscale.com/envknob"
	"tailscale.com/net/netcheck"
	"tailscale.com/net/stun"
	"tailscale.com/syncs"
	"tailscale.com/tailcfg"
	"tailscale.com/types/key"
	"tailscale.com/types/logger"

	"github.com/ensignenterprises/enzign-runner/server/group"
)

// TestMain keeps the tests off the internet, as in Enzign Archive.
func TestMain(m *testing.M) {
	envknob.Setenv("IN_TS_TEST", "true")
	netcheck.HookStartCaptivePortalDetection.SetForTest(func(context.Context, *netcheck.Client, *tailcfg.DERPMap, tailcfg.DERPRegionID, func(bool)) (<-chan struct{}, func()) {
		return syncs.ClosedChan(), func() {}
	})
	os.Exit(m.Run())
}

// startRelay runs a relay on this computer.
func startRelay(t *testing.T) *tailcfg.DERPRegion {
	t.Helper()
	d := derpserver.New(key.NewNode(), logger.Discard)
	t.Cleanup(func() { _ = d.Close() })
	srv := httptest.NewUnstartedServer(derpserver.Handler(d))
	srv.Config.ErrorLog = logger.StdLogger(logger.Discard)
	srv.Config.TLSNextProto = map[string]func(*http.Server, *tls.Conn, http.Handler){}
	srv.StartTLS()
	t.Cleanup(srv.Close)
	udp, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = udp.Close() })
	go func() {
		buf := make([]byte, 65536)
		for {
			n, addr, err := udp.ReadFromUDPAddrPort(buf)
			if err != nil {
				return
			}
			if tx, err := stun.ParseBindingRequest(buf[:n]); err == nil {
				_, _ = udp.WriteToUDPAddrPort(stun.Response(tx, addr), addr)
			}
		}
	}()
	return &tailcfg.DERPRegion{RegionID: 900, RegionCode: "test", RegionName: "Test relay", Nodes: []*tailcfg.DERPNode{{
		Name: "900a", RegionID: 900, HostName: "127.0.0.1", IPv4: "127.0.0.1", IPv6: "none",
		DERPPort: srv.Listener.Addr().(*net.TCPAddr).Port, STUNPort: udp.LocalAddr().(*net.UDPAddr).Port, InsecureForTests: true,
	}}}
}

type phone struct {
	t       *testing.T
	signing *ecdsa.PrivateKey
	tunnel  key.NodePrivate
	id      uuid.UUID
	card    group.Card
	address string
}

func (p *phone) sign(text []byte) []byte {
	digest := sha256.Sum256(text)
	b, err := ecdsa.SignASN1(rand.Reader, p.signing, digest[:])
	if err != nil {
		p.t.Fatal(err)
	}
	return b
}

func newPhone(t *testing.T, name string) *phone {
	t.Helper()
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	public, _ := k.PublicKey.Bytes()
	sum := sha256.Sum256(public)
	p := &phone{t: t, signing: k, tunnel: key.NewNode(), id: uuid.UUID(sum[:16])}
	text, _ := json.Marshal(map[string]any{"version": 1, "id": p.id, "name": name, "box": public})
	p.card = group.Card{Version: 1, Card: string(text), Key: public, Signature: p.sign(text)}
	return p
}

// call goes through a tunnel of its own, like a phone that just woke up.
func (p *phone) call(address, method, path string, body []byte) (int, []byte, error) {
	client := &tailcat.Client{Server: tailcat.Addr(address), Key: p.tunnel, Logf: logger.Discard}
	defer client.Close()
	web := &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) { return client.DialTCPPort(ctx, 80) },
	}}
	r, err := http.NewRequest(method, "http://group"+path, bytes.NewReader(body))
	if err != nil {
		p.t.Fatal(err)
	}
	answer, err := web.Do(r)
	if err != nil {
		return 0, nil, err
	}
	defer answer.Body.Close()
	b, err := io.ReadAll(answer.Body)
	return answer.StatusCode, b, err
}

func (p *phone) want(status int, method, path string, body []byte) []byte {
	p.t.Helper()
	got, b, err := p.call(p.address, method, path, body)
	if err != nil || got != status {
		p.t.Fatalf("%s %s = %d %v, want %d", method, path, got, err, status)
	}
	return b
}

func (p *phone) join(link string) (status int, isIn bool, err error) {
	p.t.Helper()
	u, err := url.Parse(link)
	if err != nil {
		p.t.Fatal(err)
	}
	code := u.Query().Get("code")
	body, _ := json.Marshal(group.Request{Code: code, Card: p.card, Proof: p.sign(group.ProofText(code, p.tunnel.Public().String()))})
	status, b, err := p.call(u.Query().Get("addr"), "POST", "/v1/join", body)
	var answer struct {
		Address string
		IsIn    bool
	}
	if status == 200 && json.Unmarshal(b, &answer) == nil {
		p.address = answer.Address
	}
	return status, answer.IsIn, err
}

func start(t *testing.T, path string, relay *tailcfg.DERPRegion) (*Service, *group.Store) {
	t.Helper()
	store, err := group.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	s, err := Start(t.Context(), store, relay, slog.New(slog.DiscardHandler))
	if err != nil {
		t.Fatal(err)
	}
	return s, store
}

func TestAGroupOverTheTunnel(t *testing.T) {
	relay, path := startRelay(t), filepath.Join(t.TempDir(), "group.db")
	s, store := start(t, path, relay)
	link, _, over, err := s.InviteHost(t.Context(), time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	host, maya, stranger := newPhone(t, "Rae"), newPhone(t, "Maya"), newPhone(t, "Stranger")
	if status, isIn, err := host.join(link); status != 200 || !isIn {
		t.Fatal(status, isIn, err)
	}
	select {
	case <-over:
	case <-time.After(grace + 5*time.Second):
		t.Fatal("the invite stays open after it was used")
	}
	// It works once.
	if status, _, _ := stranger.join(link); status == 200 {
		t.Fatal("an invite worked twice")
	}

	var invite struct{ Link string }
	_ = json.Unmarshal(host.want(200, "POST", "/v1/invites", []byte(`{"minutes":60}`)), &invite)
	if status, isIn, err := maya.join(invite.Link); status != 200 || isIn {
		t.Fatal(status, isIn, err)
	}
	outing := uuid.New()
	box := fmt.Sprintf("/v1/boxes/%s/%s?revision=1", host.id, outing)
	maya.want(403, "PUT", box, []byte("locked"))
	host.want(204, "POST", "/v1/members/"+maya.id.String()+"/approve", nil)
	maya.want(204, "PUT", box, []byte("locked"))
	if got := host.want(200, "GET", "/v1/boxes?after=0", nil); !bytes.Contains(got, []byte(`"bG9ja2Vk"`)) {
		t.Fatalf("%s", got)
	}

	// A stranger who somehow got the address gets no answer at all.
	stranger.address = host.address
	if status, _, err := stranger.call(stranger.address, "GET", "/v1/group", nil); err == nil {
		t.Fatalf("a stranger got %d", status)
	}

	// The address stays the same after the computer restarts.
	address := s.Address()
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	if err := store.Close(); err != nil {
		t.Fatal(err)
	}
	s, store = start(t, path, relay)
	defer func() { _ = s.Close(); _ = store.Close() }()
	if s.Address() != address {
		t.Fatal("the group moved")
	}
	maya.want(200, "GET", "/v1/group", nil)

	host.want(204, "DELETE", "/v1/members/"+maya.id.String(), nil)
	time.Sleep(grace + time.Second)
	if status, _, err := maya.call(maya.address, "GET", "/v1/group", nil); err == nil && status != 401 {
		t.Fatalf("someone who was removed got %d", status)
	}
	host.want(200, "GET", "/v1/group", nil)
}

func TestWrongCodesUseAnInviteUp(t *testing.T) {
	s, store := start(t, filepath.Join(t.TempDir(), "group.db"), startRelay(t))
	defer func() { _ = s.Close(); _ = store.Close() }()
	link, _, _, err := s.Invite(t.Context(), time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	u, _ := url.Parse(link)
	right := u.Query().Get("code")
	thief := newPhone(t, "Thief")
	for range maxWrong {
		q := u.Query()
		q.Set("code", "WRONG")
		u.RawQuery = q.Encode()
		if status, _, err := thief.join(u.String()); status != 403 {
			t.Fatal(status, err)
		}
	}
	q := u.Query()
	q.Set("code", right)
	u.RawQuery = q.Encode()
	if status, _, _ := newPhone(t, "Maya").join(u.String()); status == 200 {
		t.Fatal("it still works after guessing")
	}
	for range maxInvites - 1 {
		if _, _, _, err := s.Invite(t.Context(), time.Hour); err != nil {
			t.Fatal(err)
		}
	}
}

func TestAnInviteExpires(t *testing.T) {
	s, store := start(t, filepath.Join(t.TempDir(), "group.db"), startRelay(t))
	defer func() { _ = s.Close(); _ = store.Close() }()
	link, _, _, err := s.Invite(t.Context(), time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	s.now = func() time.Time { return time.Now().Add(2 * time.Hour) }
	if status, _, _ := newPhone(t, "Late").join(link); status == 200 {
		t.Fatal("an old invite still works")
	}
}

// Stopping while an invite opens must not leave its address behind.
func TestStoppingWhileAnInviteOpens(t *testing.T) {
	s, store := start(t, filepath.Join(t.TempDir(), "group.db"), startRelay(t))
	defer store.Close()
	done := make(chan (<-chan struct{}), maxInvites)
	for range maxInvites {
		go func() {
			_, _, over, err := s.InviteHost(context.Background(), time.Hour)
			if err != nil {
				over = nil
			}
			done <- over
		}()
	}
	_ = s.Close()
	for range maxInvites {
		if over := <-done; over != nil {
			select {
			case <-over:
			case <-time.After(5 * time.Second):
				t.Fatal("an invite outlives the server")
			}
		}
	}
	if _, _, _, err := s.Invite(t.Context(), time.Hour); err == nil {
		t.Fatal("a stopped server still invites")
	}
}

// Only the newest invite makes a host, or an old one could push out the new host.
func TestANewHostInviteEndsTheOldOne(t *testing.T) {
	s, store := start(t, filepath.Join(t.TempDir(), "group.db"), startRelay(t))
	defer func() { _ = s.Close(); _ = store.Close() }()
	first, _, over, err := s.InviteHost(t.Context(), time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	second, _, _, err := s.InviteHost(t.Context(), time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	select {
	case <-over:
	case <-time.After(5 * time.Second):
		t.Fatal("the first one stays open")
	}
	host, old := newPhone(t, "Rae"), newPhone(t, "Old")
	if status, isIn, err := host.join(second); status != 200 || !isIn {
		t.Fatal(status, isIn, err)
	}
	if status, _, _ := old.join(first); status == 200 {
		t.Fatal("the first one still works")
	}
	host.want(200, "GET", "/v1/group", nil)
}
