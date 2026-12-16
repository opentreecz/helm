# rcon-web-admin

Helm chart for [rcon-web-admin](https://github.com/rcon-web-admin/rcon-web-admin) — a web-based admin panel for game servers that support the RCON protocol (Minecraft, etc.).

Uses the official `itzg/rcon` image.

> **Attribution:** chart originally from [itzg/minecraft-server-charts](https://github.com/itzg/minecraft-server-charts). Maintained in this repository.

## Prerequisites

- Kubernetes 1.24+
- Helm 3.8+
- A game server with RCON enabled (e.g. the `minecraft` chart in this repo)

## Installing

```bash
helm repo add opentree https://opentreecz.github.io/helm
helm repo update

helm install my-rcon opentree/rcon-web-admin \
  --set rconWeb.password=changeme \
  --namespace rcon-web-admin \
  --create-namespace
```

## Upgrading

```bash
helm upgrade my-rcon opentree/rcon-web-admin --namespace rcon-web-admin
```

## Uninstalling

```bash
helm uninstall my-rcon --namespace rcon-web-admin
```

## Configuration

See [`values.yaml`](./values.yaml) for the full parameter list.

| Key | Type | Default | Description |
| --- | ---- | ------- | ----------- |
| `image.repository` | string | `docker.io/itzg/rcon` | Image repository |
| `image.tag` | string | `""` (appVersion) | Image tag |
| `rconWeb.password` | string | `""` | rcon-web-admin admin password |
| `rconWeb.rconHost` | string | `127.0.0.1` | RCON server hostname |
| `rconWeb.rconPort` | int | `25575` | RCON port |
| `service.type` | string | `ClusterIP` | HTTP service type |
| `ingress.enabled` | bool | `false` | Enable Ingress |
| `persistence.enabled` | bool | `false` | Persist the rcon-web-admin database |
| `persistence.accessModes` | string or list | `ReadWriteOnce` | PVC access mode(s) |
| `persistence.existingClaim` | string | `""` | Use an existing PVC instead of creating one |

## Testing

```bash
helm lint charts/rcon-web-admin
helm template my-rcon charts/rcon-web-admin
helm plugin install https://github.com/helm-unittest/helm-unittest --version v1.1.1
helm unittest charts/rcon-web-admin
```

## Docker Compose

To run this application without Kubernetes, use the Compose stack in
[`docker-compose/rcon-web-admin`](https://github.com/opentreecz/helm/tree/main/docker-compose/rcon-web-admin). It uses the same images and defaults, and
its `.env.example` lists every value of this chart that has a Compose equivalent.

```bash
cd docker-compose/rcon-web-admin
cp .env.example .env
docker compose up -d
```

Set `RWA_PASSWORD` in `.env`. Add `compose.minecraft.yaml` to reach the minecraft stack's RCON.

See [docker-compose/README.md](https://github.com/opentreecz/helm/blob/main/docker-compose/README.md) for details.

## Sources

- Docker image: [itzg/rcon](https://hub.docker.com/r/itzg/rcon)
- Original chart: [itzg/minecraft-server-charts](https://github.com/itzg/minecraft-server-charts)
- Helm chart: [opentreecz/helm](https://github.com/opentreecz/helm)
