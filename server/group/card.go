package group

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/google/uuid"
)

// Card is a member as they signed it. The server passes it on unchanged, since
// it can't sign one.
type Card struct {
	Version   int    `json:"version"`
	Card      string `json:"card"`
	Key       []byte `json:"key"`
	Signature []byte `json:"signature"`
}

type cardText struct {
	Version int       `json:"version"`
	ID      uuid.UUID `json:"id"`
	Name    string    `json:"name"`
	Box     []byte    `json:"box"`
}

const (
	maxCard = 4096
	maxName = 40
)

var errCard = errors.New("group: the card is damaged or signed by someone else")

// open checks the signature and everything in the card, and returns whose it is.
func (c Card) open() (cardText, error) {
	var text cardText
	if c.Version != 1 || len(c.Card) > maxCard || len(c.Signature) > 128 {
		return text, errCard
	}
	key, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), c.Key)
	if err != nil {
		return text, errCard
	}
	digest := sha256.Sum256([]byte(c.Card))
	if !ecdsa.VerifyASN1(key, digest[:], c.Signature) {
		return text, errCard
	}
	if json.Unmarshal([]byte(c.Card), &text) != nil || text.Version != 1 || text.ID != personID(c.Key) || !isName(text.Name) {
		return cardText{}, errCard
	}
	if _, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), text.Box); err != nil {
		return cardText{}, errCard
	}
	return text, nil
}

// Request is what a phone sends with an invite.
type Request struct {
	Code string `json:"code"`
	Card Card   `json:"card"`
	// Proof is the card's key signing the invite's code and the tunnel key.
	// Everyone in the group has everyone's card, so a card alone could be
	// somebody else's.
	Proof []byte `json:"proof"`
}

// ProofText is what a phone signs to join.
func ProofText(code, tunnel string) []byte {
	return []byte("enzign-runner join 1\n" + code + "\n" + tunnel)
}

func (r Request) open(tunnel string) (cardText, error) {
	text, err := r.Card.open()
	if err != nil {
		return text, err
	}
	key, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), r.Card.Key)
	if err != nil || len(r.Proof) > 128 {
		return cardText{}, errCard
	}
	digest := sha256.Sum256(ProofText(r.Code, tunnel))
	if !ecdsa.VerifyASN1(key, digest[:], r.Proof) {
		return cardText{}, errCard
	}
	return text, nil
}

// personID is the first half of the key's SHA-256, as in a shared file.
func personID(key []byte) uuid.UUID {
	sum := sha256.Sum256(key)
	return uuid.UUID(sum[:16])
}

// isName allows what a person can be called, without anything that could
// change a line in a terminal.
func isName(name string) bool {
	if !utf8.ValidString(name) || strings.TrimSpace(name) != name || name == "" || utf8.RuneCountInString(name) > maxName {
		return false
	}
	return !strings.ContainsFunc(name, func(r rune) bool { return unicode.IsControl(r) || r == '\u2028' || r == '\u2029' })
}
