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

// Link is a tunnel to one address. It opens with the first request.
type Link struct {
	addr tailcat.Addr
	key  key.NodePrivate
	life context.Context
	stop context.CancelFunc

	mu     sync.Mutex
	client *tailcat.Client
	web    *http.Client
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
	l := &Link{addr: addr, key: k}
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
	web, client, err := l.current()
	if err != nil {
		return nil, err
	}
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

func (l *Link) current() (*http.Client, *tailcat.Client, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.life.Err() != nil {
		return nil, nil, errors.New("phone: the link is closed")
	}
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

func (l *Link) renew(failed *tailcat.Client) {
	l.mu.Lock()
	client, web := l.client, l.web
	if client == nil || client != failed {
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
	client, web := l.client, l.web
	l.client, l.web = nil, nil
	l.mu.Unlock()
	if client != nil {
		web.CloseIdleConnections()
		_ = client.Close()
	}
}
