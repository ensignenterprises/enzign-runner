# Groups

A group shares results by itself. One member runs a small server on a computer of
their own, and invites the others. We run nothing, and never see a group.

The server is a mailbox. Phones put in results that are locked for one member
each, and take out what is for them. Leaderboards are worked out on the phones.

## What the host can and can't see

| The host's computer sees | It can't see |
| --- | --- |
| Who is in the group, by the name they chose | Any run or hike, its time, day or map |
| When a phone connects, and how much it sends to whom | What a member shows to others and not to the host |

It can also hold back a letter, and nobody would know.

The host decides who joins. A host who lets in a made-up member gets what the
others share with the whole group, so every phone shows who is in it, and says when
someone new came.

The relays that help two devices find each other see that they connect and how much
they send, but not what. They are Tailscale's public ones, or the host's own.

## Joining

1. The first time, the server shows an invite for the host's own phone.
2. The host's phone makes more invites. Each works once, for five minutes to a day, and
   has an address of its own, so an old invite never shows the way to the server.
3. A phone that uses an invite waits until the host lets it in.
4. The host can remove someone at any time, and anybody can leave. Then the server
   forgets everything from them and for them. The others' phones don't show what they
   sent anymore, but still have it, because nobody can make a phone forget. It shows
   again when they come back, so a host can't erase results by leaving someone out.
   Leaving counts on the phone at once. It tells the server when that answers, and
   tries for a week.
5. A host who lost their phone starts the server with `-new-host`. The phone that uses
   that invite is the host from then on, and the lost one is out. Only the newest
   invite for a host works.

Everything goes through [tailcat](https://github.com/tailscale/tailcat), an
encrypted tunnel without an account, an open port or a VPN. The server only answers
phones whose tunnel key it knows.

## How things are written

- **JSON** is UTF-8. Unknown fields are ignored. Bytes in JSON are Base64 with
  padding. Ids are UUIDs, in small or capital letters, and count as the same.
- **Signatures** are ECDSA with P-256 and SHA-256 over the exact bytes named, in DER.
- **Public keys** are P-256, uncompressed as in X9.63: 65 bytes that begin with 4.
- An **envelope** has the signed text as a string, so its exact bytes survive:
  `version` 1, the text under a name of its own, the signer's `key` and the
  `signature` over the text. The signer's id is the first 16 bytes of the SHA-256 of
  `key`, as in [shared-outings.md](shared-outings.md).

[`testdata/group-letter.json`](../testdata/group-letter.json) is one example with
every step on the way and made-up keys. Both apps have to open it in their tests, and
the server's tests check that it follows this document.

## A member's card

An envelope with the text under `card`:

| Field | Meaning |
| --- | --- |
| `version` | 1 |
| `id` | The signer's id |
| `name` | 1 to 40 letters, without control characters or spaces around it |
| `box` | Their public key for locking. Not the one for signing |

Someone who changes their name sends a new card with the same id and `box` to every group
they are in. A phone does that at its next look at the group, and once it is let in.

The server can't change a card, because it can't sign one. A phone keeps the `box`
key it saw first for a member, and tells its owner when it changes.

## Joining, step by step

An invite is `enzign-runner://join?addr=ADDRESS&code=CODE`, both percent-encoded. The
address is a tailcat address.

1. The phone makes a tunnel key for this group, a WireGuard key as tailcat uses them,
   and keeps it. It uses the same one for the invite's address and for the group's.
2. It writes the proof's text: `enzign-runner join 1`, a line feed, the code, a line
   feed, and its public tunnel key as Tailscale writes it, `nodekey:` and 64 small
   hexadecimal digits. No line feed at the end. It signs that with the key of its card.
3. Through the tunnel to the invite's address, to TCP port 80, it sends
   `POST /v1/join`:

   ```json
   {"code": "CODE", "card": {"version": 1, "card": "{…}", "key": "…", "signature": "…"}, "proof": "…"}
   ```

4. The answer is `{"group": "…", "address": "…", "isIn": false}`. The phone keeps the
   group's id and address. When it is or was in a group with that id, someone may have
   made an invite that only claims to be for it, to get what is shared there. So the
   phone goes on only when the address is the one it knows, and `GET /v1/group` there
   answers to the new tunnel key. Until then it keeps the old key. Unless it was in the
   group all the time, sharing starts on that day. The phone keeps that day's time zone
   too, and compares when a run really began. Otherwise, travelling could share one from
   the evening before.
5. Until `GET /v1/group` at the group's address says `isIn`, the host hasn't let them
   in.

The proof is needed because everyone in the group has everyone's card. A wrong code
gives 403, and five of them end the invite. A request that makes no sense gives 400
and uses the invite up if its code was right. 409 means that the tunnel key belongs to
someone else.

## A letter

The server decides what arrives and when, so it must not be able to pass off an old
result as a new one, or say that someone took one back. Each result travels in a
letter, an envelope with the text under `letter`:

| Field | Meaning |
| --- | --- |
| `version` | 1 |
| `group` | The group's id, so nothing from one group counts in another |
| `to` | The id of the member it is for |
| `outing` | The id of the outing |
| `revision` | A whole number from 1 to 2^63 - 1 |
| `file` | The file from [shared-outings.md](shared-outings.md), as a string. Missing when the sender took the outing back |

The letter is locked for that member:

1. Make a new P-256 key for this one letter.
2. ECDH with the member's `box` key. The secret is the X coordinate, 32 bytes.
3. HKDF with SHA-256. The secret goes in, the salt is the new public key and then the
   member's `box` key (130 bytes), the info is the text `enzign-runner group 1`, and 32
   bytes come out.
4. AES-256-GCM over the envelope's bytes, with a nonce of 12 zero bytes. That is fine
   because the key is used once. The authenticated data is the ids of the group, the
   sender, the member and the outing, as 16 bytes each and in this order: 64 bytes.

The box is one byte 1, the new public key (65 bytes), what GCM encrypted, and then its
tag (16 bytes). The nonce isn't in it. CryptoKit's `combined` begins with the nonce, so
don't use that. A box has at most 524,288 bytes, counted at the very end.

An outing that is larger goes without its flyover, or else without its map, or else
not at all. The phone only takes fields out of what it sent first of that outing, as
[shared-outings.md](shared-outings.md) says. It never works the numbers out again:
the whole distance would tell what the map of someone else leaves out.

## Sending

A phone doesn't queue letters. It keeps what each member should have of each outing:
a certain file, or nothing, and the revision it last sent that with. Sending means
making the two the same, so an old wish is never sent again after a newer one.

1. Take what the member should have now.
2. Pick the revision: the time in milliseconds since 1970, or one more than the last
   one for this group, member and outing when that is higher. Save it before sending.
3. Make the letter and the box, and `PUT` it. Only one at a time for the same member and
   outing.
4. With 204, note that the member has this. When nobody answers, start over at step 1.
5. With 409, the server has one that is as new or newer, and says which revision it
   has as `latest`. If that is over a day ahead of the phone's clock, the server is
   lying or broken, and the phone stops there and says so. Otherwise it saves `latest`
   as the last one and starts over at step 1.

The server forgets everything from and for someone who leaves. When a member's `since`
isn't what it was, they left and came back, and the phone notes that nobody knows what
they have. When its owner's own `since` changed, the owner was away. The phone then
sends only what they do from that day on, because the time in between is none of the
group's business. It doesn't take back what the others kept from before.

An outing that is only out of sight isn't taken back, such as before the phone has read
all runs, or when Health suddenly has no runs of other apps. But when its owner now
shares less, the phone sends less of the copy it kept, or takes it back. One that was
taken back, or is on its way back, doesn't go out again while it is out of sight. While
the phone can't read what it sent before, it sends nothing. If the list of what was sent
is damaged for good, no run from before that goes out again, because it could have other
numbers now.

What a group gets of a run is also what every friend gets a part of from then on, under
every id the run has on the phone.

A person's keys never leave their phone, so a new phone is a new person, and nobody has
two phones that count apart.

## Reading

A phone keeps the number of the last box it is done with, 0 at first, and asks for what
is after it until `more` is false. It is done with a box when what came of it is saved,
together with its number.

A letter counts only when all of this is true:

- It opens with the sender's id that the server gave as `from`, and is signed by them.
- They are a member of this group.
- `group` is this group, `to` is the phone's owner, and `outing` is what the server gave.
- With a `file`: the file is good, signed by the same key, and its `id` is `outing`.
- `revision` is higher than the last one that counted for this group, sender and
  outing. The phone keeps that number also for what was taken back, when a member
  leaves and comes back, and when its owner does. Its keys stay the same, so an old box
  would open again.

When the sender isn't a member as far as the phone knows, it asks for the group again
first, because someone can have joined in between. If they still aren't one, they were
removed, and the phone is done with the box. It is also done with one that is damaged,
or not newer: later ones must not wait for it. When the answer was cut off or the phone
can't save, it isn't done, and asks again later.

## The server's paths

HTTP to port 80 through the tunnel. The tunnel key says who is asking. Everything is
JSON, except the body of a box.

| Path | Who | What |
| --- | --- | --- |
| `POST /v1/join` | An invite's address only | See above |
| `GET /v1/group` | Members, and who is waiting | `id`, `name` and `isIn`. For members also `members`, and for the host `waiting`: each has a `card`, `since`, and `host` when they are |
| `PUT /v1/group` | Host | `{"name": "…"}`, by the rules for a member's name |
| `PUT /v1/card` | Members | Their own new card, with the same id |
| `POST /v1/invites` | Host | `{"minutes": 60}`, from 5 to 1440. Gives `link` and `expires` |
| `POST /v1/members/{id}/approve` | Host | Lets someone in |
| `DELETE /v1/members/{id}` | Host, or oneself | Removes a member, or someone who waits |
| `PUT /v1/boxes/{member}/{outing}?revision=N` | Members | The box as it is, not JSON and not Base64. `N` is the letter's revision. It takes the place of an older one from the same sender |
| `GET /v1/boxes?after=N` | Members | `{"boxes": [{"number": 7, "from": "…", "outing": "…", "revision": 1, "box": "…"}], "more": false}`, oldest first, with `box` in Base64. Numbers never start over, also not for someone who left and came back |

A change that worked gives 204. Otherwise:

| Status | Meaning |
| --- | --- |
| 400 | The request makes no sense |
| 401 | Nobody here has this tunnel key, such as after being removed |
| 403 | Not allowed, or not in yet |
| 404 | There is no such member. The phone asks who is in the group, and tries once more |
| 409 | For a box, `{"latest": N}`. Otherwise the host can't be removed, or three invites are open already |
| 413, 507 | The box is too large, or there is no room for more |
