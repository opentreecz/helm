# wg-easy

Helm chart for [wg-easy](https://github.com/wg-easy/wg-easy) — a WireGuard VPN server with an integrated web UI.

Uses the official `ghcr.io/wg-easy/wg-easy` image. Supports Init Mode for unattended setup and almost any wg-easy environment variable.

> **Attribution:** chart originally authored by [slydlake](https://github.com/slydlake/helm-charts). Rebased and maintained in this repository.

## Prerequisites

- Kubernetes 1.24+
- Helm 3.8+
- `NET_ADMIN` capability available on the node (required by WireGuard)
- UDP port reachable from the internet (default 51820)

## Installing

```bash
helm repo add opentree https://opentreecz.github.io/helm
helm repo update

helm install my-wg opentree/wg-easy \
  --set config.init.host=vpn.example.org \
  --namespace wg-easy \
  --create-namespace
```

## Upgrading

```bash
helm upgrade my-wg opentree/wg-easy --namespace wg-easy
```

## Uninstalling

```bash
helm uninstall my-wg --namespace wg-easy
```

## Configuration

See [`values.yaml`](./values.yaml) for the full list of parameters.

| Key | Type | Default | Description |
| --- | ---- | ------- | ----------- |
| `image.registry` | string | `ghcr.io` | Image registry |
| `image.repository` | string | `wg-easy/wg-easy` | Image repository |
| `image.tag` | string | pinned digest (falls back to appVersion when empty) | Image tag |
| `image.pullPolicy` | string | `IfNotPresent` | Pull policy |
| `config.init.enabled` | bool | `true` | Enable unattended setup |
| `config.init.host` | string | `vpn.example.com` | Host clients connect to |
| `config.init.existingSecret` | string | `""` | Existing secret with `username`/`password` keys |
| `config.init.dns` | string | `1.1.1.1,8.8.8.8` | DNS for WireGuard clients |
| `config.init.ipv4_cidr` | string | `10.8.0.0/24` | IPv4 CIDR for WireGuard |
| `storage.existingClaim` | string | `""` | Use an existing PVC instead of creating one |
| `storage.storageClass` | string | `""` | StorageClass for the created PVC |
| `storage.size` | string | `100Mi` | PVC size |
| `updateStrategy.type` | string | `RollingUpdate` | StatefulSet update strategy (`RollingUpdate` or `OnDelete`) |
| `serviceAccount.create` | bool | `true` | Create a ServiceAccount |

## Testing

```bash
helm lint charts/wg-easy
helm template my-wg charts/wg-easy
helm plugin install https://github.com/helm-unittest/helm-unittest --version v1.1.1
helm unittest charts/wg-easy
```

## Docker Compose

To run this application without Kubernetes, use the Compose stack in
[`docker-compose/wg-easy`](https://github.com/opentreecz/helm/tree/main/docker-compose/wg-easy). It uses the same images and defaults, and
its `.env.example` lists every value of this chart that has a Compose equivalent.

```bash
cd docker-compose/wg-easy
cp .env.example .env
docker compose up -d
```

Set `INIT_USERNAME` and `INIT_PASSWORD` in `.env`.

See [docker-compose/README.md](https://github.com/opentreecz/helm/blob/main/docker-compose/README.md) for details.

## Sources

- Docker image: [wg-easy/wg-easy](https://github.com/wg-easy/wg-easy)
- Original chart: [slydlake/helm-charts](https://github.com/slydlake/helm-charts/tree/main/charts/wg-easy)
- Helm chart: [opentreecz/helm](https://github.com/opentreecz/helm)
