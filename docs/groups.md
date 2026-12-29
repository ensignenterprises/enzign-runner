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

The host decides who joins. A host who lets in a made-up member gets what the
others share with the whole group, so every phone shows who is in it, and says when
someone new came.

The relays that help two devices find each other see that they connect and how much
they send, but not what. They are Tailscale's public ones, or the host's own.

## Joining

1. The first time, the server shows an invite for the host's own phone.
2. The host's phone makes more invites. Each works once, for an hour to a day, and
   has an address of its own, so an old invite never shows the way to the server.
3. A phone that uses an invite waits until the host lets it in.
4. The host can remove someone at any time, and anybody can leave. Then the server
   forgets everything from them and for them. What others already got stays on
   their phones until they remove it.

Everything goes through [tailcat](https://github.com/tailscale/tailcat), an
encrypted tunnel without an account, an open port or a VPN. The server only answers
phones whose tunnel key it knows.

## A member's card

A member is the same person as in [a shared file](shared-outings.md): the `id` comes
from their signing key. Their card is an envelope like the one around an outing, with
`card` in the place of `outing`:

| Field | Meaning |
| --- | --- |
| `version` | 1 |
| `id` | Belongs to the key that signed the card |
| `name` | Up to 40 letters |
| `box` | Their public key for locking, P-256 as in X9.63, in Base64 |

Everyone in the group has everyone's card, so joining also takes a `proof`: the
signing key's signature, in DER, over the text `enzign-runner join 1`, the invite's
code and the phone's public tunnel key, with a line break between them.

The server can't change a card, because it can't sign one. A phone keeps the `box`
key it saw first for a member, and tells its owner when it changes.

## A locked result

The content is the file from [shared-outings.md](shared-outings.md), signed by who
it is from. It is locked for one member:

1. Make a new P-256 key for this one result.
2. Agree on a secret with the member's `box` key (ECDH).
3. HKDF-SHA256 over the secret, with the new public key and then the member's as
   salt, and `enzign-runner group 1` as info, gives 32 bytes.
4. AES-256-GCM with a nonce of 12 zero bytes, which is fine because the key is used
   once. The ids of the sender, the member and the outing are authenticated with it,
   16 bytes each.

The box is one byte `1`, the new public key (65 bytes), and what AES made.

## The server's paths

JSON, through the tunnel. The tunnel key says who is asking.

| Path | Who | What |
| --- | --- | --- |
| `POST /v1/join` | An invite's address only | `code`, `card` and `proof`. Gives the group's `address`, and whether the phone is in already (`isIn`) |
| `GET /v1/group` | Members, and who is waiting | The `name`, and for members everyone's `card`. The host also sees who is `waiting` |
| `PUT /v1/group` | Host | A new `name` |
| `PUT /v1/card` | Members | Their own new card, with the same `id` |
| `POST /v1/invites` | Host | `minutes`. Gives a `link` and when it `expires` |
| `POST /v1/members/{id}/approve` | Host | Lets someone in |
| `DELETE /v1/members/{id}` | Host, or oneself | Removes a member, or someone who waits |
| `PUT /v1/boxes/{member}/{outing}` | Members | A box for a member, at most 256 KB. Takes the place of an older one |
| `DELETE /v1/boxes/{member}/{outing}` | Members | Takes back one's own box |
| `GET /v1/boxes?after=N` | Members | What came for them after number `N`, a part at a time. One without a `box` was taken back |
