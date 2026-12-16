# Docker Compose

Every chart in [`charts/`](../charts) has a Docker Compose equivalent here, so
the same applications can run on a single Docker host without Kubernetes.

Each directory contains:

| File | Purpose |
| ---- | ------- |
| `compose.yaml` | Services, volumes and networks. The header comment explains usage, first-run steps and which Kubernetes-only features were left out. |
| `.env.example` | Every setting, grouped into commented sections, with the chart default (or the image default when the chart sets none). |
| `config/`, `examples/`, … | Config files that the chart renders from ConfigMaps or Secrets, bind-mounted into the containers. |

## Quick start

```bash
cd docker-compose/<chart>
cp .env.example .env     # set the required values, adjust the rest
docker compose up -d
docker compose logs -f
```

Requires Docker Engine with the Compose v2 plugin (2.24 or newer for the
optional `extra.env` files).

## Available stacks

| Stack | Services | Required in `.env` | Default access |
| ----- | -------- | ------------------ | -------------- |
| [example-app](./example-app) | nginx | – | http://localhost:80 |
| [mc-router](./mc-router) | mc-router | – (run `docker network create mc-router` first) | 25565/tcp, API on 127.0.0.1:8080 |
| [minecraft](./minecraft) | minecraft, mc-backup (profile `backup`) | `EULA=TRUE` | 25565/tcp |
| [minecraft-bedrock](./minecraft-bedrock) | minecraft-bedrock, restore (profile `restore`) | `EULA=TRUE` | 19132/udp |
| [minecraft-proxy](./minecraft-proxy) | BungeeCord / Waterfall / Velocity | – | 25565/tcp |
| [openrepo](./openrepo) | django, worker, nginx, postgresql, redis, beat, superuser (profiles) | `OPENREPO_SECRET_KEY`, `POSTGRES_PASSWORD` | http://localhost:8080 |
| [openrepo-sync](./openrepo-sync) | scheduler (profile `schedule`) or one-shot run | `OPENREPO_API_KEY` | – |
| [rcon-web-admin](./rcon-web-admin) | rcon-web-admin | `RWA_PASSWORD` | http://localhost:80 (websocket 4327) |
| [tor-obfs4-bridge](./tor-obfs4-bridge) | tor-obfs4-bridge | `EMAIL` | 2123/tcp, 2133/tcp |
| [wg-easy](./wg-easy) | wg-easy | `INIT_USERNAME`, `INIT_PASSWORD` | 51820/udp, UI http://localhost:51821 |
| [wireguard](./wireguard) | server (profile `server`) or client (profile `client`) | – | 51820/udp |
| [wordpress](./wordpress) | wordpress, init jobs, mariadb, redis / valkey / memcached, exporters (profiles) | `MARIADB_PASSWORD`, plus a MariaDB root password option | http://localhost:8080 |

Generate secrets with `openssl rand -hex 32`.

## Conventions

- **Settings:** values with a real default use `${VAR:-default}`. Optional
  settings whose empty value would change behaviour are passed by bare name, so
  they are only set when defined, and are commented out in `.env.example`.
  Required secrets use `${VAR:?message}`, so Compose stops with a clear error
  when they are missing.
- **Coverage:** `.env.example` covers every chart value that has a Compose
  equivalent plus the environment variables the upstream image supports.
  Kubernetes-only keys are listed at the end under *Not applicable in Compose*.
- **Extra variables:** stacks that support it read an optional `extra.env`
  (the chart's `extraEnv`). It is git-ignored, like `.env`; where a template
  exists it is named `extra.env.example`.
- **Profiles:** optional components (backups, caches, one-shot jobs, client or
  server mode) are Compose profiles, selected with `--profile <name>` or
  `COMPOSE_PROFILES` in `.env`. Keep the `COMPOSE_PROFILES` line from
  `.env.example` for openrepo, openrepo-sync, wireguard and wordpress.
- **Persistence:** PersistentVolumeClaims become named volumes. Remove them
  with `docker compose down -v`.
- **Security:** chart security contexts are mirrored where Docker allows it
  (`cap_drop`, `no-new-privileges`, read-only root filesystem, non-root user).
- **Health checks:** Kubernetes probes become `healthcheck`, with the chart's
  probe timings, when the image ships the needed tool.

## Connecting stacks

Stacks talk to each other over shared Docker networks:

| From | To | How |
| ---- | -- | --- |
| mc-router | minecraft and other backends | external `mc-router` network plus `mc-router.host` / `mc-router.port` labels on the backends, or static `MAPPING` |
| minecraft-proxy | minecraft | `COMPOSE_FILE=compose.yaml:compose.backend.yaml` joins `minecraft_default` |
| rcon-web-admin | minecraft RCON | `COMPOSE_FILE=compose.yaml:compose.minecraft.yaml` joins `minecraft_default`; set `ENABLE_RCON=true` in minecraft |
| openrepo-sync | openrepo | the `openrepo` network created by the openrepo stack |

## Not included

Kubernetes-only features have no Compose equivalent and are left out: Ingress,
HTTPRoute, HorizontalPodAutoscaler, PodDisruptionBudget, ServiceAccount and
RBAC, ServiceMonitor, Grafana dashboards, node scheduling (nodeSelector,
tolerations, affinity) and helm tests. Each `compose.yaml` header lists what
was skipped for that chart.

## Validating

```bash
cd docker-compose/<chart>
cp .env.example .env     # fill in required values
docker compose config -q
docker compose --profile <name> config -q   # for each optional profile
```
