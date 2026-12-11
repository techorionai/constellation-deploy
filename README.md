# constellation-deploy

Deployment files of the Constellation platform.

## Install

[`docs/install.md`](docs/install.md) is the one install procedure. It starts at step 0 with the clone of this repository and the check-out of a release tag. Each step has a check line that starts with `You should see:`, and the page has a troubleshooting table. The procedure runs the whole platform on one computer with Docker for a test or a demo. A box in step 3 gives the changes for a host with a real SMTP server and a public name. See [How customers reach you](docs/customers.md) for the channels that customers use, and the [Docker Compose docs](docs/compose.md) for all pages.

## Services

`compose.yaml` and its override files run these services. The memory and disk values are for an empty install after all services were `healthy`. They come from `docker stats --no-stream` (memory) and from `docker images` and the size of each volume (disk). They are rounded up. The date is 2026-12-07 and the release is `v0.21.1`. Values change with each release.

| Service | What it does | Needed by the help desk | Memory | Disk |
| ------- | ------------ | ----------------------- | ------ | ---- |
| `postgres` | PostgreSQL. One database for each platform service. | Yes | 216 MiB | Image 304 MB, volume 123 MiB |
| `valkey` | Valkey. Cache, rate limits, and event streams. | Yes | 17 MiB | Image 44 MB, volume 1 MiB |
| `provision-postgres` | One-shot job. Makes one database and role for each service. | Yes | None, it exits | Image of `postgres` |
| `provision-valkey` | One-shot job. Makes one Valkey ACL user for each service. | Yes | None, it exits | Image of `valkey` |
| `otel-collector` | OpenTelemetry Collector. Receives the telemetry of the services. | No | 74 MiB | Image 410 MB |
| `prometheus` | Stores metrics. | No | 38 MiB | Image 272 MB, volume 1 MiB |
| `loki` | Stores logs. | No | 71 MiB | Image 166 MB, volume 1 MiB |
| `tempo` | Stores traces. | No | 265 MiB | Image 134 MB, volume 14 MiB |
| `grafana` | Shows logs, traces, and metrics. Sends alerts to the pager. | No | 546 MiB | Image 1.5 GB, volume 556 MiB |
| `identity` | The identity provider. Logs in users and issues tokens. | Yes | 53 MiB | Image 46 MB |
| `events` | The events service. Event streams and webhooks. | Yes | 62 MiB | Image 47 MB |
| `audit` | The audit service. Keeps the audit log. | No | 45 MiB | Image 40 MB |
| `helpdesk` | The help desk. Tickets, customers, the UI, and the web form. | It is the help desk | 48 MiB | Image 46 MB |
| `email` | The email service. Sends and receives email for the platform. | Yes | 57 MiB | Image 54 MB |
| `pager` | The pager. Sends alerts by email and webhook. | No | 34 MiB | Image 43 MB |
| `pager-import-grafana-source` | One-shot job. Adds the pager as a data source in Grafana. | No | None, it exits | Image of `pager` |
| `backup` | Scheduled, encrypted backup of the databases. | No | 28 MiB | Image 336 MB, volume 1 MiB |
| `backup-restore` | Restore job. It is in `compose.backup-restore.yaml` and runs on demand. | No | None until you run it. It runs on demand, so no value exists. | Image of `backup` |
| `mailpit` | SMTP test server. It starts with the profile `mailpit`. | No | 29 MiB | Image 37 MB |

The total of the memory column is about 1.6 GiB. The images use about 3.5 GB, and the volumes use about 0.7 GiB. No container has a resource limit. The help desk docs are in the [`docs/` folder of `constellation-helpdesk`](https://github.com/techorionai/constellation-helpdesk/tree/v0.20.0/docs) at the tag of the pinned image.

## Documentation

The [Docker Compose docs](docs/compose.md) have one page for each topic. Each page has a contents list at the top.

- [Install the platform](docs/install.md)
- [Dev environment](docs/dev.md)
- [How customers reach you](docs/customers.md)
- [Configuration, ports, and networks](docs/configuration.md)
- [Identity and users](docs/identity.md)
- [Events](docs/events.md)
- [Audit](docs/audit.md)
- [Helpdesk](docs/helpdesk.md)
- [Email](docs/email.md)
- [Pager](docs/pager.md)
- [Service clients and provisioning](docs/clients.md)
- [Operations](docs/operations.md)
- [Upgrades](docs/upgrades.md)
- [Tests of the Compose files](docs/tests.md)

## Tests

```sh
bash scripts/check-compose.sh      # Static checks
bash tests/new-service-client-cases.sh  # Tests of the client key script
bash tests/new-public-client-cases.sh   # Tests of the public client script
bash tests/check-compose-cases.sh  # Negative cases of the static checks
bash tests/dev-cases.sh            # Unit cases of the dev environment script (needs Docker, no stack starts)
bash tests/dev-env-test.sh         # Live containers of the dev environment (needs Docker). Up to about 30 minutes on a slow host.
bash scripts/smoke-test.sh         # Live containers (needs Docker). Up to about 30 minutes on a slow host. SMOKE_UP_TIMEOUT changes the limit of I1.
```

Lint: `yamllint --strict .`, `shellcheck` on each `*.sh` file, and `actionlint`.

CI calls the Compose workflow of [`techorionai/constellation-ci`](https://github.com/techorionai/constellation-ci).
