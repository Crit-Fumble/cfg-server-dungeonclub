# cfg-server-dungeonclub

A container image of [Dungeon Club](https://github.com/doodlezucc/dungeonclub), a browser tabletop for maps, tokens and
fog of war, as Crit-Fumble hosts it: one server per container, one port, nothing to compile.

It runs on its own, with no account anywhere:

```sh
docker build -t cfg-server-dungeonclub:local .
mkdir -p /tmp/dungeonclub-data
docker run --rm -p 7070:7070 -v /tmp/dungeonclub-data:/data \
  -e DUNGEONCLUB_ACCOUNTS='host a-long-password' cfg-server-dungeonclub:local
```

Open http://localhost:7070/ and sign in as `host`. Run it as your own uid (`--user "$(id -u):$(id -g)"`) when `/data`
belongs to you; the image needs no root.

## What it carries

Upstream's prebuilt release bundle, `2025-06-14` (commit `14cf783`), checked by sha256 for each architecture, and
upstream's MIT license at `/opt/dungeonclub/LICENSE.md`. The build boots the server once so that its asset previews
and track list exist, and the install is read-only from then on.

## Accounts

Dungeon Club accounts belong to game masters; players have none. A player opens a campaign's link, picks a display
name, and the game master, who must be online, lets them in.

`DUNGEONCLUB_ACCOUNTS` lists the accounts, one `<name> <password>` per line, and is required. Every boot writes them to
the server's `login.yaml`: a new name gets an account, and a listed name gets the listed password back, so a password
changed in the app lasts until the next boot. A name dropped from the list keeps its account and its last password:
the server stores names only as hashes, so the entrypoint cannot find it to lock it.

| env | default | |
|---|---|---|
| `DUNGEONCLUB_ACCOUNTS` | none | one `<name> <password>` per line; name 3-64 of `[A-Za-z0-9_.@-]`, password 8-128 of `[A-Za-z0-9_.~+/=-]` |
| `DUNGEONCLUB_CAMPAIGNS_PER_ACCOUNT` | 10 | |
| `DUNGEONCLUB_STORAGE_MB_PER_CAMPAIGN` | 25 | uploads per campaign |

## Where it writes

| path | holds |
|---|---|
| `/data/database/` | accounts, campaigns and their uploads |
| `/data/database_backup/` | the server's daily and weekly zips |
| `/tmp/dungeonclub/` | its working directory, made at each start: `config.yaml`, `login.yaml` (mode 0600) and links into the install |

The root filesystem can be mounted read-only with a tmpfs at `/tmp`. On SIGTERM the server saves and exits 0.

## Endpoints

Port 7070 serves the page at `/`, the WebSocket at `/ws` and the player count at `/online`
(`Connections: N` and `Logged in: M`), which the health check reads.

## Before putting it on the internet

- **`/untaint?url=` fetches any URL the caller names**, from the server's own network, with no sign-in. The client
  uses it to load an image from another site. A proxy in front should refuse that path, or the container's network
  should reach nothing but the internet.
- `/<name>.mp4` redirects to the upstream repository on GitHub (the landing page's demo videos).
- The music player downloads from YouTube, and needs yt-dlp; the entrypoint starts the server with it off.
- With mail off, nobody can finish making an account: the activation code is only ever mailed. The code is five
  characters and a connection may guess it without limit, so a proxy's rate limit is what bounds a guesser.

## Test

`test/boot.sh` builds the image and boots it as uid 9000 on a read-only root: a malformed account list exits 1, each
account signs in over the WebSocket and a wrong password is refused, a reboot changes a password, everything kept is
under `/data`, and `docker stop` saves and exits 0. Docker is the only prerequisite.

## License

This repo's own files are AGPL-3.0-only ([LICENSE](LICENSE)). The image it builds contains:

- Dungeon Club, MIT (© doodlezucc; source at <https://github.com/doodlezucc/dungeonclub>, at the commit the
  Dockerfile's `DUNGEONCLUB_COMMIT` names), as upstream's prebuilt release bundle, unchanged; its license text is at
  `/opt/dungeonclub/LICENSE.md` in the image;
- Ubuntu's base image and its `tini` package.

None is vendored here.
