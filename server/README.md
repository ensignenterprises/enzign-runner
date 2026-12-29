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
docker exec group /enzign-runner-group -show-invite
```

Or with Go 1.27:

```sh
cd server && go build ./cmd/enzign-runner-group
./enzign-runner-group -name "Sunday crew"
./enzign-runner-group -show-invite   # in another terminal
```

The first time, there is a QR code. Scan it with your phone, which then is the host's
and can invite everyone else. The code works once, for an hour. Start the server again
for a new one.

## Options

| Option | In Docker | Meaning |
| --- | --- | --- |
| `-name` | `GROUP_NAME` | The name of a new group. The host's phone can change it. |
| `-data` | `GROUP_DATA` | The folder with the group. Whoever has it can pretend to be the server, so keep it private. |
| `-relay` | `GROUP_RELAY` | The host name of a [relay](https://tailscale.com/kb/1118/custom-derp-servers) of your own. Without it, Tailscale's public ones help phones find the server. |
| `-new-host` | | Makes an invite for a phone that takes the host's place, such as after you lost yours. The lost one is out once the new one joins. |
| `-show-invite` | | Shows the host's invite of the server that is running. It is never in the log. |

## Work on it

`go test ./...` in this folder runs everything, with a relay on your computer and
without the internet. `group` has the members and their boxes, and `tunnel` the way
in. `phone` is the apps' end of the tunnel, which `tools/build-tunnel.sh` makes into a
library.
