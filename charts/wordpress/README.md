# wordpress

Helm chart for [WordPress](https://wordpress.org/) using the official `docker.io/wordpress` image.

Provides automation for WordPress installation, admin user creation, plugin installation, and Prometheus metrics via Apache exporter and the [SlyMetrics plugin](https://github.com/slydlake/slymetrics).

Optional subchart dependencies: **MariaDB** (enabled by default), **Redis**, **Valkey**, **Memcached** (disabled by default) — fetched from OCI registry on `helm dependency update`.

> **Attribution:** chart originally authored by [slydlake](https://github.com/slydlake/helm-charts). Rebased and maintained in this repository.

## Prerequisites

- Kubernetes 1.24+
- Helm 3.8+
- Internet access from CI for OCI subchart dependencies (`registry-1.docker.io`)

## Fetching subchart dependencies

Before installing or packaging with subcharts enabled, run:

```bash
helm dependency update charts/wordpress
```

## Installing

```bash
helm repo add opentree https://opentreecz.github.io/helm
helm repo update

helm install my-wp opentree/wordpress \
  --set wordpress.url=https://myblog.example.org \
  --set wordpress.init.enabled=true \
  --set wordpress.init.username=admin \
  --set wordpress.init.email=admin@example.org \
  --set wordpress.init.password=changeme \
  --set mariadb.auth.database=wordpress \
  --set mariadb.auth.username=wordpress \
  --set mariadb.auth.password=changeme \
  --namespace wordpress \
  --create-namespace
```

## Upgrading

```bash
helm upgrade my-wp opentree/wordpress --namespace wordpress
```

## Uninstalling

```bash
helm uninstall my-wp --namespace wordpress
```

## Required value

`wordpress.url` is required by the values schema (minLength=1). The chart will refuse to install without it.

## Configuration

See [`values.yaml`](./values.yaml) for the full annotated parameter list.

| Key | Type | Default | Description |
| --- | ---- | ------- | ----------- |
| `image.repository` | string | `wordpress` | Image repository |
| `image.tag` | string | `6.9.4-php8.3-apache` | Image tag (falls back to appVersion when empty) |
| `wordpress.url` | string | `""` | **Required.** WordPress URL (WP_HOME / WP_SITEURL) |
| `wordpress.init.enabled` | bool | `false` | Run the WP-CLI init container to install/configure WordPress |
| `wordpress.init.username` | string | `""` | Admin username |
| `wordpress.init.password` | string | `""` | Admin password |
| `wordpress.init.email` | string | `""` | Admin email |
| `mariadb.enabled` | bool | `true` | Deploy MariaDB subchart |
| `redis.enabled` | bool | `false` | Deploy Redis subchart |
| `valkey.enabled` | bool | `false` | Deploy Valkey subchart |
| `memcached.enabled` | bool | `false` | Deploy Memcached subchart |
| `storage.existingClaim` | string | `""` | Use an existing PVC instead of creating one |
| `storage.size` | string | `1Gi` | Size of the chart-created PVC |
| `service.type` | string | `NodePort` | Service type |
| `ingress.enabled` | bool | `false` | Enable Ingress |

## Testing

```bash
helm dependency update charts/wordpress   # fetch OCI subcharts
helm lint charts/wordpress --set wordpress.url=https://example.org
helm template my-wp charts/wordpress --set wordpress.url=https://example.org
helm plugin install https://github.com/helm-unittest/helm-unittest --version v1.1.1
helm unittest charts/wordpress
```

## Docker Compose

To run this application without Kubernetes, use the Compose stack in
[`docker-compose/wordpress`](https://github.com/opentreecz/helm/tree/main/docker-compose/wordpress). It uses the same images and defaults, and
its `.env.example` lists every value of this chart that has a Compose equivalent.

```bash
cd docker-compose/wordpress
cp .env.example .env
docker compose up -d
```

Set `MARIADB_PASSWORD` and a MariaDB root password option in `.env`. MariaDB, the caches (Redis, Valkey, Memcached) and the metrics exporters are profiles enabled through `COMPOSE_PROFILES`.

See [docker-compose/README.md](https://github.com/opentreecz/helm/blob/main/docker-compose/README.md) for details.

## Sources

- Docker image: [docker-library/wordpress](https://github.com/docker-library/wordpress)
- Original chart: [slydlake/helm-charts](https://github.com/slydlake/helm-charts/tree/main/charts/wordpress)
- SlyMetrics plugin: [slydlake/slymetrics](https://github.com/slydlake/slymetrics)
- Helm chart: [opentreecz/helm](https://github.com/opentreecz/helm)
