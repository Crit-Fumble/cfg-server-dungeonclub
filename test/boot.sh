#!/usr/bin/env bash
#
# Boots the image as an arbitrary uid, on a read-only root filesystem, and proves:
#   - a malformed account list ends the container at once with exit 1;
#   - the server becomes healthy, serves its page, and answers its player count;
#   - each listed account signs in over the WebSocket with its password, and a wrong
#     password or an unlisted name is refused;
#   - a reboot with a changed password signs in with the new one and refuses the old;
#   - everything it keeps is under /data;
#   - `docker stop` saves and the container exits 0.
#
# Docker is the only prerequisite: the sign-ins run in a node container that shares the
# server's network namespace. Builds the image unless IMAGE names one.
#
#   test/boot.sh
#   IMAGE=ghcr.io/crit-fumble/cfg-server-dungeonclub:next test/boot.sh

set -euo pipefail

cd "$(dirname "$0")/.."
IMAGE="${IMAGE:-cfg-server-dungeonclub:test}"
NODE_IMAGE="node:22-alpine@sha256:0e1754758c2df4cfa3e68d59e2e1b7374bb7fd9ea6328eaaacf15cc934af8202"
RUN="dc-boot-$$"
WORK="$(mktemp -d)"

cleanup() {
  docker rm -f "$RUN" >/dev/null 2>&1 || true
  docker run --rm -v "$WORK:/w" --entrypoint rm "$NODE_IMAGE" -rf /w/data >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

if [ -z "${IMAGE_PREBUILT:-}" ] && [ "$IMAGE" = "cfg-server-dungeonclub:test" ]; then
  docker build -t "$IMAGE" .
fi

echo "== a malformed account list is refused"
for accounts in '' 'ab password1' 'alice short' 'alice pass word1' $'alice password1\nalice password2' '-alice password1'; do
  rc=0
  docker run --rm -e "DUNGEONCLUB_ACCOUNTS=$accounts" "$IMAGE" >"$WORK/bad.log" 2>&1 || rc=$?
  [ "$rc" -eq 1 ] || { cat "$WORK/bad.log"; fail "expected exit 1 for accounts '$accounts', got $rc"; }
  grep -q 'FATAL' "$WORK/bad.log" || { cat "$WORK/bad.log"; fail "no FATAL line for accounts '$accounts'"; }
done

mkdir -p "$WORK/data"
chmod 0777 "$WORK/data"

boot() {
  docker rm -f "$RUN" >/dev/null 2>&1 || true
  docker run -d --name "$RUN" --user 9000:9000 --read-only --tmpfs /tmp:mode=1777 \
    -v "$WORK/data:/data" -e "DUNGEONCLUB_ACCOUNTS=$1" "$IMAGE" >/dev/null
  local i
  for i in $(seq 1 45); do
    case "$(docker inspect "$RUN" --format '{{.State.Health.Status}}')" in
      healthy) return 0 ;;
      unhealthy) break ;;
    esac
    docker inspect "$RUN" --format '{{.State.Running}}' | grep -q true || break
    sleep 2
  done
  docker logs "$RUN" 2>&1 | tail -40
  fail "the server did not become healthy"
}

# Each argument pair is `<name> <password>`; prints one JSON line per sign-in.
logins() {
  docker run --rm --network "container:$RUN" -v "$PWD/test:/t:ro" "$NODE_IMAGE" node /t/login.mjs ws://127.0.0.1:7070/ws "$@"
}

expect_signin() {
  local name="$1" password="$2" want="$3" got
  got="$(logins "$name" "$password" | sed -n 's/.*"signedIn":\([a-z]*\).*/\1/p')"
  [ "$got" = "$want" ] || fail "sign-in as $name: expected signedIn=$want, got '${got:-no reply}'"
  echo "   $name signedIn=$got"
}

http() {
  docker run --rm --network "container:$RUN" "$NODE_IMAGE" node --input-type=module -e '
    const r = await fetch(process.argv[1]); console.log(r.status); console.log((await r.text()).slice(0, 200))' "$1"
}

echo "== first boot"
boot $'gm-alice first-password-1\ngm-bob second-password-2'
page="$(http http://127.0.0.1:7070/)"
[ "$(head -1 <<<"$page")" = 200 ] || fail "the page did not answer 200"
online="$(http http://127.0.0.1:7070/online)"
grep -q '^Connections: 0' <<<"$online" || fail "the player count did not answer: $online"
echo "   page 200, $(sed -n 2p <<<"$online")"
expect_signin gm-alice first-password-1 true
expect_signin gm-bob second-password-2 true
expect_signin gm-alice wrong-password-1 false
expect_signin gm-carol first-password-1 false

echo "== a reboot with a changed password"
docker stop "$RUN" >/dev/null
boot $'gm-alice changed-password-3'
expect_signin gm-alice changed-password-3 true
expect_signin gm-alice first-password-1 false

echo "== what it keeps is under /data"
[ -f "$WORK/data/database/data.json" ] || fail "no database/data.json under /data"
[ -d "$WORK/data/database_backup" ] || fail "no database_backup under /data"
echo "   $(cd "$WORK/data" && ls | tr '\n' ' ')"

echo "== docker stop saves and exits 0"
docker stop -t 20 "$RUN" >/dev/null
code="$(docker inspect "$RUN" --format '{{.State.ExitCode}}')"
[ "$code" = 0 ] || { docker logs "$RUN" 2>&1 | tail -20; fail "exit code $code"; }
docker logs "$RUN" 2>&1 | tail -3 | grep -q 'Saved!' || fail "no save on stop"
echo "   exit 0, saved"

echo "PASS"
