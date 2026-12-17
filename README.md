# miticapua

Spring Boot app (`pua`) — Java 17, Gradle, Postgres, Thymeleaf.

## Local development

Postgres for local runs:

```bash
docker compose -f docker-compose.dev.yml up -d
```

Then run the app with `DB_HOST=localhost DB_PORT=5432 DB_NAME=pua DB_USER=root
DB_PASSWORD=root` (see `src/main/resources/application.properties` — all five
are required, none has a default).

To run the full production-shaped stack locally instead, copy `.env.example`
to `.env`, leave `PGDATA_HOST_PATH` unset so it uses `./pgdata`, and
`docker compose up -d --build`.

## Deployment — Synology NAS / Container Manager

Jenkins is gone; `docker-compose.yml` + `scripts/deploy-nas.sh` replace it.
The jar is built inside the image (multi-stage `Dockerfile`), so the NAS builds
straight from a source checkout — nothing has to be compiled first.

**Current state on the NAS:**

| | |
|---|---|
| Container Manager project | `pua`, at `/volume1/docker/miticapua` |
| Containers | `pua-app-1` (8002→8080), `pua-postgres-1` (8009→5432) |
| Postgres data | bind mount `/volume1/docker/postgres-pua` → `/var/lib/postgresql/data` |

The app reaches Postgres at `postgres:5432` on the compose network, **not** at a
LAN IP. The old Jenkins deploy hardcoded `DB_HOST=192.168.0.220`, which is
exactly what took the app down when the network moved to `192.168.1.x`; on the
project network that cannot happen again.

The Postgres data has never been dumped or migrated. It lives in a bind mount
on the NAS filesystem, so it is independent of container lifecycle — containers
can be recreated, or removed entirely, without touching it. (It predates this
setup: the `postgres:16.1-alpine` service here simply adopted the data
directory the previously-standalone `postgres-pua` container was using.)

### Deploying

```bash
scripts/deploy-nas.sh          # or --no-cache
```

It syncs the working tree over SSH, rebuilds the image, recreates changed
containers and smoke-tests `/` and `/resume` (which queries Postgres, so a
green run proves the app reached the database).

**The compose project name matters.** Container Manager's project is named
`pua`, while the directory is `/volume1/docker/miticapua` — and compose
defaults the project name to the directory's basename. Left at that default,
the CLI would build a second `miticapua` project alongside CM's `pua`:
duplicate containers, a port clash on 8002/8009, and containers the GUI does
not track. Both `COMPOSE_PROJECT_NAME` in `.env` and the script's explicit `-p`
pin it to `pua`. If you rename the project in Container Manager, change both
(or set `NAS_COMPOSE_PROJECT` when running the script).

### Setting it up from scratch

1. Container Manager → Project → Create, name **`pua`**, path
   `/volume1/docker/miticapua`, "Use existing docker-compose.yml". Creating it
   in the GUI (rather than only via the CLI) is what makes it appear and be
   manageable there.
2. Create `/volume1/docker/miticapua/.env` from `.env.example`.
   `scripts/deploy-nas.sh` never overwrites it.
3. Run `scripts/deploy-nas.sh`.

### Operating notes

On the NAS, `docker` is not on the default `PATH` — use
`/volume1/@appstore/ContainerManager/usr/bin/docker` (and `…/docker-compose`).
Every call needs `sudo`: Container Manager owns `docker.sock` as `root:root`.

Back up the database (Hibernate runs with `ddl-auto=update` against it, so a
dump before any schema-affecting change is cheap insurance):

```bash
sudo docker exec pua-postgres-1 pg_dump -U root -d pua | gzip > pua-backup.sql.gz
```

Note `/tmp` on the NAS is tmpfs (RAM-backed) — write backups to `/volume1/…`,
not `/tmp`, or they vanish on reboot.

## Backweb

Set `BACKWEB_PASSWORD` in the Compose host’s `.env` and recreate the app. Open `/backweb` over HTTPS. An empty password disables login.
