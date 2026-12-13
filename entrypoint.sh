#!/usr/bin/env bash
#
# cfg-server-dungeonclub entrypoint.
#
# Writes the server's working directory and starts it. On every boot each account in
# DUNGEONCLUB_ACCOUNTS is written to login.yaml, which the server reads at start: a
# listed account is made if it is new, and its password is set to the listed one if it
# exists, so a password changed in the app lasts until the next boot. An account that is
# no longer listed is left as it is; the server stores account names only as hashes, so
# this script cannot find it to lock it.
#
# Dungeon Club accounts are game-master accounts. Players have none: they open a
# campaign's link with a display name, and its game master lets each one in.
#
# Everything runs as the uid the container was started with; there is no root step.
# /data must belong to that uid. tini is PID 1; on SIGTERM the server saves and exits 0.
#
# Env:
#   DUNGEONCLUB_ACCOUNTS             REQUIRED. One account per line: `<name> <password>`.
#                                    name      3-64 of [A-Za-z0-9_.@-], starting with a letter or digit; unique
#                                    password  8-128 of [A-Za-z0-9_.~+/=-]
#   DUNGEONCLUB_CAMPAIGNS_PER_ACCOUNT  default 10
#   DUNGEONCLUB_STORAGE_MB_PER_CAMPAIGN  uploads per campaign, default 25

set -euo pipefail

INSTALL=/opt/dungeonclub
DATA_DIR=/data
RUN_DIR=/tmp/dungeonclub
PORT=7070

CAMPAIGNS="${DUNGEONCLUB_CAMPAIGNS_PER_ACCOUNT:-10}"
STORAGE_MB="${DUNGEONCLUB_STORAGE_MB_PER_CAMPAIGN:-25}"

log() { echo "[cfg-server-dungeonclub] $*"; }
die() { echo "[cfg-server-dungeonclub] FATAL: $*" >&2; exit 1; }

# ── Accounts ─────────────────────────────────────────────────────────────────
# Parsed and checked before anything starts: a malformed list ends the container.
NAME_RE='^[A-Za-z0-9][A-Za-z0-9_.@-]{2,63}$'
PASSWORD_RE='^[A-Za-z0-9_.~+/=-]{8,128}$'
NUMBER_RE='^[1-9][0-9]{0,4}$'

[ -n "${DUNGEONCLUB_ACCOUNTS:-}" ] || die "DUNGEONCLUB_ACCOUNTS is empty: list at least one account"
[[ "$CAMPAIGNS" =~ $NUMBER_RE ]] || die "DUNGEONCLUB_CAMPAIGNS_PER_ACCOUNT must be a whole number"
[[ "$STORAGE_MB" =~ $NUMBER_RE ]] || die "DUNGEONCLUB_STORAGE_MB_PER_CAMPAIGN must be a whole number"

declare -A seen=()
login_lines=()
line_no=0
while IFS= read -r line || [ -n "$line" ]; do
  line_no=$((line_no + 1))
  [ -z "${line// /}" ] && continue
  read -r name password extra <<<"$line"
  [ -z "${extra:-}" ] || die "account line $line_no has more than a name and a password"
  [[ "$name" =~ $NAME_RE ]] || die "account line $line_no: the name is not 3-64 of [A-Za-z0-9_.@-]"
  [[ "${password:-}" =~ $PASSWORD_RE ]] || die "account line $line_no: the password is not 8-128 of [A-Za-z0-9_.~+/=-]"
  [ -z "${seen[$name]:-}" ] || die "account line $line_no repeats a name"
  seen[$name]=1
  login_lines+=("$name: $password")
done <<<"$DUNGEONCLUB_ACCOUNTS"
[ "${#login_lines[@]}" -gt 0 ] || die "DUNGEONCLUB_ACCOUNTS lists no account"

# ── Working directory ────────────────────────────────────────────────────────
[ -d "$DATA_DIR" ] && [ -w "$DATA_DIR" ] || die "$DATA_DIR is missing or not writable by uid $(id -u)"

rm -rf "$RUN_DIR"
mkdir -m 0700 "$RUN_DIR"
# The server makes the directory its own path names its working directory, so it is started through a link here.
for part in server web mail ambience; do ln -s "$INSTALL/$part" "$RUN_DIR/$part"; done

cat >"$RUN_DIR/config.yaml" <<EOF
database_path: $DATA_DIR
campaigns_per_account: $CAMPAIGNS
storage_megabytes_per_campaign: $STORAGE_MB
EOF

(umask 077 && printf '%s\n' "${login_lines[@]}" >"$RUN_DIR/login.yaml")
log "${#login_lines[@]} account(s) written"

cd "$RUN_DIR"
# unlock-boot=1 keeps the bootstrapper from forking a detached child, which would leave
# PID 1's child exiting at once. The music player downloads from YouTube; it stays off.
exec env unlock-boot=1 "$RUN_DIR/server" --port "$PORT" --mock-account --no-music --bootstrap none
