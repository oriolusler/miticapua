#!/usr/bin/env bash
# Deploys the current git checkout of miticapua to the Synology NAS as a
# Container Manager project. Replaces the old Jenkins pipeline. Plain script,
# no magic: run it, read it, audit it.
#
# One-time setup on the NAS before the first run:
#   1. Container Manager -> Project -> Create, name "miticapua", path
#      /volume1/docker/miticapua, "Use existing docker-compose.yml".
#      (Running compose only from the CLI works, but the project would not
#      show up in the Container Manager GUI.)
#   2. Put a filled-in .env there (see .env.example). This script never
#      touches the NAS's .env.
#   3. Back up the existing database before the first deploy -- Hibernate runs
#      with ddl-auto=update against it:
#        sudo docker exec <postgres-container> pg_dump -U root pua > pua-backup.sql
#
# What it does, in order:
#   1. Syncs the working tree to the NAS project dir over SSH (tar, not rsync
#      -- macOS's bundled openrsync has a protocol incompatibility with the
#      classic rsync Synology ships and fails with a misleading
#      "Permission denied, please try again."). Never touches the NAS .env.
#   2. Rebuilds the image and recreates the container if the image changed,
#      under the same compose project name Container Manager uses, so the GUI
#      keeps tracking the containers this script touches.
#      Runs via sudo on the NAS: Container Manager locks docker.sock to
#      root:root (there is no `docker` group), so every compose call needs the
#      NAS user's sudo password. Set NAS_PASSWORD in your local .env to supply
#      it automatically -- it is piped to `sudo -S` over stdin, never passed as
#      a command-line argument, so it never appears in a `ps` listing.
#      (Not --no-cache by default: `docker compose build` correctly
#      invalidates the COPY layer when sources change. Pass --no-cache if you
#      ever suspect otherwise.)
#   3. Smoke-tests the deployed app: GETs / and /resume and expects HTTP 200.
#      /resume actually queries Postgres, so a green run also proves the
#      container reached the existing database.
#
# Usage: scripts/deploy-nas.sh [--no-cache]
#
# Override any of these via environment variables if the NAS ever changes:
set -euo pipefail

NAS_HOST="${NAS_HOST:-192.168.1.220}"
NAS_PORT="${NAS_PORT:-22}"
NAS_USER="${NAS_USER:-suli-admin-4327}"
NAS_PROJECT_DIR="${NAS_PROJECT_DIR:-/volume1/docker/miticapua}"
NAS_DOCKER_COMPOSE="${NAS_DOCKER_COMPOSE:-/volume1/@appstore/ContainerManager/usr/bin/docker-compose}"
# MUST match the Container Manager project's name, which is NOT necessarily the
# directory name. CM's project here is called "pua" while the directory is
# /volume1/docker/miticapua -- and compose defaults the project name to the
# directory's basename. Without an explicit -p, this script would build a
# SECOND project called "miticapua" alongside CM's "pua": duplicate containers,
# a port clash on 8002/8009, and containers CM does not know about. Passing -p
# makes the CLI and the GUI operate on the same containers.
NAS_COMPOSE_PROJECT="${NAS_COMPOSE_PROJECT:-pua}"
# Derived from NAS_HOST rather than repeating the address, so there is only
# one place to change when the NAS moves. (myfin's copy of this script had
# both hardcoded separately and they drifted apart when the LAN changed.)
APP_URL="${APP_URL:-http://$NAS_HOST:8002}"

NO_CACHE=""
if [ "${1:-}" = "--no-cache" ]; then
  NO_CACHE="--no-cache"
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_DIR"

# Only used for the sudo password; the app's own config lives in the NAS's
# .env, which this script deliberately never reads or writes.
NAS_PASSWORD=""
if [ -f .env ]; then
  NAS_PASSWORD="$(sed -n 's/^NAS_PASSWORD=//p' .env | tail -n 1 | tr -d '"')"
fi

SSH="ssh -p $NAS_PORT $NAS_USER@$NAS_HOST"

echo "==> 1/3 Syncing source to $NAS_USER@$NAS_HOST:$NAS_PROJECT_DIR"
# COPYFILE_DISABLE stops macOS tar from writing AppleDouble (._*) sidecar
# files that the Linux side would otherwise have to clean up.
COPYFILE_DISABLE=1 tar -czf - \
  --exclude=.git \
  --exclude=.gradle \
  --exclude=build \
  --exclude=pgdata \
  --exclude=pgdata-test \
  --exclude=.env \
  --exclude=.idea \
  --exclude=.DS_Store \
  . | $SSH "mkdir -p '$NAS_PROJECT_DIR' && cd '$NAS_PROJECT_DIR' && tar -xzf -"

if [ -n "$NAS_PASSWORD" ]; then
  echo "==> 2/3 Rebuilding and recreating the container (using NAS_PASSWORD from .env)"
  # Single-quoted (with embedded quotes escaped) before being embedded in the
  # remote script so it survives the NAS shell's parsing unmangled whatever
  # characters it contains, then fed to each `sudo -S` via a here-string --
  # never as an argument -- so it never shows up in `ps` on the NAS.
  QUOTED_NAS_PASSWORD="'$(printf '%s' "$NAS_PASSWORD" | sed "s/'/'\\\\''/g")'"
  $SSH bash -s <<REMOTE
set -euo pipefail
NAS_PW=$QUOTED_NAS_PASSWORD
cd '$NAS_PROJECT_DIR'
sudo -S -p '' $NAS_DOCKER_COMPOSE -p $NAS_COMPOSE_PROJECT build $NO_CACHE <<< "\$NAS_PW"
sudo -S -p '' $NAS_DOCKER_COMPOSE -p $NAS_COMPOSE_PROJECT up -d <<< "\$NAS_PW"
REMOTE
else
  echo "==> 2/3 Rebuilding and recreating the container (sudo password may be required)"
  $SSH -t "cd '$NAS_PROJECT_DIR' && sudo $NAS_DOCKER_COMPOSE -p $NAS_COMPOSE_PROJECT build $NO_CACHE && sudo $NAS_DOCKER_COMPOSE -p $NAS_COMPOSE_PROJECT up -d"
fi

echo "==> 3/3 Smoke-testing $APP_URL"
# Spring Boot needs a moment after `up -d` before it serves anything.
for path in "/" "/resume"; do
  STATUS=""
  for _ in $(seq 1 30); do
    STATUS="$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$APP_URL$path" || true)"
    if [ "$STATUS" = "200" ]; then
      break
    fi
    sleep 2
  done
  if [ "$STATUS" != "200" ]; then
    echo "FAIL: $APP_URL$path returned HTTP ${STATUS:-no response} (expected 200)." >&2
    echo "      Check the logs on the NAS:" >&2
    echo "        ssh -p $NAS_PORT $NAS_USER@$NAS_HOST \"cd '$NAS_PROJECT_DIR' && sudo $NAS_DOCKER_COMPOSE -p $NAS_COMPOSE_PROJECT logs --tail=100 app\"" >&2
    exit 1
  fi
  echo "OK: $path -> 200"
done

echo "OK: deployed, and /resume served a page, so the app reached the database."
