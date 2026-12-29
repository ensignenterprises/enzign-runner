// Package phone is the apps' way to a group. gomobile makes a library for iPhone
// and Android out of it, so it uses only strings, bytes, numbers and errors.
package phone

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"tailscale.com/types/key"
	"tailscale.com/types/logger"

	"github.com/tailscale/tailcat"
)

const (
	port = 80
	// largest is over the size of one part of the boxes, with the Base64 around it.
	largest    = 4 << 20
	maxAddress = 4096
	// quiet is how long a tunnel stays open without a request.
	quiet = 30 * time.Second
)

// NewKey makes a tunnel key. Keep it in the phone's secure storage.
func NewKey() (string, error) {
	text, err := key.NewNode().MarshalText()
	return string(text), err
}

// PublicKey is the part of a tunnel key that goes into the proof for joining.
func PublicKey(secret string) (string, error) {
	k, err := parseKey(secret)
	if err != nil {
		return "", err
	}
	return k.Public().String(), nil
}

func parseKey(secret string) (key.NodePrivate, error) {
	var k key.NodePrivate
	if err := k.UnmarshalText([]byte(secret)); err != nil || k.IsZero() {
		return key.NodePrivate{}, errors.New("phone: the tunnel key is damaged")
	}
	return k, nil
}

// CheckAddress says whether an address can be used. It has to come with its
// relay, so no list has to be loaded, and the relay has to use TLS.
func CheckAddress(address string) error {
	_, err := parseAddress(address, false)
	return err
}

func parseAddress(address string, isTest bool) (tailcat.Addr, error) {
	bad := errors.New("phone: the address is damaged")
	if len(address) > maxAddress {
		return "", bad
	}
	addr := tailcat.Addr(strings.TrimSpace(address))
	info, err := tailcat.ParseAddr(addr)
	if err != nil || info.ServerPublic.IsZero() || len(info.Region) == 0 {
		return "", bad
	}
	for _, region := range info.Region {
		if region == nil || len(region.Nodes) == 0 {
			return "", bad
		}
		for _, node := range region.Nodes {
			if node == nil || node.HostName == "" || node.InsecureForTests && !isTest {
				return "", bad
			}
		}
	}
	return addr, nil
}

// Link is a tunnel to one address. It opens with a request, and closes when there
// was none for a while. An open one costs battery, and is of no use after the phone
// slept or the server restarted: the first request would wait until it times out.
type Link struct {
	addr  tailcat.Addr
	key   key.NodePrivate
	life  context.Context
	stop  context.CancelFunc
	quiet time.Duration

	mu     sync.Mutex
	client *tailcat.Client
	web    *http.Client
	// busy counts the requests that wait for an answer.
	busy int
	// last is when the newest one ended, by the clock on the wall. Go's other
	// clock stands still while the phone sleeps.
	last time.Time
	rest *time.Timer
}

// Open makes a link. Nothing is sent yet.
func Open(address, secret string) (*Link, error) { return open(address, secret, false) }

func open(address, secret string, isTest bool) (*Link, error) {
	addr, err := parseAddress(address, isTest)
	if err != nil {
		return nil, err
	}
	k, err := parseKey(secret)
	if err != nil {
		return nil, err
	}
	l := &Link{addr: addr, key: k, quiet: quiet}
	l.life, l.stop = context.WithCancel(context.Background())
	return l, nil
}

// Answer is what the other side said.
type Answer struct {
	Status int
	Body   []byte
}

// Send asks for something and waits for the answer. A path is such as
// "/v1/group". It is safe to call from several threads.
func (l *Link) Send(method, path string, body []byte, seconds int) (*Answer, error) {
	ctx, cancel := context.WithTimeout(l.life, time.Duration(min(max(seconds, 1), 300))*time.Second)
	defer cancel()
	if !strings.HasPrefix(path, "/") {
		return nil, errors.New("phone: the path has to begin with a slash")
	}
	request, err := http.NewRequestWithContext(ctx, method, "http://group"+path, bytes.NewReader(body))
	if err != nil {
		return nil, fmt.Errorf("phone: %w", err)
	}
	web, client, err := l.begin()
	if err != nil {
		return nil, err
	}
	defer l.end()
	response, err := web.Do(request)
	if err != nil {
		// A server that restarted doesn't know this tunnel anymore, and a client
		// says hello only once. The next request starts over.
		l.renew(client)
		return nil, errors.New("phone: the group can't be reached")
	}
	defer response.Body.Close()
	answer, err := io.ReadAll(io.LimitReader(response.Body, largest+1))
	if err != nil {
		return nil, errors.New("phone: the answer was cut off")
	}
	if len(answer) > largest {
		return nil, errors.New("phone: the answer is too large")
	}
	return &Answer{Status: response.StatusCode, Body: answer}, nil
}

func wall() time.Time { return time.Now().Round(0) }

// begin gives the open tunnel, or a new one. Call end afterwards.
func (l *Link) begin() (*http.Client, *tailcat.Client, error) {
	l.closeQuiet()
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.life.Err() != nil {
		return nil, nil, errors.New("phone: the link is closed")
	}
	l.busy++
	if l.client == nil {
		client := &tailcat.Client{Server: l.addr, Key: l.key, Logf: logger.Discard}
		l.client = client
		l.web = &http.Client{
			// The group never sends anyone elsewhere.
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
			Transport: &http.Transport{
				DialContext:         func(ctx context.Context, _, _ string) (net.Conn, error) { return client.DialTCPPort(ctx, port) },
				MaxIdleConnsPerHost: 2, IdleConnTimeout: time.Minute, DisableCompression: true,
			},
		}
	}
	return l.web, l.client, nil
}

func (l *Link) end() {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.busy--
	l.last = wall()
	if l.busy > 0 || l.life.Err() != nil {
		return
	}
	if l.rest == nil {
		// It counted the pause itself, so it needs no clock.
		l.rest = time.AfterFunc(l.quiet, func() { l.drop(func() bool { return l.busy == 0 }) })
	} else {
		l.rest.Reset(l.quiet)
	}
}

// closeQuiet closes a tunnel that nobody used for a while, for when the timer
// slept as well. A clock that was set back says nothing, so it closes then, too.
func (l *Link) closeQuiet() {
	l.drop(func() bool {
		pause := wall().Sub(l.last)
		return l.busy == 0 && (pause >= l.quiet || pause < 0)
	})
}

func (l *Link) renew(failed *tailcat.Client) { l.drop(func() bool { return l.client == failed }) }

// drop closes the tunnel if it should, so the next request opens a new one.
func (l *Link) drop(should func() bool) {
	l.mu.Lock()
	client, web := l.client, l.web
	if client == nil || !should() {
		l.mu.Unlock()
		return
	}
	l.client, l.web = nil, nil
	l.mu.Unlock()
	web.CloseIdleConnections()
	_ = client.Close()
}

// Close ends the tunnel and every request that still waits.
func (l *Link) Close() {
	l.stop()
	l.mu.Lock()
	if l.rest != nil {
		l.rest.Stop()
	}
	l.mu.Unlock()
	l.drop(func() bool { return true })
}
