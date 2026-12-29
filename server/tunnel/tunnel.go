// Package tunnel lets phones reach a group from anywhere, over tailcat. It
// follows how Enzign Archive's server does it.
package tunnel

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"sync"
	"time"

	"tailscale.com/envknob"
	"tailscale.com/tailcfg"
	"tailscale.com/types/key"

	"github.com/google/uuid"
	"github.com/tailscale/tailcat"

	"github.com/ensignenterprises/enzign-runner/server/group"
)

const (
	maxInvites = 3
	maxWrong   = 5
	// grace lets the last answer reach the phone before an address closes.
	grace = 5 * time.Second
)

// Service is the group's own address, and one more for each open invite.
type Service struct {
	store  *group.Store
	log    *slog.Logger
	region *tailcfg.DERPRegion
	now    func() time.Time

	life   context.Context
	stop   context.CancelFunc
	server *tailcat.Server
	http   *http.Server
	conns  *connections

	mu       sync.Mutex
	invites  map[*invite]struct{}
	isClosed bool
	// hostMu keeps two host invites from being used or made at the same time.
	// Only the newest one counts.
	hostMu     sync.Mutex
	hostInvite *invite
	// opening counts invites that aren't ready yet. Closing waits for them, or
	// their addresses would stay open.
	opening sync.WaitGroup
}

// identity is what makes the group's address stay the same. It is as secret as
// the group itself.
type identity struct {
	Key    key.NodePrivate      `json:"key"`
	Shared tailcat.PresharedKey `json:"shared"`
	Region *tailcfg.DERPRegion  `json:"region,omitempty"`
}

// Start opens the group's address. A nil relay means the closest public one,
// which then stays the same.
func Start(ctx context.Context, store *group.Store, relay *tailcfg.DERPRegion, log *slog.Logger) (*Service, error) {
	// These would log secret addresses, or go around the relay's encryption.
	for _, name := range []string{"TS_DEBUG_ADDR", "TS_DEBUG_USE_DERP_ADDR", "TS_DEBUG_USE_DERP_HTTP"} {
		if envknob.String(name) != "" {
			return nil, fmt.Errorf("tunnel: unset %s", name)
		}
	}
	id, err := loadIdentity(ctx, store, relay)
	if err != nil {
		return nil, err
	}
	s := &Service{store: store, log: log, region: id.Region, now: time.Now, invites: map[*invite]struct{}{}}
	s.life, s.stop = context.WithCancel(context.Background())
	s.server = &tailcat.Server{
		Key: id.Key, PresharedKey: id.Shared, Region: id.Region, Logf: s.logf, AllowClient: s.isKnown,
	}
	ln, err := s.server.Listen(ctx, "tcp", ":80")
	if err != nil {
		s.stop()
		_ = s.server.Close()
		return nil, fmt.Errorf("tunnel: listen: %w", err)
	}
	api := &group.API{Store: store, Inviter: s, Log: log, Now: s.now}
	s.conns = newConnections(ln, s.server)
	s.http = s.serve(s.conns, api.Handler())
	return s, nil
}

func (s *Service) serve(ln net.Listener, handler http.Handler) *http.Server {
	srv := &http.Server{
		Handler: handler, ReadHeaderTimeout: 10 * time.Second, ReadTimeout: time.Minute, WriteTimeout: 2 * time.Minute,
		IdleTimeout: 2 * time.Minute, MaxHeaderBytes: 16 << 10,
		BaseContext: func(net.Listener) context.Context { return s.life },
		ConnContext: func(ctx context.Context, c net.Conn) context.Context {
			if c, ok := c.(*conn); ok {
				return group.WithTunnel(ctx, c.key.String())
			}
			return ctx
		},
		ErrorLog: slog.NewLogLogger(slog.DiscardHandler, slog.LevelError),
	}
	go func() { _ = srv.Serve(ln) }()
	return srv
}

func (s *Service) logf(format string, args ...any) {
	if s.log.Enabled(context.Background(), slog.LevelDebug) {
		s.log.Debug(fmt.Sprintf(format, args...), "part", "tailcat")
	}
}

// isKnown is asked again each time a phone tries.
func (s *Service) isKnown(k key.NodePublic) bool {
	_, _, err := s.store.ByTunnel(k.String())
	return err == nil
}

// Address is where members reach the group.
func (s *Service) Address() string { return string(s.server.TailcatAddr()) }

// Disconnect closes everything from a tunnel key.
func (s *Service) Disconnect(tunnel string) {
	var k key.NodePublic
	if tunnel == "" || k.UnmarshalText([]byte(tunnel)) != nil {
		return
	}
	time.AfterFunc(grace, func() {
		// They may have joined again in the meantime.
		if s.life.Err() == nil && !s.isKnown(k) {
			s.conns.close(k)
			s.server.DisconnectClient(k)
		}
	})
}

// Close stops everything.
func (s *Service) Close() error {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	s.mu.Lock()
	s.isClosed = true
	s.mu.Unlock()
	err := s.http.Shutdown(ctx)
	s.stop()
	s.opening.Wait()
	s.mu.Lock()
	open := make([]*invite, 0, len(s.invites))
	for i := range s.invites {
		open = append(open, i)
	}
	s.mu.Unlock()
	for _, i := range open {
		s.end(i)
	}
	return errors.Join(err, s.http.Close(), s.server.Close())
}

func loadIdentity(ctx context.Context, store *group.Store, relay *tailcfg.DERPRegion) (identity, error) {
	var id identity
	saved, err := store.Meta("identity")
	if err != nil {
		return id, err
	}
	if saved != nil {
		if err := json.Unmarshal(saved, &id); err != nil || id.Key.IsZero() || id.Shared == (tailcat.PresharedKey{}) {
			return id, errors.New("tunnel: the group's saved key is damaged")
		}
	} else {
		id.Key = key.NewNode()
		_, _ = rand.Read(id.Shared[:])
	}
	if id.Region == nil && relay == nil {
		// The address has the relay in it, so the first choice has to stay.
		ci := &tailcat.ConnInfo{RegionID: -1}
		if err := ci.Expand(ctx, tailcat.ExpandForServer); err != nil {
			return id, fmt.Errorf("tunnel: find a relay: %w", err)
		}
		if len(ci.Region) == 0 {
			return id, errors.New("tunnel: found no relay")
		}
		id.Region = ci.Region[0]
	}
	text, err := json.Marshal(id)
	if err != nil {
		return id, err
	}
	if err := store.SetMeta("identity", text); err != nil {
		return id, err
	}
	if relay != nil {
		id.Region = relay
	}
	return id, nil
}

type invite struct {
	code    string
	asHost  bool
	expires time.Time
	server  *tailcat.Server
	http    *http.Server
	timer   *time.Timer

	mu    sync.Mutex
	wrong int
	used  bool
	once  sync.Once
	over  chan struct{}
}

// Invite opens an address that only takes one phone.
func (s *Service) Invite(ctx context.Context, validFor time.Duration) (link string, expires time.Time, cancel func(), err error) {
	i, link, err := s.open(ctx, validFor, false)
	if err != nil {
		return "", time.Time{}, nil, err
	}
	return link, i.expires, func() { s.end(i) }, nil
}

// InviteHost is for the host's phone, and for the one that replaces it. It ends
// the one before. The channel closes when the invite was used or expired.
func (s *Service) InviteHost(ctx context.Context, validFor time.Duration) (link string, expires time.Time, over <-chan struct{}, err error) {
	s.hostMu.Lock()
	defer s.hostMu.Unlock()
	if s.hostInvite != nil {
		s.end(s.hostInvite)
		s.hostInvite = nil
	}
	i, link, err := s.open(ctx, validFor, true)
	if err != nil {
		return "", time.Time{}, nil, err
	}
	s.hostInvite = i
	return link, i.expires, i.over, nil
}

func (s *Service) open(ctx context.Context, validFor time.Duration, asHost bool) (*invite, string, error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	defer context.AfterFunc(s.life, cancel)()
	i := &invite{code: rand.Text(), asHost: asHost, expires: s.now().Add(validFor), over: make(chan struct{})}
	s.mu.Lock()
	switch {
	case s.isClosed:
		s.mu.Unlock()
		return nil, "", net.ErrClosed
	case len(s.invites) >= maxInvites && !asHost:
		s.mu.Unlock()
		return nil, "", group.ErrTooManyInvites
	}
	s.invites[i] = struct{}{}
	s.opening.Add(1)
	s.mu.Unlock()
	defer s.opening.Done()

	// A key of its own, in the same region, so no other relay is asked.
	i.server = &tailcat.Server{Region: s.region, Logf: s.logf}
	ln, err := i.server.Listen(ctx, "tcp", ":80")
	if err != nil {
		s.end(i)
		return nil, "", fmt.Errorf("tunnel: open an invite: %w", err)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/join", func(w http.ResponseWriter, r *http.Request) { s.join(w, r, i) })
	i.mu.Lock()
	i.http = s.serve(newConnections(ln, i.server), mux)
	i.timer = time.AfterFunc(validFor, func() { s.end(i) })
	i.mu.Unlock()
	link := "enzign-runner://join?" + url.Values{"addr": {string(i.server.TailcatAddr())}, "code": {i.code}}.Encode()
	return i, link, nil
}

func (s *Service) end(i *invite) {
	i.once.Do(func() {
		s.mu.Lock()
		delete(s.invites, i)
		s.mu.Unlock()
		i.mu.Lock()
		i.used = true
		srv, timer := i.http, i.timer
		i.mu.Unlock()
		if timer != nil {
			timer.Stop()
		}
		if srv != nil {
			_ = srv.Close()
		}
		if i.server != nil {
			_ = i.server.Close()
		}
		close(i.over)
	})
}

// take uses the invite up. A few wrong codes do that too.
func (i *invite) take(code string, now time.Time) bool {
	i.mu.Lock()
	defer i.mu.Unlock()
	if i.used || now.After(i.expires) {
		return false
	}
	if subtle.ConstantTimeCompare([]byte(code), []byte(i.code)) != 1 {
		i.wrong++
		i.used = i.wrong >= maxWrong
		return false
	}
	i.used = true
	return true
}

func (i *invite) isUsed() bool {
	i.mu.Lock()
	defer i.mu.Unlock()
	return i.used
}

func (s *Service) join(w http.ResponseWriter, r *http.Request, i *invite) {
	w.Header().Set("Cache-Control", "no-store")
	defer func() {
		if i.isUsed() {
			time.AfterFunc(grace, func() { s.end(i) })
		}
	}()
	var request group.Request
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 16<<10))
	if err != nil || json.Unmarshal(body, &request) != nil {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	if i.asHost {
		s.hostMu.Lock()
		defer s.hostMu.Unlock()
		if s.hostInvite != i {
			w.WriteHeader(http.StatusForbidden)
			return
		}
	}
	if !i.take(request.Code, s.now()) {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	tunnel, _ := group.Tunnel(r.Context())
	isIn, closing, err := s.store.Join(request, tunnel, i.asHost, s.now())
	switch {
	case errors.Is(err, group.ErrFull):
		w.WriteHeader(http.StatusInsufficientStorage)
		return
	case errors.Is(err, group.ErrTunnel):
		w.WriteHeader(http.StatusConflict)
		return
	case err != nil:
		s.log.Warn("someone could not join", "error", err)
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	for _, old := range closing {
		s.Disconnect(old)
	}
	s.log.Info("someone used an invite", "in", isIn)
	id, err := s.store.ID()
	if err != nil {
		w.WriteHeader(http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(struct {
		Group   uuid.UUID `json:"group"`
		Address string    `json:"address"`
		IsIn    bool      `json:"isIn"`
	}{id, s.Address(), isIn})
}

// connections knows the tunnel key of each one, to say who is asking and to
// close what someone still has open when they are removed.
type connections struct {
	net.Listener
	server *tailcat.Server
	mu     sync.Mutex
	open   map[*conn]struct{}
}

type conn struct {
	net.Conn
	key  key.NodePublic
	from *connections
}

func newConnections(ln net.Listener, server *tailcat.Server) *connections {
	return &connections{Listener: ln, server: server, open: map[*conn]struct{}{}}
}

func (l *connections) Accept() (net.Conn, error) {
	for {
		c, err := l.Listener.Accept()
		if err != nil {
			return nil, err
		}
		k, ok := l.server.PeerKey(c.RemoteAddr())
		if !ok {
			_ = c.Close()
			continue
		}
		known := &conn{Conn: c, key: k, from: l}
		l.mu.Lock()
		l.open[known] = struct{}{}
		l.mu.Unlock()
		return known, nil
	}
}

func (l *connections) close(k key.NodePublic) {
	l.mu.Lock()
	var closing []*conn
	for c := range l.open {
		if c.key == k {
			closing = append(closing, c)
		}
	}
	l.mu.Unlock()
	for _, c := range closing {
		_ = c.Close()
	}
}

func (c *conn) Close() error {
	c.from.mu.Lock()
	delete(c.from.open, c)
	c.from.mu.Unlock()
	return c.Conn.Close()
}
