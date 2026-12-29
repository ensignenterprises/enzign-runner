package group

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"flag"
	"os"
	"testing"

	"github.com/google/uuid"
)

var update = flag.Bool("update", false, "make testdata/group-letter.json again")

const examplePath = "../../testdata/group-letter.json"

// example is one letter with every step on the way, which both apps must be
// able to open. The keys in it are made up and belong to nobody. The server has
// no code that does any of this: it is only here, in a test.
type example struct {
	Note          string    `json:"note"`
	Group         uuid.UUID `json:"group"`
	Outing        uuid.UUID `json:"outing"`
	Revision      uint64    `json:"revision"`
	SenderKey     []byte    `json:"senderSigningKey"` // the private number, 32 bytes
	SenderCard    Card      `json:"senderCard"`
	MemberID      uuid.UUID `json:"member"`
	MemberBoxKey  []byte    `json:"memberBoxKey"` // the private number, 32 bytes
	MemberBox     []byte    `json:"memberBoxPublicKey"`
	Letter        string    `json:"letter"`   // what is signed
	Plain         string    `json:"envelope"` // what is locked
	OnceKey       []byte    `json:"onceKey"`  // the private number, 32 bytes
	SharedSecret  []byte    `json:"sharedSecret"`
	AESKey        []byte    `json:"aesKey"`
	Authenticated []byte    `json:"authenticated"`
	Box           []byte    `json:"box"`
	Join          struct {
		Code   string `json:"code"`
		Tunnel string `json:"tunnel"`
		Text   string `json:"text"`
		Proof  []byte `json:"proof"`
	} `json:"join"`
}

type letterEnvelope struct {
	Version   int    `json:"version"`
	Letter    string `json:"letter"`
	Key       []byte `json:"key"`
	Signature []byte `json:"signature"`
}

type letterText struct {
	Version  int       `json:"version"`
	Group    uuid.UUID `json:"group"`
	To       uuid.UUID `json:"to"`
	Outing   uuid.UUID `json:"outing"`
	Revision uint64    `json:"revision"`
	File     *string   `json:"file,omitempty"`
}

func lockKey(secret, oncePublic, memberPublic []byte) ([]byte, error) {
	return hkdf.Key(sha256.New, secret, append(bytes.Clone(oncePublic), memberPublic...), "enzign-runner group 1", 32)
}

func gcm(key []byte) (cipher.AEAD, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

func together(ids ...uuid.UUID) (all []byte) {
	for _, id := range ids {
		all = append(all, id[:]...)
	}
	return all
}

func makeExample(t *testing.T) example {
	t.Helper()
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	sender := newPhone(t, "Theo")
	signing, err := sender.key.Bytes()
	must(err)
	member := newPhone(t, "Maya")
	box, err := ecdh.P256().GenerateKey(rand.Reader)
	must(err)
	once, err := ecdh.P256().GenerateKey(rand.Reader)
	must(err)
	e := example{
		Note:  "Made up. Nobody uses these keys. See docs/groups.md.",
		Group: uuid.New(), Outing: uuid.New(), Revision: 1798542000000, SenderKey: signing, SenderCard: sender.card, MemberID: member.id,
		MemberBoxKey: box.Bytes(), MemberBox: box.PublicKey().Bytes(), OnceKey: once.Bytes(),
	}
	text, err := json.Marshal(letterText{Version: 1, Group: e.Group, To: e.MemberID, Outing: e.Outing, Revision: e.Revision})
	must(err)
	e.Letter = string(text)
	plain, err := json.Marshal(letterEnvelope{Version: 1, Letter: e.Letter, Key: sender.public(), Signature: sender.sign(text)})
	must(err)
	e.Plain = string(plain)
	e.SharedSecret, err = once.ECDH(box.PublicKey())
	must(err)
	e.AESKey, err = lockKey(e.SharedSecret, once.PublicKey().Bytes(), e.MemberBox)
	must(err)
	e.Authenticated = together(e.Group, sender.id, e.MemberID, e.Outing)
	lock, err := gcm(e.AESKey)
	must(err)
	e.Box = lock.Seal(append([]byte{1}, once.PublicKey().Bytes()...), make([]byte, 12), plain, e.Authenticated)
	e.Join.Code, e.Join.Tunnel = "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "nodekey:"+"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	e.Join.Text = string(ProofText(e.Join.Code, e.Join.Tunnel))
	e.Join.Proof = sender.sign([]byte(e.Join.Text))
	return e
}

// open does what docs/groups.md tells a phone to do.
func (e example) open(box []byte, from uuid.UUID) (letterText, error) {
	var text letterText
	if len(box) < 1+65+16 || box[0] != 1 {
		return text, errors.New("not a box")
	}
	mine, err := ecdh.P256().NewPrivateKey(e.MemberBoxKey)
	if err != nil {
		return text, err
	}
	once, err := ecdh.P256().NewPublicKey(box[1:66])
	if err != nil {
		return text, err
	}
	secret, err := mine.ECDH(once)
	if err != nil {
		return text, err
	}
	key, err := lockKey(secret, box[1:66], mine.PublicKey().Bytes())
	if err != nil {
		return text, err
	}
	lock, err := gcm(key)
	if err != nil {
		return text, err
	}
	plain, err := lock.Open(nil, make([]byte, 12), box[66:], together(e.Group, from, e.MemberID, e.Outing))
	if err != nil {
		return text, err
	}
	var envelope letterEnvelope
	if err := json.Unmarshal(plain, &envelope); err != nil {
		return text, err
	}
	signer, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), envelope.Key)
	digest := sha256.Sum256([]byte(envelope.Letter))
	if err != nil || personID(envelope.Key) != from || !ecdsa.VerifyASN1(signer, digest[:], envelope.Signature) {
		return text, errors.New("signed by someone else")
	}
	return text, json.Unmarshal([]byte(envelope.Letter), &text)
}

func TestTheExampleFollowsTheDocument(t *testing.T) {
	if *update {
		text, err := json.MarshalIndent(makeExample(t), "", "  ")
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(examplePath, append(text, '\n'), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	text, err := os.ReadFile(examplePath)
	if err != nil {
		t.Fatal(err)
	}
	var e example
	if err := json.Unmarshal(text, &e); err != nil {
		t.Fatal(err)
	}
	sender, err := e.SenderCard.open()
	if err != nil {
		t.Fatal(err)
	}
	letter, err := e.open(e.Box, sender.ID)
	if err != nil {
		t.Fatal(err)
	}
	if letter.Group != e.Group || letter.To != e.MemberID || letter.Outing != e.Outing || letter.Revision != e.Revision || letter.File != nil {
		t.Fatalf("%+v", letter)
	}
	if !bytes.Equal(e.Authenticated, together(e.Group, sender.ID, e.MemberID, e.Outing)) {
		t.Fatal("other authenticated bytes")
	}
	if _, err := e.open(e.Box, e.MemberID); err == nil {
		t.Fatal("it opens as from someone else")
	}
	for _, at := range []int{0, 5, 70, len(e.Box) - 1} {
		bad := bytes.Clone(e.Box)
		bad[at] ^= 1
		if _, err := e.open(bad, sender.ID); err == nil {
			t.Fatalf("byte %d can change", at)
		}
	}
	request := Request{Code: e.Join.Code, Card: e.SenderCard, Proof: e.Join.Proof}
	if _, err := request.open(e.Join.Tunnel); err != nil || e.Join.Text != string(ProofText(e.Join.Code, e.Join.Tunnel)) {
		t.Fatal("the example can't join:", err)
	}
}
