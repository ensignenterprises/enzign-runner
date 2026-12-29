package group

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strconv"
	"time"

	"github.com/google/uuid"
)

// Inviter opens and closes ways into the group.
type Inviter interface {
	// Invite returns a link that works once, and how to take it back.
	Invite(ctx context.Context, validFor time.Duration) (link string, expires time.Time, cancel func(), err error)
	// Disconnect closes the tunnel of someone who was removed.
	Disconnect(tunnel string)
}

// ErrTooManyInvites means that some must be used or expire first.
var ErrTooManyInvites = errors.New("group: too many invites are open")

// API answers phones. The tunnel puts the caller's key into the context.
type API struct {
	Store   *Store
	Inviter Inviter
	Log     *slog.Logger
	Now     func() time.Time
}

type tunnelKey struct{}

// WithTunnel says which tunnel key a request came with.
func WithTunnel(ctx context.Context, key string) context.Context {
	return context.WithValue(ctx, tunnelKey{}, key)
}

// Tunnel returns the key from WithTunnel.
func Tunnel(ctx context.Context) (string, bool) {
	key, ok := ctx.Value(tunnelKey{}).(string)
	return key, ok && key != ""
}

// Minutes that an invite can last.
const (
	minInvite = 5
	maxInvite = 24 * 60
)

type (
	memberView struct {
		Card  Card      `json:"card"`
		Host  bool      `json:"host,omitempty"`
		Since time.Time `json:"since"`
	}
	groupView struct {
		ID      uuid.UUID    `json:"id"`
		Name    string       `json:"name"`
		IsIn    bool         `json:"isIn"`
		Members []memberView `json:"members,omitempty"`
		Waiting []memberView `json:"waiting,omitempty"`
	}
)

// Handler serves members, and tells who waits that they still do.
func (a *API) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/group", a.as(anyone, a.group))
	mux.HandleFunc("PUT /v1/group", a.as(host, a.rename))
	mux.HandleFunc("PUT /v1/card", a.as(member, a.setCard))
	mux.HandleFunc("POST /v1/invites", a.as(host, a.invite))
	mux.HandleFunc("POST /v1/members/{id}/approve", a.as(host, a.approve))
	mux.HandleFunc("DELETE /v1/members/{id}", a.as(anyone, a.remove))
	mux.HandleFunc("GET /v1/boxes", a.as(member, a.boxes))
	mux.HandleFunc("PUT /v1/boxes/{member}/{outing}", a.as(member, a.put))
	return mux
}

type role int

const (
	anyone role = iota // also someone who waits
	member
	host
)

type caller struct {
	Member
	isIn bool
}

func (c caller) now() Caller { return Caller{ID: c.ID, Tunnel: c.Tunnel} }

// as looks the caller up before it reads the request. Every change does so again
// when it is made.
func (a *API) as(least role, next func(http.ResponseWriter, *http.Request, caller) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		key, _ := Tunnel(r.Context())
		m, isIn, err := a.Store.ByTunnel(key)
		switch {
		case key == "" || errors.Is(err, ErrNotFound):
			w.WriteHeader(http.StatusUnauthorized)
			return
		case err != nil:
			a.fail(w, err)
			return
		case least == member && !isIn, least == host && !(isIn && m.Host):
			w.WriteHeader(http.StatusForbidden)
			return
		}
		if err := next(w, r, caller{Member: m, isIn: isIn}); err != nil {
			a.fail(w, err)
		}
	}
}

var errRequest = errors.New("group: the request makes no sense")

func (a *API) fail(w http.ResponseWriter, err error) {
	var tooLarge *http.MaxBytesError
	switch {
	case errors.Is(err, ErrNotFound):
		w.WriteHeader(http.StatusNotFound)
	case errors.Is(err, ErrRefused):
		w.WriteHeader(http.StatusForbidden)
	case errors.Is(err, errCard), errors.Is(err, errRequest):
		w.WriteHeader(http.StatusBadRequest)
	case errors.Is(err, ErrHost), errors.Is(err, ErrTooManyInvites):
		w.WriteHeader(http.StatusConflict)
	case errors.Is(err, ErrFull):
		w.WriteHeader(http.StatusInsufficientStorage)
	case errors.As(err, &tooLarge):
		w.WriteHeader(http.StatusRequestEntityTooLarge)
	default:
		a.Log.Error("a request failed", "error", err)
		w.WriteHeader(http.StatusInternalServerError)
	}
}

func answer(w http.ResponseWriter, v any) error {
	w.Header().Set("Content-Type", "application/json")
	return json.NewEncoder(w).Encode(v)
}

func decode(w http.ResponseWriter, r *http.Request, v any) error {
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 16<<10))
	if err != nil {
		return err
	}
	if json.Unmarshal(body, v) != nil {
		return errRequest
	}
	return nil
}

func id(r *http.Request, name string) (uuid.UUID, error) {
	v, err := uuid.Parse(r.PathValue(name))
	if err != nil {
		return v, errRequest
	}
	return v, nil
}

func (a *API) group(w http.ResponseWriter, _ *http.Request, c caller) error {
	name, err := a.Store.Meta("name")
	if err != nil {
		return err
	}
	id, err := a.Store.ID()
	if err != nil {
		return err
	}
	view := groupView{ID: id, Name: string(name), IsIn: c.isIn}
	if c.isIn {
		in, waiting, err := a.Store.Members()
		if err != nil {
			return err
		}
		view.Members = views(in)
		if c.Host {
			view.Waiting = views(waiting)
		}
	}
	return answer(w, view)
}

func views(members []Member) (views []memberView) {
	for _, m := range members {
		views = append(views, memberView{Card: m.Card, Host: m.Host, Since: m.Since})
	}
	return views
}

func (a *API) rename(w http.ResponseWriter, r *http.Request, c caller) error {
	var body struct {
		Name string `json:"name"`
	}
	if err := decode(w, r, &body); err != nil {
		return err
	}
	if !isName(body.Name) {
		return errRequest
	}
	if err := a.Store.Rename(c.now(), body.Name); err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

func (a *API) setCard(w http.ResponseWriter, r *http.Request, c caller) error {
	var card Card
	if err := decode(w, r, &card); err != nil {
		return err
	}
	if err := a.Store.SetCard(c.now(), card); err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

func (a *API) invite(w http.ResponseWriter, r *http.Request, c caller) error {
	var body struct {
		Minutes int `json:"minutes"`
	}
	if err := decode(w, r, &body); err != nil {
		return err
	}
	if body.Minutes < minInvite || body.Minutes > maxInvite {
		return errRequest
	}
	if err := a.Store.CheckHost(c.now()); err != nil {
		return err
	}
	link, expires, cancel, err := a.Inviter.Invite(r.Context(), time.Duration(body.Minutes)*time.Minute)
	if err != nil {
		return err
	}
	// Opening it takes a moment, in which another host can have come.
	if err := a.Store.CheckHost(c.now()); err != nil {
		cancel()
		return err
	}
	return answer(w, struct {
		Link    string    `json:"link"`
		Expires time.Time `json:"expires"`
	}{link, expires})
}

func (a *API) approve(w http.ResponseWriter, r *http.Request, c caller) error {
	id, err := id(r, "id")
	if err != nil {
		return err
	}
	if err := a.Store.Approve(c.now(), id, a.Now()); err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

func (a *API) remove(w http.ResponseWriter, r *http.Request, c caller) error {
	id, err := id(r, "id")
	if err != nil {
		return err
	}
	tunnel, err := a.Store.Remove(c.now(), id)
	if err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	a.Inviter.Disconnect(tunnel)
	return nil
}

func (a *API) boxes(w http.ResponseWriter, r *http.Request, c caller) error {
	after, err := strconv.ParseUint(r.URL.Query().Get("after"), 10, 64)
	if err != nil {
		return errRequest
	}
	boxes, more, err := a.Store.After(c.ID, after)
	if err != nil {
		return err
	}
	return answer(w, struct {
		Boxes []Box `json:"boxes"`
		More  bool  `json:"more"`
	}{append([]Box{}, boxes...), more})
}

func (a *API) put(w http.ResponseWriter, r *http.Request, c caller) error {
	recipient, outing, err := boxPath(r)
	if err != nil {
		return err
	}
	revision, err := strconv.ParseUint(r.URL.Query().Get("revision"), 10, 63)
	if err != nil || revision == 0 {
		return errRequest
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, MaxBox))
	if err != nil {
		return err
	}
	if len(body) == 0 {
		return errRequest
	}
	err = a.Store.Put(c.now(), recipient, outing, revision, body)
	var old OldRevisionError
	if errors.As(err, &old) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusConflict)
		return json.NewEncoder(w).Encode(struct {
			Latest uint64 `json:"latest"`
		}{old.Latest})
	}
	if err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

func boxPath(r *http.Request) (recipient, outing uuid.UUID, err error) {
	if recipient, err = id(r, "member"); err == nil {
		outing, err = id(r, "outing")
	}
	return recipient, outing, err
}
