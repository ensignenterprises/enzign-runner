# The group server

Runs one [group](../docs/groups.md) on a computer of yours. It passes locked results
from phone to phone and can't read them. It needs no account, no open port and no
change to your router.

The computer has to be on for results to arrive. Phones keep what they have, and
send the rest later.

## Start it

With Docker:

```sh
docker build -t enzign-runner-group server
docker run -d --name group --restart unless-stopped --read-only --cap-drop ALL \
  -v enzign-runner-group:/data -e GROUP_NAME="Sunday crew" enzign-runner-group
docker logs group
```

Or with Go 1.27:

```sh
cd server && go run ./cmd/enzign-runner-group -name "Sunday crew"
```

The first time, it shows a QR code. Scan it with your phone, which then is the host's
and can invite everyone else. The code works once, for an hour. Start the server again
for a new one.

## Options

| Option | In Docker | Meaning |
| --- | --- | --- |
| `-name` | `GROUP_NAME` | The name of a new group. The host's phone can change it. |
| `-data` | `GROUP_DATA` | The folder with the group. Whoever has it can pretend to be the server, so keep it private. |
| `-relay` | `GROUP_RELAY` | The host name of a [relay](https://tailscale.com/kb/1118/custom-derp-servers) of your own. Without it, Tailscale's public ones help phones find the server. |
| `-new-host` | | Shows an invite for another host, such as after you lost your phone. |

## Work on it

`go test ./...` in this folder runs everything, with a relay on your computer and
without the internet. `group` has the members and their boxes, and `tunnel` the way
in.
