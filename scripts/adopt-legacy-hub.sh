#!/usr/bin/env bash
#
# Move a hand-started RBY MMO hub (a release .zip unpacked by hand and a
# `docker run`) onto the setup run-server.sh / upgrade-server.sh manage: a
# git clone at a release tag, started by docker compose. The join code,
# bans, allowlist, ranking and history come along: the old container's /data
# is copied into the compose volume before the new hub starts.
#
# Once this has run, scripts/upgrade-server.sh (and the Deploy hubs workflow,
# which calls it over SSH) can upgrade this box like any other.
#
#   curl -fsSL https://raw.githubusercontent.com/alamops/RBYMMOMod/main/scripts/adopt-legacy-hub.sh \
#     | bash -s -- --generation 1
#
# Options:
#   --container <name>   the old container (default: rby-mmo-hub, or the only
#                        container whose image is not a compose build)
#   --generation <1|2|3> hub lock for the new install (default: what the old
#                        config.json says, else 1)
#   --port <n>           host port (default: the one the old container publishes)
#   --version <tag>      release to install (default: newest release)
#   --dir <path>         where to clone (default /opt/RBYMMOMod)
#   --dry-run            print the plan; change nothing
#
# Downtime is the restart only: the image is built while the old hub is still
# serving. If anything fails after the old hub stops, it is started again.
# The old container is left stopped (renamed <name>-legacy) and its data is
# never deleted; remove it yourself once the new hub is fine:
#   docker rm <name>-legacy

set -euo pipefail

REPO_SLUG="${RBY_MMO_REPO:-alamops/RBYMMOMod}"
REPO_URL="https://github.com/${REPO_SLUG}.git"
NEW_NAME="rby-mmo-hub"

LEGACY=""
GENERATION=""
PORT=""
VERSION="latest"
DIR="/opt/RBYMMOMod"
DRY_RUN=0

fail() { printf '%s\n' "!! $*" >&2; exit 2; }
note() { printf '%s\n' "-> $*"; }
warn() { printf '%s\n' "** $*" >&2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --container) LEGACY="${2:?}"; shift 2 ;;
    --generation|-g)
      case "${2:-}" in 1|2|3) GENERATION="$2" ;; *) fail "--generation must be 1, 2 or 3" ;; esac
      shift 2 ;;
    --port)
      case "${2:-}" in ''|*[!0-9]*) fail "--port must be a number" ;; esac
      PORT="$2"; shift 2 ;;
    --version|-v) VERSION="${2:?}"; shift 2 ;;
    --dir) DIR="${2:?}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) sed -n '2,32p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null || true; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done

command -v docker >/dev/null 2>&1 || fail "docker is not on PATH"
command -v git >/dev/null 2>&1 || fail "git is not on PATH (apt-get install -y git)"
command -v curl >/dev/null 2>&1 || fail "curl is not on PATH"
docker info >/dev/null 2>&1 || fail "cannot talk to Docker; run as root"
docker compose version >/dev/null 2>&1 || fail "Docker Compose v2 is missing (apt-get install -y docker-compose-plugin)"

compose_project_of() {
  docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$1" 2>/dev/null || true
}

# --- find the old hub ------------------------------------------------------
if [ -z "$LEGACY" ]; then
  if docker container inspect "$NEW_NAME" >/dev/null 2>&1; then
    LEGACY="$NEW_NAME"
  else
    # Any non-compose container publishing 7788 inside.
    LEGACY="$(docker ps -a --format '{{.Names}} {{.Ports}}' | awk '/7788\/tcp/ { print $1 }' | head -n 1)"
  fi
  [ -n "$LEGACY" ] || {
    docker ps -a --format 'table {{.Names}}\t{{.Image}}\t{{.Ports}}' >&2
    fail "no hub container found. Pass --container <name> (one of the above)."
  }
fi
docker container inspect "$LEGACY" >/dev/null 2>&1 || fail "no container named ${LEGACY}"
if [ -n "$(compose_project_of "$LEGACY")" ]; then
  fail "${LEGACY} is already managed by docker compose. Nothing to adopt; upgrade it with scripts/upgrade-server.sh."
fi

DATA_MOUNT="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Type}}:{{if .Name}}{{.Name}}{{else}}{{.Source}}{{end}}{{end}}{{end}}' "$LEGACY")"
[ -n "$DATA_MOUNT" ] || fail "${LEGACY} has no /data mount, so this script cannot tell where its join code lives. Copy /data out with: docker cp ${LEGACY}:/data ./hub-data"
RESTART_POLICY="$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$LEGACY")"
WAS_RUNNING="$(docker inspect -f '{{.State.Running}}' "$LEGACY")"

if [ -z "$PORT" ]; then
  PORT="$(docker inspect -f '{{range $p, $b := .HostConfig.PortBindings}}{{range $b}}{{.HostPort}} {{end}}{{end}}' "$LEGACY" | awk '{ print $1 }')"
  PORT="${PORT:-7788}"
fi

# Reads the old config.json through the old container's own mounts, so a
# bind mount and a named volume look the same.
peek() {
  docker run --rm --volumes-from "$LEGACY":ro --entrypoint /bin/sh node:24-alpine -c "$1" 2>/dev/null || true
}
HAS_CONFIG="$(peek 'test -f /data/config.json && echo yes')"
[ "$HAS_CONFIG" = yes ] || fail "${LEGACY}'s /data (${DATA_MOUNT}) has no config.json, so there is no join code to keep. If this is right, install fresh with run-server.sh instead."
OLD_GEN="$(peek 'cat /data/config.json' | sed -n 's/.*"generation"[[:space:]]*:[[:space:]]*\([123]\).*/\1/p' | head -n 1)"
if [ -z "$GENERATION" ]; then
  GENERATION="${OLD_GEN:-1}"
elif [ -n "$OLD_GEN" ] && [ "$OLD_GEN" != "$GENERATION" ]; then
  warn "the old hub is locked to generation ${OLD_GEN}; the new one will be ${GENERATION}."
fi

if [ "$VERSION" = latest ]; then
  VERSION="$(curl -fsSL "https://api.github.com/repos/${REPO_SLUG}/releases/latest" \
    | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  [ -n "$VERSION" ] || fail "could not read the newest release from GitHub; pass --version vX.Y.Z"
fi
case "$VERSION" in v*) ;; *) VERSION="v${VERSION}" ;; esac

LEGACY_RENAMED="${LEGACY}-legacy"

cat <<EOF
RBY MMO hub — adopt a hand-started hub

  old container  ${LEGACY}  (running: ${WAS_RUNNING}, restart: ${RESTART_POLICY:-no})
  old data       ${DATA_MOUNT}  (left in place, copied, never deleted)
  new checkout   ${DIR} at ${VERSION}
  port           ${PORT}
  generation     ${GENERATION}
  afterwards     old container kept, stopped, as ${LEGACY_RENAMED}
EOF

if [ "$DRY_RUN" -eq 1 ]; then
  note "dry-run: nothing changed."
  exit 0
fi

docker container inspect "$LEGACY_RENAMED" >/dev/null 2>&1 \
  && fail "a container named ${LEGACY_RENAMED} already exists (an earlier run?). Remove or rename it first."

# --- clone and build while the old hub keeps serving -----------------------
if [ -e "$DIR" ]; then
  fail "${DIR} already exists. Pass --dir with a new path."
fi
note "cloning ${REPO_SLUG} ${VERSION} into ${DIR}"
mkdir -p "$(dirname "$DIR")"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$VERSION" "$REPO_URL" "$DIR"
printf 'RBY_MMO_HOST_PORT=%s\nRBY_MMO_GENERATION=%s\n' "$PORT" "$GENERATION" > "${DIR}/server/.env"
cd "${DIR}/server"
note "building the image (old hub still up)"
docker compose build -q

# --- swap -----------------------------------------------------------------
SWAPPED=0
rollback() {
  local rc=$?
  [ "$SWAPPED" -eq 1 ] || exit "$rc"
  warn "adoption failed; putting the old hub back."
  docker compose down >/dev/null 2>&1 || true   # never -v: the new volume stays for a look
  docker rename "$LEGACY_RENAMED" "$LEGACY" >/dev/null 2>&1 || true
  docker update --restart="${RESTART_POLICY:-no}" "$LEGACY" >/dev/null 2>&1 || true
  if [ "$WAS_RUNNING" = true ]; then docker start "$LEGACY" >/dev/null 2>&1 || true; fi
  warn "old hub ${LEGACY} restored. ${DIR} is left for inspection."
  exit "$rc"
}
trap rollback EXIT

note "stopping ${LEGACY}"
SWAPPED=1
docker stop -t 15 "$LEGACY" >/dev/null
# `always` would bring it back on the next reboot and fight for the port.
docker update --restart=no "$LEGACY" >/dev/null
docker rename "$LEGACY" "$LEGACY_RENAMED"

docker compose create >/dev/null
NEW_VOL="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}' "$NEW_NAME")"
[ -n "$NEW_VOL" ] || fail "the new container has no /data volume"
if docker run --rm -v "${NEW_VOL}:/to:ro" --entrypoint /bin/sh node:24-alpine -c 'test -f /to/config.json' 2>/dev/null; then
  fail "volume ${NEW_VOL} already holds a config.json (an earlier install on this box). Refusing to overwrite it."
fi

note "copying /data from ${LEGACY_RENAMED} into volume ${NEW_VOL}"
docker run --rm --user 0 --volumes-from "$LEGACY_RENAMED":ro -v "${NEW_VOL}:/to" \
  --entrypoint /bin/sh node:24-alpine -c \
  'tar -C /data --exclude=./admin.sock -cf - . | tar -C /to -xpf - && chown -R 10001:10001 /to && chmod 0700 /to'

note "starting the new hub"
docker compose up -d

status=""
for _ in $(seq 1 36); do
  status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$NEW_NAME" 2>/dev/null || true)"
  [ "$status" = healthy ] && break
  [ "$status" = unhealthy ] && break
  sleep 2
done
if [ "$status" != healthy ]; then
  docker compose logs --tail 40 hub >&2 || true
  fail "new hub is ${status:-not running}"
fi
docker compose exec -T hub rby-mmo-hub invite list >/dev/null \
  || fail "new hub is up but cannot read its join codes"

SWAPPED=0
trap - EXIT

cat <<EOF

Adopted. The hub now runs from ${DIR} (${VERSION}, generation ${GENERATION}, port ${PORT})
with the same join code and data.

  check:    cd ${DIR}/server && docker compose exec hub rby-mmo-hub invite list --reveal
  upgrade:  bash ${DIR}/scripts/upgrade-server.sh   (or let the Deploy hubs workflow do it)
  cleanup:  docker rm ${LEGACY_RENAMED}             (once you are happy; its data stays on ${DATA_MOUNT})
EOF
