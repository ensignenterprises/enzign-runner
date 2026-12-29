package phone

import "time"

// OpenForTest also takes a relay on the same computer.
func OpenForTest(address, secret string) (*Link, error) { return open(address, secret, true) }

// SetQuiet says how long the tunnel stays open without a request.
func (l *Link) SetQuiet(quiet time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.quiet = quiet
}

// IsOpen says whether there is a tunnel right now.
func (l *Link) IsOpen() bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.client != nil
}

// SetClockBack is what someone does, or the network.
func (l *Link) SetClockBack(by time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.last = l.last.Add(by)
}

// Sleep is what a phone does: time goes by, and nothing runs, also no timer.
func (l *Link) Sleep(pause time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.rest.Stop()
	l.last = l.last.Add(-pause)
}
