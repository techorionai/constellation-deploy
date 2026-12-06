# Pager

This page tells how to run the pager service. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Pager service](#pager-service)
  - [Master key and channels](#master-key-and-channels)
  - [Email channels](#email-channels)
  - [Webhook channels](#webhook-channels)
  - [Pool size](#pool-size)
  - [Intake token of Grafana](#intake-token-of-grafana)
  - [Grafana alerting](#grafana-alerting)
  - [Smoke test](#smoke-test)

## Pager service

The pager receives alerts from Grafana and from services, groups them, and tracks the acknowledge and resolve steps. The image is `ghcr.io/techorionai/constellation-pager:0.2.0`. The service has no published port (the callers are in the Compose networks). To reach the API from the host, use a port forward.

- Make the client key with `bash scripts/new-service-client.sh pager events:producer email:sender`. The role `email:sender` lets the pager send email with its own token. Set `PAGER_CLIENT_KEY_FILE` and `PAGER_CLIENT_KEY_ID` in `.env`. Make the clients of the callers with the roles `pager:reporter`, `pager:responder`, `pager:viewer`, or `pager:admin`. Restart identity after you change the clients file.
- Set `PAGER_DB_PASSWORD`, `PAGER_DB_PASSWORD_URLENCODED`, and `PAGER_VALKEY_PASSWORD` in `.env`. Add `pager` to `CONSTELLATION_SERVICES`. The pool limit is 14 connections for the service (see ["Pool size"](#pool-size)). `POSTGRES_MAX_CONNECTIONS` is 350 for 6 services with the limit 50. Raise it when you add a service.
- The secrets store of the pager needs a master key (see ["Master key and channels"](#master-key-and-channels)). The pager does not start without it.
- The pager sends email through the email service and sends webhooks to the receivers of the channels. See ["Email channels"](#email-channels) and "Webhook channels".
- The pager sets the age limit of its audit stream with `AUDIT_STREAM_RETENTION` (see ["Audit stream retention"](audit.md#audit-stream-retention)).

### Master key and channels

The pager keeps the URL and the signing secret of each webhook channel in its secrets store, wrapped with a master key. The key is the Compose file secret `pager_secrets_master_key`. It reads the file `PAGER_SECRETS_MASTER_KEY_FILE`. Set `PAGER_SECRETS_MASTER_KEY_ID` to the ID of the key. `docker compose config` stops with a message if one of them is not set. Make the key and set the mode like the master key of the events service:

```sh
openssl rand -base64 32 > secrets/pager-master-key
sudo chown 65532:65532 secrets/pager-master-key && chmod 0400 secrets/pager-master-key
```

On Docker Desktop, use `chmod 0444` on the file and keep the mode `0700` on the folder `secrets/`. Keep a copy of the file in a safe place. A lost key makes all stored channel URLs and signing secrets unreadable. Never put the key in `.env` or in the repository. The container `pager-import-grafana-source` also mounts the secret, because it has the same environment as the pager.

### Email channels

The pager sends email through the email service at `http://email:8080`. `compose.yaml` sets `PAGER_EMAIL__URL` and `PAGER_EMAIL__ALLOW_INSECURE_HTTP`, as for the other internal clients. The pager does not start without `PAGER_EMAIL__URL` and `PAGER_EMAIL__FROM`. `PAGER_EMAIL__FROM` comes from `PAGER_EMAIL_FROM` in `.env`. The default is `pager@example.com`. The domain `example.com` cannot send real mail, so set your own address.

The Compose files make no sender rule. A sender rule allows a real address, so an email admin makes it. [Step 9 of the install procedure](install.md#step-9-make-the-sender-rules) does it for a new install. Without the rule, each email send fails with `permanent_rejection` and the kind `sender_not_allowed`. Make the rule for the app `pager` and the address `PAGER_EMAIL_FROM`. The pager sends from one address only, so the rule has the kind `address`. Do not use the kind `domain` for the pager. With a `domain` rule, a pager token can send email from all addresses of the domain. The example uses the address `pager@example.com`:

```sh
docker compose run --rm --no-deps -T email sender-rules create --app pager --kind address --value pager@example.com
```

The command prints `created <id>`, or `exists <id>` if the rule exists. Use `--no-deps` so that Compose does not check the dependencies again on a stack that runs. If a command does not end, see ["Troubleshooting: an email CLI command does not end"](email.md#troubleshooting-an-email-cli-command-does-not-end). The second way is the email API with a token that has the scope `email:sender:write`:

```sh
curl -fsS -X POST http://<email host>:8080/v1/sender-rules \
  -H "Authorization: Bearer $EMAIL_ADMIN_TOKEN" -H "Content-Type: application/json" \
  -d '{"app":"pager","kind":"address","value":"pager@example.com"}'
```

The email service has no published port in the default install. For the API call, use a port forward, or run the call from a container in the network `services`. The pager client also needs the role `email:sender` in `secrets/identity-clients.yaml`. Without it, each email send fails with the kind `denied`.

### Webhook channels

A webhook channel sends the alert changes to a receiver URL. The pager checks the URL when an admin makes or changes a channel, and again before each send. `compose.yaml` sets the address policy with these variables. The defaults are safe for production:

| Variable in `.env` | Default | Meaning |
| ------------------ | ------- | ------- |
| `PAGER_WEBHOOKS_ALLOW_PRIVATE_TARGETS` | `false` | `true` lets a channel point to a private address. A channel can then reach the services on the network. Use it for a local install only. |
| `PAGER_WEBHOOKS_ALLOW_INSECURE_HTTP` | `false` | `true` lets a channel have an `http` URL. Use it for a local install and for tests only. |
| `PAGER_WEBHOOKS_ALLOWED_CIDRS` | empty | CIDR list of private prefixes that channels can reach. A metadata address is never allowed. Do not include the subnets of the Compose networks, for example `172.16.0.0/12` or `192.168.0.0/16`. Use the smallest prefix, for example a /32 of the receiver. A broad range lets a `pager:admin` token send blind requests to `postgres`, `valkey`, `identity`, `email`, and the other services. |
| `PAGER_WEBHOOKS_TIMEOUT` | `10s` | The time limit of one send. From 1 s to 60 s. |

No setting allows a metadata address. Keep the defaults in production. The webhook URL of Slack, Teams, and Discord has a token in its path. The pager keeps it in the secrets store, and no response and no log has it.

To set up the channels, use a token that has the scopes `pager:channel:write` and `pager:channel:read` (the role `pager:admin`). Make the client with `bash scripts/new-service-client.sh <name> pager:admin`. The audience of the token is `pager`. The example makes a channel for each kind:

```sh
# Email channel
curl -fsS -X POST http://<pager host>:8080/v1/notification-channels -H "Authorization: Bearer $PAGER_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"name":"oncall-email","kind":"email","addresses":["oncall@example.com"],"minSeverity":"warning"}'
# Slack channel
curl -fsS -X POST http://<pager host>:8080/v1/notification-channels -H "Authorization: Bearer $PAGER_ADMIN_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"name":"oncall-slack","kind":"webhook","format":"slack","url":"https://hooks.slack.com/services/<token>"}'
```

The create of a `generic` channel gives the signing secret one time. Keep it in the receiver at once. Then call `POST /v1/notification-channels/{id}/test` to send a test notification. The result is in the log of the channel (`GET /v1/notification-channels/{id}/notifications`). A channel can be a different kind of receiver, so read [`docs/outputs.md`](https://github.com/techorionai/constellation-pager/blob/v0.2.0/docs/outputs.md) of `constellation-pager` at the tag `v0.2.0` for the formats and the results.

### Pool size

`PAGER_DATABASE__MAX_CONNS` is 14. The value is 10 (the image default) plus 4 (the default of `PAGER_WORKER__CONCURRENCY`). The pager needs 10 plus the concurrency or more. A change of `PAGER_WORKER__CONCURRENCY` needs a change of this value in `compose.yaml`. If the pool is too small, the pager can stop. 14 is less than `SERVICE_DB_CONNECTION_LIMIT` (50), so `POSTGRES_MAX_CONNECTIONS` does not change. The other new settings (`PAGER_EMAIL__FROM_NAME`, `PAGER_EMAIL__TIMEOUT`, `PAGER_WORKER__MAX_AGE`, and `PAGER_RETENTION__TEST_NOTIFICATIONS__PERIOD`) use the image defaults.

### Intake token of Grafana

Grafana sends its alerts to `http://pager:8080/v1/intake/grafana` with a static intake token. The token is the Compose file secret `pager_grafana_token`. `PAGER_GRAFANA_TOKEN_FILE` in `.env` gives the path of the file. Do not put the token in `.env` or in `environment`. A value in `environment` shows in `docker inspect`.

1. Make the file as the install steps say. The token has the form `pgi_` and 43 characters of `A-Z`, `a-z`, `0-9`, `-`, and `_`.
2. Set the owner and the mode of the file. 2 users read it: the pager user (UID 65532) and the Grafana user (UID 472, GID 0). On Linux, run `sudo chown 65532:0 secrets/pager-grafana-token` and `chmod 0440 secrets/pager-grafana-token`. On Docker Desktop, run `chmod 0444` on the file and `chmod 0700` on the folder `secrets/`. The mode `0400` with the owner `65532:65532` that the key files use stops Grafana from reading the file.
3. The one-shot container `pager-import-grafana-source` runs the `alert-sources import` command of the pager with the file. It makes the alert source `grafana` in the pager database, or it changes its token. The command is idempotent. The command loads the full config of the pager before it connects to the database. Thus the job has the same environment as the pager (the YAML anchor `pager-environment`) and the secret `pager_client_key`. The job does not call identity, events, or Valkey. The pager and Grafana start after it exits with 0.
4. The entrypoint of Grafana reads the file into the variable `PAGER_GRAFANA_TOKEN`. It deletes one LF or CRLF at the end. It checks the form of the token. A missing file, an empty file, or a token of the wrong form stops the start. The message names the file and does not show the value.

If Grafana does not start, read `docker compose logs pager-import-grafana-source` and `docker compose logs grafana`. A failed import (a wrong token file, a database error) stops Grafana. Grafana depends on the import so that its first alert does not get 401.

To rotate the token:

1. Write the new token to the file `PAGER_GRAFANA_TOKEN_FILE`.
2. Run `docker compose up -d --force-recreate pager-import-grafana-source grafana`. A new file content does not change the Compose config of `grafana`, so `docker compose up -d` alone does not recreate Grafana, and Grafana keeps the old token. The import command has no grace period, so the old token stops at once. Grafana requests can get 401 in the short time between the import and the start of Grafana. Grafana repeats a failed request.

### Grafana alerting

The file `config/grafana/provisioning/alerting/pager.yaml` has the contact point `pager` (a webhook with the Bearer token and `maxAlerts` 100) and the root notification policy. The policy sends all alerts to the contact point `pager`. It groups by `grafana_folder` and `alertname`. It uses `group_wait` 30s, `group_interval` 5m, and `repeat_interval` 4h. Set the label `severity` to `critical`, `warning`, or `info` on an alert rule. A rule with no label gets the default severity of the alert source (`critical`).

The provisioned root policy replaces a root policy that a user made in the Grafana UI. Before you upgrade, copy a custom policy into a provisioning file.

### Smoke test

The smoke test makes the clients `smoke_pager_reporter` (role `pager:reporter`) and `smoke_pager_responder` (role `pager:responder`). It posts a firing alert to the Alertmanager of Grafana and waits until the alert is in the pager. Then it checks the service intake, the acknowledge and resolve steps with their audit entries, the event types, the refusal of a wrong intake token, the network isolation of Grafana, and the logs (checks 021-S1 to 021-S10).

The smoke test also makes the client `smoke_pager_admin` (role `pager:admin`). It makes the sender rule of the app `pager` with the client `smoke_email_admin`. Then it makes an email channel, a `generic` webhook channel, and a Slack webhook channel. The receiver is the container `webhook-receiver` on the network `pager-webhooks`, with one path for each channel. `tests/smoke.env` allows private targets and `http` for the pager. A critical alert gives one email in Mailpit and one signed request on the receiver. The test checks the HMAC, the notification log, the resolve, the channel test, the network, the logs, and the refusal of a URL with user info (checks 022-S1 to 022-S9).
