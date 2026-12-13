# Contributing to cfg-server-dungeonclub

This repo is a thin container around Dungeon Club's prebuilt release: a `Dockerfile`, an `entrypoint.sh` and one boot
test. **Docker is the only prerequisite.**

## Build and run locally

```bash
docker build -t cfg-server-dungeonclub:local .
mkdir -p data
docker run --rm -p 7070:7070 -v "$PWD/data:/data" --user "$(id -u):$(id -g)" \
  -e DUNGEONCLUB_ACCOUNTS='host a-long-password' cfg-server-dungeonclub:local
```

Run `test/boot.sh` after any change (CI runs it before every publish). It refuses malformed account lists, boots as an
unknown uid on a read-only root, signs each account in over the WebSocket the page uses (`test/login.mjs`, in a node
container), reboots with a changed password, and checks that `docker stop` saves and exits 0.

Moving to a new Dungeon Club release means changing these together in the `Dockerfile`: `DUNGEONCLUB_RELEASE`,
`DUNGEONCLUB_COMMIT` (the commit the release's tag names), both bundles' sha256 checksums, and the `LICENSE.md`
checksum if upstream's license text changed. The build boots the new release once; if it stops writing
`web/images/assets/pc-preview.png` or `ambience/meta.json`, the build fails and says so.

## Commit messages and PRs

Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat`, `fix`, `chore`, `docs`, `ci`, `build`).
Fork, branch from `next` (the release-candidate branch; `main` is released truth and only ever fast-forwarded to),
describe how you tested the container, and explain the *why* in the PR description.

## License

Contributions are accepted under [AGPL-3.0-only](LICENSE). Never vendor upstream's sources or its release bundle.
