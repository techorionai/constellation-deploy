# Docker Compose base

`compose.yaml` runs the base of the platform on one host: PostgreSQL, Valkey, and the Grafana LGTM stack (OpenTelemetry Collector, Prometheus, Loki, Tempo, and Grafana). Each part is a separate container. It also runs the platform services identity, events, audit, helpdesk, email, and pager. The profile `mailpit` adds an SMTP test server. Grafana sends its alerts to the pager.

## Requirements

- Docker Engine with Docker Compose 2.38 or later.
- `openssl` to make passwords, the master key of identity, and the client keys of services.
- `jq` for the smoke test of the webhooks.

## Install

1. Copy the example file: `cp .env.example .env`.
2. Protect the file: `chmod 600 .env`.
3. Replace each `change-me` value in `.env` with a new password. To make a password, run `openssl rand -base64 32`. The containers reject the placeholder `change-me` and each password with fewer than 12 characters, and they do not start. This includes `GRAFANA_SECRET_KEY`. Set `IDENTITY_DB_PASSWORD_URLENCODED` to the URL-encoded form of `IDENTITY_DB_PASSWORD`. A password from `openssl rand -base64 32` can have the characters `+`, `/`, and `=`, so encode it. Set `BACKUP_AGE_RECIPIENT` to the public key of an age key pair (see "Backup and restore"). The service `backup` does not start with the value `change-me`.
4. Make the master key of identity (see "Identity"). Make the master key of the events service (see "Events service"), the master key of the email service (see "Email service"), and the master key of the pager (see "Pager service") too. The events service does not start without its master key:

   ```sh
   install -d -m 0700 secrets
   chmod 0700 secrets
   openssl rand -base64 32 > secrets/identity-master-key
   openssl rand -base64 32 > secrets/events-master-key
   openssl rand -base64 32 > secrets/email-master-key
   openssl rand -base64 32 > secrets/pager-master-key
   ```

   Then set the owner and the mode of the files (see "Master key", "Events service", "Email service", and "Pager service").

5. Make the client keys of the events, audit, helpdesk, email, and pager services, the public client of the helpdesk UI, and the clients file of identity (see "Service clients" and "Public clients"). Run this step before `docker compose up -d`. Without the clients file, identity does not start, and Docker makes no directory at the missing path.

   ```sh
   bash scripts/new-service-client.sh events
   bash scripts/new-service-client.sh audit
   bash scripts/new-service-client.sh helpdesk events:producer email:sender email:inbound_reader
   bash scripts/new-service-client.sh email events:producer
   bash scripts/new-service-client.sh pager events:producer email:sender
   bash scripts/new-public-client.sh helpdesk-ui helpdesk "$(sed -n 's/^HELPDESK_PUBLIC_BASE_URL=//p' .env | tr -d "\"'\r")"
   ```

   The last command reads `HELPDESK_PUBLIC_BASE_URL` from `.env`. Set it in `.env` first. The command removes quotes and CR characters from the value. The script refuses a value that is not a correct base URL. The default value `http://localhost:8081` is for local use only. For a public install, set the real `https://` URL first, because the script cannot change an entry later.

   Then set the owner of the key as the script prints (`sudo chown 65532:65532 secrets/events-client-key.pem secrets/audit-client-key.pem secrets/helpdesk-client-key.pem secrets/email-client-key.pem secrets/pager-client-key.pem secrets/pager-master-key`). Set the owner of `secrets/events-master-key` the same way and use `chmod 0400` on it. On Docker Desktop, use the fallback in "Service clients".

   Make the intake token of Grafana for the pager (see "Pager service"):

   ```sh
   printf 'pgi_%s' "$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\r\n')" > secrets/pager-grafana-token
   # On Linux: sudo chown 65532:0 secrets/pager-grafana-token && chmod 0440 secrets/pager-grafana-token
   # On Docker Desktop: chmod 0444 secrets/pager-grafana-token and chmod 0700 secrets
   ```

   Also set `EMAIL_SMTP_HOST` in `.env` to the host of your SMTP server, or select the SES provider (see "Select the email provider"). The value `change-me` makes each send fail (see "Email service"). For a local test, use Mailpit (see "Mailpit").

6. Start the base: `docker compose up -d`.
7. Examine the states: `docker compose ps`. At the first start, Grafana can need up to 15 minutes to be `healthy`. The services `postgres`, `valkey`, `prometheus`, `grafana`, `identity`, `events`, `audit`, `helpdesk`, `email`, `pager`, and `backup` show `healthy`. With the profile `mailpit`, the service `mailpit` also shows `healthy`. The collector, Loki, and Tempo show `running`, because their images have no shell for a health check. The services `provision-postgres`, `provision-valkey`, and `pager-import-grafana-source` show `exited (0)`.
8. Open Grafana at `http://127.0.0.1:3000`. Log in with `GRAFANA_ADMIN_USER` and `GRAFANA_ADMIN_PASSWORD`.

Use `docker compose up -d` and not `docker compose up -d --wait` for the base. Compose 5 returns an error for `--wait` when a one-shot service exits and no other service depends on it. A service block that depends on both provisioning services (see "Add a service") works with `--wait`.

## Configuration

All settings are in `.env`. Compose reads `.env` in the project folder. The variable `CONSTELLATION_ENV_FILE` gives the same path to the two provisioning services. Keep it as `.env`.

| Variable | Default | Use |
| -------- | ------- | --- |
| `CONSTELLATION_SERVICES` | empty | Names of the platform services. Comma-separated. |
| `VALKEY_SCRIPTING_SERVICES` | empty | Names of the services that can run `EVAL` and `EVALSHA` on their own Valkey keys. Each name must be in `CONSTELLATION_SERVICES`. The email service needs it. See "Email service". |
| `EVENT_STREAM_CONSUMERS` | `events:*,pager:events,helpdesk:email` | The services that consume event streams. Each item is `<svc>:<app>`. A comma separates the items. `<app>` can be `*`. See "Event stream ACL". |
| `EVENT_STREAM_READERS` | `helpdesk:identity,email:identity,pager:identity` | The services that read an event stream with `XRANGE` and `XINFO STREAM` only. Each item is `<svc>:<app>`. See "Event stream ACL". |
| `POSTGRES_USER`, `POSTGRES_PASSWORD` | `postgres`, none | PostgreSQL admin. |
| `POSTGRES_MAX_CONNECTIONS` | `350` | `max_connections` of PostgreSQL. |
| `VALKEY_ADMIN_PASSWORD` | none | Password of the Valkey `default` (admin) user. |
| `VALKEY_MAXMEMORY` | `256mb` | Memory limit of Valkey. See "Valkey" for the sizing rules. |
| `AUDIT_STREAM_RETENTION` | `24h` | Age limit of the audit streams of identity, events, the helpdesk, the email service, and the pager. See "Audit stream retention". |
| `GRAFANA_ADMIN_USER`, `GRAFANA_ADMIN_PASSWORD` | `admin`, none | Grafana admin. |
| `GRAFANA_SECRET_KEY` | none | Key that Grafana uses to encrypt the secrets in its database. A change later makes the stored data source secrets unreadable. |
| `SERVICE_DB_CONNECTION_LIMIT` | `50` | Maximum number of connections for each service role in PostgreSQL. Keep the number of services times this value lower than `POSTGRES_MAX_CONNECTIONS`. |
| `GRAFANA_BIND`, `GRAFANA_PORT` | `127.0.0.1`, `3000` | Host IP and host port of Grafana. |
| `IDENTITY_DB_PASSWORD`, `IDENTITY_DB_PASSWORD_URLENCODED`, `IDENTITY_VALKEY_PASSWORD` | none | Database and Valkey passwords of identity. The second value is the URL-encoded form of the first. |
| `IDENTITY_ISSUER` | none | Public URL of identity, as browsers use it. It must agree with `IDENTITY_BIND` and `IDENTITY_PORT`. |
| `IDENTITY_MASTER_KEY_FILE` | none | Path of the master key file on the host. |
| `IDENTITY_MASTER_KEY_ID` | none | ID of the master key. It is not a secret. |
| `IDENTITY_CLIENTS_PATH` | `./secrets/identity-clients.yaml` | Path of the identity clients file on the host (see "Service clients"). |
| `EVENTS_DB_PASSWORD`, `EVENTS_DB_PASSWORD_URLENCODED`, `EVENTS_VALKEY_PASSWORD` | none | Database and Valkey passwords of the events service. The second value is the URL-encoded form of the first. |
| `EVENTS_CLIENT_KEY_FILE` | none | Path of the client key file of the events service on the host. |
| `EVENTS_CLIENT_KEY_ID` | none | ID of the client key. It is not a secret. |
| `EVENTS_SECRETS_MASTER_KEY_FILE`, `EVENTS_SECRETS_MASTER_KEY_ID` | none | Path of the master key file of the events service on the host, and the ID of the key. The ID is not a secret. See "Webhook endpoints". |
| `EVENTS_WEBHOOKS_ALLOW_PRIVATE_TARGETS` | `false` | Lets a webhook endpoint point to a private address. For a local install only. See "Webhook address policy". |
| `EVENTS_WEBHOOKS_ALLOW_INSECURE_HTTP` | `false` | Lets a webhook endpoint have an `http` URL. For a local install and tests only. |
| `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS` | empty | CIDR list of private prefixes that endpoints can reach. See "Webhook address policy". |
| `AUDIT_DB_PASSWORD`, `AUDIT_DB_PASSWORD_URLENCODED`, `AUDIT_VALKEY_PASSWORD` | none | Database and Valkey passwords of the audit service. The second value is the URL-encoded form of the first. |
| `AUDIT_CLIENT_KEY_FILE` | none | Path of the client key file of the audit service on the host. |
| `AUDIT_CLIENT_KEY_ID` | none | ID of the client key. It is not a secret. |
| `HELPDESK_DB_PASSWORD`, `HELPDESK_DB_PASSWORD_URLENCODED`, `HELPDESK_VALKEY_PASSWORD` | none | Database and Valkey passwords of the helpdesk. The second value is the URL-encoded form of the first. |
| `HELPDESK_CLIENT_KEY_FILE`, `HELPDESK_CLIENT_KEY_ID` | none | Path of the client key file of the helpdesk on the host, and the ID of the key. The ID is not a secret. |
| `HELPDESK_BIND`, `HELPDESK_PORT` | `127.0.0.1`, `8081` | Host IP and host port of the helpdesk. Keep the bind on loopback unless a TLS reverse proxy runs on the same host. |
| `HELPDESK_EMAIL_FROM`, `HELPDESK_EMAIL_FROM_NAME` | `support@example.com`, `Support` | The sender address and the display name of the helpdesk replies. An email admin must make a sender rule for the address. See "Email replies". |
| `HELPDESK_INBOUND_ADDRESSES` | empty | The support addresses for inbound email, a comma list. An empty value turns the inbound path off. See "Inbound email in the helpdesk". |
| `HELPDESK_INBOUND_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR`, `HELPDESK_INBOUND_MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR` | empty | Limits of new tickets from inbound email. An empty value gives the image default (20 and 200). The ranges are 1 to 1000 and 1 to 100000. |
| `HELPDESK_TRUSTED_PROXIES` | empty | CIDR list of the reverse proxies in front of the helpdesk. Set it when you use a proxy (see "Helpdesk service"). |
| `EMAIL_DB_PASSWORD`, `EMAIL_DB_PASSWORD_URLENCODED`, `EMAIL_VALKEY_PASSWORD` | none | Database and Valkey passwords of the email service. The second value is the URL-encoded form of the first. |
| `EMAIL_CLIENT_KEY_FILE`, `EMAIL_CLIENT_KEY_ID` | none | Path of the client key file of the email service on the host, and the ID of the key. The ID is not a secret. |
| `EMAIL_SECRETS_MASTER_KEY_FILE`, `EMAIL_SECRETS_MASTER_KEY_ID` | none | Path of the master key file of the email service on the host, and the ID of the key. The ID is not a secret. |
| `PAGER_DB_PASSWORD`, `PAGER_DB_PASSWORD_URLENCODED`, `PAGER_VALKEY_PASSWORD` | none | Database and Valkey passwords of the pager. The second value is the URL-encoded form of the first. |
| `PAGER_CLIENT_KEY_FILE`, `PAGER_CLIENT_KEY_ID` | none | Path of the client key file of the pager on the host, and the ID of the key. The ID is not a secret. |
| `PAGER_SECRETS_MASTER_KEY_FILE`, `PAGER_SECRETS_MASTER_KEY_ID` | none | Path of the master key file of the pager on the host, and the ID of the key. The ID is not a secret. See "Master key and channels". |
| `IDENTITY_EMAIL_FROM`, `IDENTITY_EMAIL_FROM_NAME` | `no-reply@example.com`, `Constellation` | The sender address and the display name of the invite emails. An email admin must make a sender rule of the app `identity` for the address. See "Add users and agents". |
| `PAGER_EMAIL_FROM` | `pager@example.com` | The sender address of the pager emails. An email admin must make a sender rule for it. See "Email channels". |
| `PAGER_WEBHOOKS_ALLOW_PRIVATE_TARGETS`, `PAGER_WEBHOOKS_ALLOW_INSECURE_HTTP` | `false`, `false` | Let a webhook channel point to a private address or to an `http` URL. For a local install and for tests only. See "Webhook channels". |
| `PAGER_WEBHOOKS_ALLOWED_CIDRS`, `PAGER_WEBHOOKS_TIMEOUT` | empty, `10s` | CIDR list of private prefixes that channels can reach, and the time limit of one send to a webhook. Do not put the Compose subnets in the list. See "Webhook channels". |
| `PAGER_GRAFANA_TOKEN_FILE` | none | Path of the file with the intake token of Grafana on the host. See "Pager service". |
| `EMAIL_PROVIDER` | `smtp` | The provider of the email service: `smtp` or `ses`. See "Select the email provider". |
| `EMAIL_SMTP_HOST`, `EMAIL_SMTP_PORT`, `EMAIL_SMTP_TLS` | empty, `587`, `starttls` | Host, port, and TLS mode of the SMTP server. The TLS mode is `starttls`, `implicit`, or `none`. Only the provider `smtp` uses them. The host is necessary for this provider. |
| `EMAIL_SES_REGION`, `EMAIL_SES_SNS_TOPIC_ARNS`, `EMAIL_SES_CONFIGURATION_SET` | empty | The SES region, the SNS topic ARNs (1 to 10), and the optional configuration set. Only the provider `ses` uses them. The region and the topic ARNs are necessary for this provider. |
| `EMAIL_SES_MAX_MESSAGE_BYTES`, `EMAIL_SES_SNS_MAX_AGE`, `EMAIL_PROVIDER_NOTIFICATIONS_RETENTION` | empty | The size limit of a message (image default 10 MiB), the age limit of a notification (image default `1h`), and the retention of the stored notifications (image default `72h`, more than the age limit). |
| `EMAIL_SES_ACCESS_KEY_ID` | empty | The ID of a static AWS key. An empty value gives the default AWS credential chain. See "SES provider". |
| `EMAIL_BIND`, `EMAIL_PORT` | `127.0.0.1`, `8082` | Host IP and host port of the email service for the SES notification endpoint. Only the override file `compose.ses.yaml` publishes them (see "SES provider"). Keep `EMAIL_BIND` on `127.0.0.1`. A TLS reverse proxy on the same host connects to `127.0.0.1`. |
| `EMAIL_TRUSTED_PROXIES` | empty | CIDR list of the reverse proxies in front of the email service. |
| `EMAIL_SMTP_ALLOW_INSECURE` | `false` | The value `true` allows `EMAIL_SMTP_TLS=none`. Use it only for Mailpit. |
| `EMAIL_SMTP_USERNAME` | empty | User name for the SMTP server. An empty value sends with no auth. |
| `EMAIL_SMTP_HELO_NAME`, `EMAIL_SMTP_TIMEOUT` | empty, `30s` | HELO name and time limit of the SMTP adapter. An empty HELO name gives the image default. |
| `MAILPIT_BIND`, `MAILPIT_PORT` | `127.0.0.1`, `8025` | Host IP and host port of the Mailpit UI and API. Mailpit starts only with the profile `mailpit`. |
| `HELPDESK_PUBLIC_BASE_URL` | none | Public URL of the helpdesk, for example `http://localhost:8081`. It has no path and no `/` at the end. A host other than `localhost` needs `https://`. The MCP resource URL and the link templates use it. |
| `HELPDESK_MCP_ALLOWED_ORIGINS` | empty | Origins that the MCP endpoint accepts, with a comma between them. Server clients send no `Origin` header, so the empty value is correct for them. |
| `AUDIT_STREAM_READER` | `audit` | The one service user that reads the audit streams (see "Audit stream ACL"). It must be in `CONSTELLATION_SERVICES`. |
| `IDENTITY_BIND`, `IDENTITY_PORT` | `127.0.0.1`, `8080` | Host IP and host port of identity. Keep the bind on loopback unless a TLS reverse proxy runs on the same host. |
| `IDENTITY_TRUSTED_PROXIES` | empty | CIDR list of the reverse proxies in front of identity. Set it when you use a proxy (see "Identity"). |
| `IDENTITY_GOOGLE_CLIENT_ID` | empty (off) | Client ID of the Google OAuth client. Setting it turns on the login with Google. Store the client secret first (see "Upstream login"). |
| `IDENTITY_GOOGLE_ALLOWED_DOMAINS` | empty (all accounts) | Comma list of Google hosted domains that can log in. |
| `IDENTITY_MICROSOFT_CLIENT_ID` | empty (off) | Application (client) ID of the Microsoft app registration. Setting it turns on the login with Microsoft work accounts. Store the client secret first. |
| `IDENTITY_MICROSOFT_TENANT` | `organizations` | A tenant GUID (recommended) or `organizations`. The values `common` and `consumers` stop the start. |
| `IDENTITY_WEBAUTHN_RP_NAME` | `Constellation` | The name that the browser shows when a user registers a passkey. |
| `PROMETHEUS_RETENTION` | `15d` | Retention of metrics. |
| `LOKI_RETENTION` | `168h` | Retention of logs. |
| `TEMPO_RETENTION` | `72h` | Retention of traces. |

Each image has an exact version tag in `compose.yaml`. No image uses `latest`.

Each container has `no-new-privileges` and `cap_drop: [ALL]`. `postgres` and `valkey` add only the capabilities that their image entrypoints need to change the owner of the data folder and to start the server as a non-root user. No container has a resource limit. Set one for your host if you need it.

Grafana does not send requests to third parties. The news feed, Gravatar, the plugin admin page, and the feedback links are off.

## Ports

Grafana, identity, the helpdesk, and Mailpit (profile `mailpit`) publish a host port. The email service publishes a host port only with the override file `compose.ses.yaml` (see "SES provider"). Grafana uses `${GRAFANA_BIND:-127.0.0.1}:${GRAFANA_PORT:-3000}`. Identity uses `${IDENTITY_BIND:-127.0.0.1}:${IDENTITY_PORT:-8080}` for its public port. The helpdesk uses `${HELPDESK_BIND:-127.0.0.1}:${HELPDESK_PORT:-8081}` for its public port. MCP clients and API clients of a person must reach the helpdesk. The override file `compose.ses.yaml` gives the email service `${EMAIL_BIND:-127.0.0.1}:${EMAIL_PORT:-8082}` for the SES notification endpoint only. The static check 3 reads both files, so the default of `EMAIL_BIND` must stay `127.0.0.1`. Mailpit uses `${MAILPIT_BIND:-127.0.0.1}:${MAILPIT_PORT:-8025}` for its UI and API. The UI has no login, so keep the bind on `127.0.0.1`. The SMTP port `1025` of Mailpit and the admin port `9090` of the email service are not published. To reach these services from other hosts, set the bind variable and put a TLS reverse proxy in front. Identity needs TLS for a host other than `localhost` (see "Identity"). TLS is out of scope for this repository.

Do not publish other ports. This includes the OTLP ports of the collector (4317 and 4318) and the admin port of each platform service (`:9090` with `/livez` and `/readyz`). A service in the `services` network reaches the collector at `http://otel-collector:4318`.

## Networks

The base has six networks.

- `services` has `postgres`, `valkey`, the two provisioning services, `otel-collector`, `identity`, `events`, `audit`, `helpdesk`, `email`, `pager`, `pager-import-grafana-source`, and each later platform service.
- `alerts` is an internal network (`internal: true`). It has `grafana` and `pager` only. Grafana sends its alerts to the pager on this network. Grafana is not on `services`, so it cannot reach PostgreSQL or Valkey. The static check 12 enforces this.
- `mail` has `email` and `mailpit` only. Mailpit has no login, so a platform service must not reach it.
- `observability` has `otel-collector`, `prometheus`, `loki`, `tempo`, and `grafana`.
- `pager-webhooks` is an internal network (`internal: true`). It has `pager` and `webhook-receiver` only. The smoke test sends the webhooks of the pager to the receiver on this network. The pager cannot reach the network `webhooks`, and the events service cannot reach `pager-webhooks`. The static check 13 enforces this.
- `webhooks` is an internal network (`internal: true`). It has `events` and `webhook-receiver` only. The receiver is the test receiver of the smoke test (profile `webhook-receiver`). It has no published port and no access to the stores, to the admin ports, or to the other services.

Only the collector is on both `services` and `observability`. A platform service cannot reach Loki, Tempo, or Prometheus, so it cannot read the telemetry of other services. The observability containers cannot reach PostgreSQL or Valkey.

Limit: Loki, Tempo, Prometheus, and the collector have no authentication. A platform service can still send false telemetry to the collector, also under the `service.name` of another service. Do not trust the `service.name` of a record as proof of its source.

## Identity

The service `identity` is the identity provider of the platform. It uses the image `ghcr.io/techorionai/constellation-identity:0.13.0`. It uses the database `identity` and the Valkey user `identity` that the provisioning services make from the name `identity` in `CONSTELLATION_SERVICES`.

### Master key

The master key encrypts the signing keys of identity in the database. Make the key file on the host before the first start:

```sh
install -d -m 0700 secrets
chmod 0700 secrets
openssl rand -base64 32 > secrets/identity-master-key
```

The command `install -d -m 0700` does not change the mode of a folder that exists. The command `chmod 0700 secrets` does.

- Set `IDENTITY_MASTER_KEY_FILE` in `.env` to the path of the file. `.env.example` has the value `./secrets/identity-master-key`.
- Set `IDENTITY_MASTER_KEY_ID` to an ID that matches `^[a-z0-9-]{1,32}$`. `.env.example` has the value `identity-1`. The ID is not a secret.
- The container user has the UID 65532. Compose mounts the file and keeps the owner and the mode of the host file.
- On Linux, give the file to the container user and make it read-only: `sudo chown 65532:65532 secrets/identity-master-key` and `chmod 0400 secrets/identity-master-key`. Then only the container user (and root) can read the key.
- Use the fallback `chmod 0444 secrets/identity-master-key` only where you cannot change the owner, for example Docker Desktop. Each user of the host who can open the file can then read the key. The mode `0700` of the folder `secrets/` is the only control. Check that the folder has this mode.
- Git ignores `secrets/`.
- Keep a copy of the key in a safe place. If the key is lost, all signing keys and secrets in the database are unreadable. This includes the client secrets of Google and Microsoft. Identity then stops at the start with a message. The operator runs `identity rotate-signing-keys --force` to make new signing keys.

### Issuer, port, and clients file

- `IDENTITY_ISSUER` is the public URL that browsers use. `.env.example` has the value `http://localhost:8080`. It must agree with `IDENTITY_BIND` and `IDENTITY_PORT`. Identity accepts an `http` issuer only for `localhost`, `127.0.0.1`, and `[::1]`.
- The public port is `${IDENTITY_BIND:-127.0.0.1}:${IDENTITY_PORT:-8080}`. The admin port `9090` is not published.
- A host other than `localhost` needs TLS. The session cookie has the flag `Secure`, and the issuer rule needs `https`. TLS is out of scope for this repository. Use a TLS reverse proxy.
- Keep `IDENTITY_BIND` on `127.0.0.1` unless a TLS reverse proxy runs on the same host. With `IDENTITY_BIND=0.0.0.0` and an `http://localhost` issuer, identity serves plain HTTP on all interfaces. Tokens and client assertions then go on the network in plain text. A port that Docker publishes also bypasses host firewalls such as `ufw`.
- With a reverse proxy, set `IDENTITY_TRUSTED_PROXIES` in `.env` to the CIDR of the proxy. Identity then uses `X-Forwarded-For` from the proxy. If you do not set it, identity sees the proxy address as the client address of all users. They then share one login lockout (50 failures in 15 minutes), and the audit log has the proxy address.
- The values of `IDENTITY_DB_PASSWORD_URLENCODED` and `IDENTITY_VALKEY_PASSWORD` are plain environment values of the container. A user of `docker inspect` can read them. Such a user has Docker access, which is almost root. The base services do the same for their admin passwords. Identity has no `_FILE` form for these values. This is a known limit.
- Identity limits the requests to its public endpoints with counters in Valkey. Valkey must be healthy. Most limits fail closed with status 503 when Valkey is down. The defaults need no setting. `IDENTITY_RATE_LIMIT__ENABLED`, `IDENTITY_RATE_LIMIT__<BUCKET>__LIMIT`, and `IDENTITY_RATE_LIMIT__<BUCKET>__WINDOW` are optional. The bucket `idp` counts the start and the callback of the upstream login. It gives 30 requests in 1 minute for one IP. Compose does not pass `IDENTITY_IDP__HTTP_TIMEOUT` (one deadline for all outbound calls of one request to a provider, default `10s`, range `1s` to `25s`). To change it, add `IDENTITY_IDP__HTTP_TIMEOUT: ${IDENTITY_IDP_HTTP_TIMEOUT:-10s}` to the identity `environment` in `compose.yaml` and set `IDENTITY_IDP_HTTP_TIMEOUT` in `.env`. Add `IDENTITY_RATE_LIMIT__*` settings in the same way.
- The limits use the client IP. Behind a proxy without `IDENTITY_TRUSTED_PROXIES`, all clients share the limits of the proxy address, also the bucket `idp` and the bucket `token_denied`. The gate for denied audit entries stays on when `IDENTITY_RATE_LIMIT__ENABLED=false`. Each trusted proxy must append the address of its peer to `X-Forwarded-For`.
- To remove the login lock of one email, run `docker compose exec identity /identity unlock-login <email>`.
- An admin with no MFA must set up TOTP or register a passkey at the next login. This rule is on by default. The Compose file does not pass `IDENTITY_MFA__REQUIRE_FOR_ADMINS` to the container, so you cannot change the rule in `.env`. The service seals the TOTP secrets with the master key of identity. After the upgrade, each admin must set up TOTP or register a passkey at once. Until then, a person who knows the password of the admin can set up the second factor.
- To remove the TOTP factor, the recovery codes, and all passkeys of a user who lost the device and the recovery codes, or a user with passkeys only (such a user has no recovery codes), run `docker compose exec identity /identity reset-mfa <email>`. Before you run it, check the identity of the requester outside the service, for example in person or by a call. After the reset, the password alone gives a login and a new second factor. The user must set up TOTP or register a passkey at once.
- Users can register passkeys on the page `/account/passkeys`. The RP ID of a passkey is the host of `IDENTITY_ISSUER`. For a local use, set `IDENTITY_ISSUER` to `http://localhost:8080`, not `http://127.0.0.1:8080`. An issuer with an IP address as host turns passkeys off. Then the hosted passkey pages give 404, and a stored passkey does not count as a second factor. A change of the issuer host makes all stored passkeys useless. Warning: do not change the issuer host to an IP address after users registered passkeys. A user with passkeys only can then log in with the password alone. An admin with passkeys only can then set up TOTP after a login with the password alone. Before you change the issuer host, tell the users to register TOTP or a second passkey. See also "Lock-out warning". The setting `IDENTITY_WEBAUTHN__ENABLED` (default `true`) turns passkeys off. The Compose file does not pass it to the container, so you cannot change it in `.env`.
- The command `identity invite` sends the invite email through the email service at `http://email:8080`. `compose.yaml` sets `IDENTITY_EMAIL__URL` and `IDENTITY_EMAIL__ALLOW_INSECURE_HTTP`, as for the other internal clients. `IDENTITY_EMAIL__FROM` comes from `IDENTITY_EMAIL_FROM` in `.env`. The default is `no-reply@example.com`. The domain `example.com` cannot send real mail, so set your own address. `IDENTITY_EMAIL__FROM_NAME` comes from `IDENTITY_EMAIL_FROM_NAME`. The default is `Constellation`. Only the command `invite` reads these values, and it checks them. The service `identity` does not check them at the start, and it does not depend on the email service. See "Add users and agents".
- `secrets/identity-clients.yaml` is the clients file. The script `scripts/new-service-client.sh` writes it (see "Service clients"). Identity reads it only at the start, so restart `identity` after each change.
- The `AllowInsecureHTTP` options of the services that call identity are for local Compose only (see "Add a service"). Production uses `https` and keeps the options `false`.

### Upstream login

Identity can log users in with a Google account or a Microsoft work account. This is optional. A user links the account on the page `/account/security`, or accepts an invite with it. There is no sign-up with an upstream account. A provider is off when its client ID is empty.

**Register the app at the provider.** Use a test registration first.

- Google: make an OAuth client of the type "Web application". The scopes are `openid`, `email`, and `profile`.
- Microsoft: make an app registration with the platform "Web". Do not use "Single-page application". The sign-in audience must agree with `IDENTITY_MICROSOFT_TENANT`. The recommended form is a single tenant, with the tenant GUID in `IDENTITY_MICROSOFT_TENANT`. The second form is multitenant (organizations only), with the value `organizations`. Never allow personal accounts. The values `common` and `consumers` stop the start of identity. A single tenant app with the value `organizations` fails with the error `AADSTS50194`.
- Microsoft optional claims: in "Token configuration" of the app registration, add the optional claims `email` and `xms_edov` to the ID token. The claim `xms_edov` is in the token only when `email` is in the token. Each user needs an email (the `mail` attribute) in a verified domain of the tenant. Without the claims, an invite with Microsoft fails. The login of a linked user still works.

**Redirect URI.** Register `${IDENTITY_ISSUER}/login/oidc/<provider>/callback` at the provider. `<provider>` is `google` or `microsoft`. For example: `http://localhost:8080/login/oidc/google/callback`.

- A host other than `localhost` needs `https`.
- The provider matches the URI exactly.
- A change of `IDENTITY_ISSUER` changes the URI. Then change it at both providers.
- Microsoft ignores the port of a `localhost` URI. Google does not.
- The issuer `http://127.0.0.1:8080` is not supported. Use `http://localhost:8080`.

**Store the client secret, then set the client ID.** Identity does not start when a client ID is set and its secret is not stored. It then logs the error `identity.idp.secret_missing` with the provider name. Use this order:

1. Start the stack with no client ID.
2. Store the secret. The secret goes in through stdin. It is on no command line.

   ```sh
   read -rs S && printf '%s\n' "$S" | docker compose exec -T identity /identity set-idp-secret google
   unset S
   ```

   Use `microsoft` in place of `google` for Microsoft. The command prints `stored`. It exits with code 2 if the secret is empty, or if the provider name is wrong. `printf` is a Bash built-in, so the value is on no process command line, and it stays out of the shell history. The option `-T` is necessary, because the command reads stdin.

   If you use a file, put it in `secrets/` with the mode `0600`, use `< secrets/<file>` as the input, and remove the file after the command. Git ignores `secrets/`. A file in the work folder can go into a commit.

   Never put the secret on a command line, in `.env`, or in a file in the work folder.
3. Set the client ID in `.env` (`IDENTITY_GOOGLE_CLIENT_ID` or `IDENTITY_MICROSOFT_CLIENT_ID`). Run `docker compose up -d identity`.

If you set the client ID first, the container restarts again and again, so `docker compose exec` does not work. To recover, remove the client ID from `.env` and run `docker compose up -d identity`. Store the secret. Set the client ID again and run `docker compose up -d identity`.

**Rotate a client secret.** A provider shows a secret one time. Microsoft limits the life of a secret to 24 months and recommends less than 12 months. Record the expiry date. Microsoft recommends a certificate for production. Identity supports client secrets only. This is a known limit.

1. Make a new secret at the provider.
2. Store it with `set-idp-secret`, as above.
3. Run `docker compose restart identity`. Identity reads the new secret at the start.
4. Do a login with the provider.
5. Remove the old secret at the provider.

**Rules of identity v0.6.0.**

- Before a user links an account, and before a user removes a link, identity asks for a local factor if the user has one: the password, a TOTP code, or a passkey. A user with no local factor needs a fresh login at the provider.
- A user with no password can set a first password at the page `/account/password`. The session must be fresh. Identity writes an audit entry and sends a notice, because a password is a new login method.
- Every active user can read and remove the own links. The implicit role `identity:user` has the permission `identity:identity_link:manage_own`. The manifest of identity gives the permission. No Compose file or clients file needs a change for it.
- Identity does not trust the MFA of the provider. A user with TOTP or a passkey must still give the second factor after a login with an upstream account.
- A removal of a link ends all sessions that used the upstream login. It also revokes the personal API tokens that such a session made. API tokens that were made before `0.6.0` stay valid, because identity did not record how they were made. A user can revoke them by hand.

### Lock-out warning

A user with no login method cannot log in. A login method is a password, a passkey that identity accepts, or a link to a provider that is on.

- Before you remove a client ID, link each user to another login method, or help the user to set a password at the page `/account/password`.
- Do the same before you change the issuer host to an IP address, because passkeys then turn off.
- After each start, run `docker compose logs identity` and look for the warning `identity.idp.users_without_login_method`. It has the count of active users with no login method.
- Recovery of a user who has no login method. The user cannot log in, so the user cannot fix the problem. An invite does not work for this user, because the user has the status `active`. Identity refuses an invite for an `active` user with 409 `user_not_invited`. Use the path that fits the cause.
  - Last active admin, or no other admin can use the admin API: do the restore path first. Set the client ID again and store the secret again (see "Upstream login"), or set the issuer host back to the old host so that passkeys work. Run `docker compose up -d identity`. The admin can then log in. The admin sets a password at `/account/password`, or links a second method, before you remove the provider again. Identity gives 409 `last_admin` when you disable the last active admin, and the command `setup-link` does not work when an admin exists. Thus the disable path below is not possible for this user.
  - Other users: first try the restore path above. If you cannot restore the method, another admin does this. Disable the user (`Users_update` with `disabled` `true`). Enable the user (`Users_update` with `disabled` `false`). Identity gives the status `invited` to an enabled user that has no login method. Then send an invite (`Invites_create`). The user accepts the invite and sets a password. The disable also revokes the sessions and the API tokens of the user. An enable does not restore the API tokens. The user must make new tokens.
  - A user who has a password and lost the second factor: the operator runs `docker compose exec identity /identity reset-mfa <email>`. The command `reset-mfa` does not use the rule "last login method". It writes the log event `identity.mfa.reset_last_login_method` if the user then has no login method.

### First admin

At the first start, identity writes one log record with the message `identity: first-admin setup link pending`. The record says that a setup link exists. The log never has the link, because a person who can read the log could take over the install. To get the link, run:

```sh
docker compose exec identity /identity setup-link
```

The command prints the link and deletes the earlier unused links. Run it again to get a new link. If an admin exists, it prints an error. Do not put the link in a log, a ticket, or a chat.

The first admin has the role `identity:admin` only. To use the helpdesk UI, give the admin a helpdesk role. Run the command after the service `helpdesk` is `healthy`, because the role must be in the manifest that the helpdesk published:

```sh
docker compose exec identity /identity assign-role <admin email> helpdesk:admin
```

The command prints `assigned`, or `already assigned` if the user has the role. It exits with 1 and prints the reason if the user or the role does not exist. The command `list-roles <email>` shows the roles of a user. On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command, because Git Bash changes an argument that starts with `/`.

## Add users and agents

An admin adds a person with the command `identity invite`. Identity makes the user and an invite, gives the role, and sends the invite email through the email service. The person opens the link in the email and sets a password. Run the commands on the host of the stack, in the folder of the Compose files.

### Before you start

- The stack runs, and the services `identity` and `email` are `healthy`.
- An email admin made a sender rule of the app `identity` for the address of `IDENTITY_EMAIL_FROM` (see "Issuer, port, and clients file"). The rule has the kind `address`:

  ```sh
  docker compose run --rm --no-deps -T email sender-rules create --app identity --kind address --value <IDENTITY_EMAIL_FROM>
  ```

- `IDENTITY_EMAIL_FROM` is a valid email address. `IDENTITY_EMAIL_FROM_NAME` has 100 characters at most and no control character. The command `invite` checks both values. A bad value gives exit 1 before the command makes the user, and stderr names the variable. The service `identity` does not check them at the start.
- For a local test, start the stack with the profile `mailpit`. Mailpit shows the invite email at `http://127.0.0.1:8025`.

### Invite a person

```sh
docker compose exec identity /identity invite <email> [<app>:<role>]
```

- `<email>` is the address of the person.
- `<app>:<role>` is a role from the table in "Roles". The argument is optional. Without it, the user has only the role `identity:user`. All users hold this role, and the command writes no role row for it.
- Put the options before the email. `--name <name>` sets the display name. The default is the text of the email before `@`. `--timeout <duration>` sets the time limit of the whole command. The default is `60s`. `--print-link` prints the link and sends no email (see "No email service").
- On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command.
- The link expires after `IDENTITY_INVITE__TTL`. The default is 72 hours.
- If the command makes an error before it makes the user, no user exists. If the send fails, the user and the invite stay. After you fix the cause, run the same command again. The result is `invited again`. A new run sends a new link, and the old link stops working.

| Case | Output on stdout | Exit code | Note |
| ---- | ---------------- | --------- | ---- |
| New email | `invited` | 0 | Makes the user, the invite, and the role. Sends the email. |
| User with the status `invited` | `invited again` | 0 | Deletes the unused invites. Makes a new invite. Sends the email. |
| Role `identity:user` | `invited` | 0 | The command writes no role row. |
| `--print-link` | The link | 0 | Makes or renews the invite and gives the role. Sends no email. |
| User with the status `active` | Nothing | 1 | No change. Use `assign-role`. |
| User with the status `disabled` | Nothing | 1 | No change. |
| Unknown role | Nothing | 1 | No change. |
| No active signing key, and no `--print-link` | Nothing | 1 | No change. |
| Two runs at the same time for the same new email | Nothing for the second run | 1 | The second run makes no change. |
| Email service not configured, or a bad `IDENTITY_EMAIL__*` value, and no `--print-link` | Nothing | 1 | No change. stderr names the variable. |
| The send fails, or the address is on the suppression list | Nothing | 1 | The user and the invite stay. |
| The email, `--name`, the role format, or `--timeout` is not valid | Nothing | 2 | No change. stderr gives the rule. |

The command writes errors to stderr in the form `invite failed: <text>`. It never writes the link or the token to a log. It writes the link to stdout only with `--print-link`.

### Roles

Give the role in the invite command, or later with `assign-role`. A user must log in again after a role change, because a token that was issued before the change does not have the new scopes.

| Role | What it permits |
| ---- | --------------- |
| `helpdesk:support_agent` | Read and write customers and tickets, and send replies. |
| `helpdesk:viewer` | Read customers and tickets. No reply. |
| `helpdesk:admin` | Also change the SLA policies at `/settings/sla`. |
| `pager:reporter` | Send alerts to the pager. |
| `pager:responder` | Acknowledge and resolve incidents. |
| `pager:viewer` | Read alerts and incidents. |
| `pager:admin` | All pager permissions, also the notification channels. |
| `audit:reader` | Search and export the audit entries. |
| `email:viewer` | Read the messages of all apps. |
| `email:admin` | All email permissions. Read the messages of all apps and all inbound email. |
| `identity:admin` | Use the identity admin API: users, roles, clients, and agents. |

Give `email:viewer` and `email:admin` only to operators who can read all customer mail. A role must be in a published manifest. Identity refuses a role of a service that has not started yet, so wait until the service is `healthy`.

### Give a role to an existing user

```sh
docker compose exec identity /identity assign-role <email> <app>:<role>
docker compose exec identity /identity list-roles <email>
docker compose exec identity /identity revoke-role <email> <app>:<role>
```

Use `assign-role` for a user with the status `active`, because `invite` refuses such a user. `list-roles` shows the roles of the user. `revoke-role` removes one role.

### Agents

- A support agent is a person with a helpdesk role. Invite the agent as a user, for example with `helpdesk:support_agent`.
- An AI agent is an agent principal. It is not a user, and it gets no invite and no email. The admin makes it with the identity admin API (`Agents_create` and `AgentRoles_assign`). The agent acts only for a user, with token exchange. See `docs/admin-api.md` and `docs/tokens.md` in the repository `constellation-identity`.
- A script or a service that calls the API with no user is a service client (see "Service clients").

### No email service

Use `--print-link` when the email service is not available:

```sh
docker compose exec identity /identity invite --print-link <email> [<app>:<role>]
```

The command prints the link and sends no email. The link is a credential. Give it to the person through a safe channel. Do not put it in a ticket, a chat, or a log.

### Troubleshooting

Each row is an error of the command `invite` with exit 1. For each send error, run the same command again after the action. The result is `invited again`.

| stderr text or cause | Cause | Action |
| -------------------- | ----- | ------ |
| The user is `active` | The person has an account. | Use `assign-role`. |
| The user is `disabled` | An admin disabled the user. | Enable the user first (`Users_update` with `disabled` `false`), or use another address. |
| Unknown role | The role is not in a published manifest. | Use a role of the table in "Roles". Start the service of the app first. |
| No active signing key | Identity has not made its first signing key. | Start the service `identity` one time, then run the command again. |
| Two runs at the same time | Another run made the user first. | Run the command again. The result is `invited again`. |
| A missing or bad `IDENTITY_EMAIL__*` value | The settings of the email client are wrong. | Change the variable that stderr names in `.env`. Run `docker compose up -d identity`. Run the command again. |
| `the email service does not allow the sender` (kind `sender_not_allowed`) | No sender rule of the app `identity` for the `from` address. | Make the sender rule (see "Before you start"). Run the command again. |
| 401 just after a key rotation | The email service loads the new key late. | Wait some minutes. Run the command again. |
| 403 or another 4xx | The email service refuses the token of the app `identity`. | Examine the logs of the email service and the token. Run the command again. |
| 503 or no connection | The email service is not available. | Make sure that the email service is `healthy`. Run the command again. |
| `the address is on the suppression list of the email service` (kind `suppressed`) | The address had a bounce or a complaint. | Make sure with the person that the address has no error, or use another address. To delete the address from the suppression list, an operator with the role `email:admin` calls `Suppressions_delete` of the email API (see `docs/api.md` in the repository `constellation-email`). |

## Events service

The service `events` is the events service of the platform. It uses the image `ghcr.io/techorionai/constellation-events:0.3.2`, the database `events`, and the Valkey user `events`. It has no published port. Only services on the network `services` call it. Its admin port `9090` is not published.

- The events service is the first service client in Compose. It gets tokens from identity with a client key (see "Service clients"). It reads the private key as the Compose secret `events_client_key` from the file `EVENTS_CLIENT_KEY_FILE`.
- It starts after identity is healthy. It is ready only after it publishes its manifest to identity with a client credentials token. If `readyz` does not give 200, examine `EVENTS_CLIENT_KEY_ID` and the clients file first.
- The events service has no role. The implicit role `identity:service` lets it publish its manifest.
- Compose sets the three `ALLOW_INSECURE_HTTP` options of the service to `true`, because the internal network has no TLS. The audience `events` is set in the code of the service.
- The Grafana alert rule for the consumer lag and the dashboards are out of scope. The service sends the lag metric.
- The image `0.3.0` adds outgoing webhooks. See "Webhook endpoints".
- The pool `EVENTS_DATABASE__MAX_CONNS` is 18: the image default 10 and 8 for the delivery workers (`EVENTS_WEBHOOKS__WORKERS`, default 8). The image needs 4 or more. The value is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change.

### Webhook endpoints

An admin makes webhook endpoints with the API of the events service. The service sends a signed request to the URL of an endpoint for each matching event. The role `events:webhook_admin` gives the permissions to manage endpoints and to read the delivery log. Give the role only to a trusted admin client with `scripts/new-service-client.sh <name> events:webhook_admin`. The read operations return the URL of each receiver, and the URL can hold a token.

The service stores the signing secret of each endpoint, wrapped with a master key. Set `EVENTS_SECRETS_MASTER_KEY_FILE` and `EVENTS_SECRETS_MASTER_KEY_ID` in `.env`. The key is the Compose secret `events_secrets_master_key`. The service does not start without it. Make the key and set the mode like the master key of the email service (see "Master key and SMTP password"):

```sh
openssl rand -base64 32 > secrets/events-master-key
sudo chown 65532:65532 secrets/events-master-key && chmod 0400 secrets/events-master-key
```

On Docker Desktop, use `chmod 0444` on the file and keep the mode `0700` on the folder `secrets/`. Keep a copy of the file in a safe place. A lost key makes all signing secrets unreadable. Never put the key in `.env` or in the repository. Do not change the key or the key ID without the steps in "Rotate the events master key" below. The service never writes a signing secret or the key in a log. The response of a create shows the secret one time, so keep it in the receiver at once.

#### Rotate the events master key

The events service opens old records with the old master keys while you rotate. Give the old keys as a Compose secret file. Do not put an old key in `.env` or in a plain variable such as `EVENTS_SECRETS__PREVIOUS_KEYS`, because `docker inspect` and `docker compose config` show a plain variable. The override file `compose.events-rotation.yaml` sets `EVENTS_SECRETS__PREVIOUS_KEYS_FILE` to the secret `events_secrets_previous_keys`. Events `v0.3.0` supports this variable.

1. Make a new key file and a new key ID, for example `k2`: `openssl rand -base64 32 > secrets/events-master-key-2`. Set the file owner and mode as for the first key file.
2. Make the file `secrets/events-previous-keys` with one line `<old key ID>:<old key base64>`, for example `events-1:<base64 of the old key>`. Set the same owner and mode.
3. In `.env`, set `EVENTS_SECRETS_MASTER_KEY_FILE=./secrets/events-master-key-2`, `EVENTS_SECRETS_MASTER_KEY_ID=k2`, and `EVENTS_SECRETS_PREVIOUS_KEYS_FILE=./secrets/events-previous-keys`.
4. Start with the override file: `docker compose -f compose.yaml -f compose.events-rotation.yaml up -d events`. The service opens old records with the old key and writes new records with the new key.
5. Run `docker compose -f compose.yaml -f compose.events-rotation.yaml exec events /events rewrap-secrets`. Run it again if `conflicts` is more than 0. Do not go on until `failed` is 0.
6. Remove `EVENTS_SECRETS_PREVIOUS_KEYS_FILE` from `.env`. Start again with `docker compose up -d events`, with no override file. Delete the file `secrets/events-previous-keys` and keep a copy of the new key in a safe place.

The other webhook settings stay at the defaults of the image: `EVENTS_WEBHOOKS__MAX_ENDPOINTS`, `SECRET_GRACE`, `WORKERS`, `ATTEMPT_TIMEOUT`, the retry intervals, `MAX_AGE`, and `DISABLE_AFTER`. See `docs/configuration.md` and `docs/webhooks.md` of the events repository.

#### Webhook address policy

The service checks the address of each connection after the DNS resolution. The rules have 3 groups.

- Group 1 is always refused. It has the metadata addresses, multicast, reserved, and special ranges. **No setting allows a metadata address.**
- Group 2 is the private ranges (for example `10.0.0.0/8`, `172.16.0.0/12`, and `192.168.0.0/16`). It is refused by default. `EVENTS_WEBHOOKS_ALLOW_PRIVATE_TARGETS=true` allows it. An address in `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS` is also allowed.
- Group 3 is loopback and link-local. It is refused unless the address is in `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS`.

The defaults are `false`, `false`, and empty. A URL needs `https` unless `EVENTS_WEBHOOKS_ALLOW_INSECURE_HTTP=true`. Use `EVENTS_WEBHOOKS_ALLOW_PRIVATE_TARGETS=true` for a local install only. With it, an admin with the scope `events:webhook_endpoint:write` can make the events service send requests to all services and stores on the network `services`. If a receiver is on a private address, a narrow `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS` (for example the one `/32` of the receiver) is the safer setting. The service writes one `warn` log record at start when one of the 3 settings is not the default.

The network `services` has external access, so the events service can send to a receiver on the internet. Use a firewall rule on the host if you must limit the destinations.

## Event stream ACL

`provision-valkey` gives each Valkey user the selectors for the event streams. The rule is per service. The text is the same as `streams/valkey.ACLSelectors` of `constellation-platform-go` `v0.17.0`. The order is producer, consumer, reader.

- Producer: `(~events.stream:<svc> +xadd +xtrim)`. Each service gets it. It lets a service write and trim only its own stream.
- Consumer: `(~events.stream:<app> +xreadgroup +xack +xautoclaim +xpending +xinfo|groups +xinfo|stream +xinfo|consumers +xgroup|create +xgroup|createconsumer +xgroup|delconsumer +xrange)`. A service gets it only for the streams that it consumes. The setting `EVENT_STREAM_CONSUMERS` gives them. The default is `events:*,pager:events,helpdesk:email`. The events service consumes all event streams. The pager consumes the stream of the events service (`events.stream:events`). The helpdesk consumes the stream of the email service (`events.stream:email`) with the group `helpdesk`, for inbound email.
- Reader: `(%R~events.stream:<app> +xrange +xinfo|stream)`. The key access is read only. The setting `EVENT_STREAM_READERS` gives them. The default is `helpdesk:identity,email:identity,pager:identity`. The revocation listener of the helpdesk, the email service, and the pager reads `events.stream:identity` with `XINFO STREAM` and `XRANGE` only. It uses no consumer group.

A selector has all the key patterns of its kind, sorted, with no duplicates. The pattern `events.stream:*` replaces the other consumer patterns. A reader app that a consumer pattern covers is not in the reader selector. A selector with no pattern is not in the rule.

The 2 settings have items of the form `<svc>:<app>`. A comma separates the items. Each name must match the name rule of a service. The app `*` is valid for a consumer only. An unset or empty value gives the default. The script skips each default item whose service is not in `CONSTELLATION_SERVICES`, so a partial install works. For a value that you set, each service must be in `CONSTELLATION_SERVICES`. If not, `provision-valkey` stops with an error that names the variable. A custom consumer of event streams needs an item in `EVENT_STREAM_CONSUMERS`. Keep `events:*`, `pager:events`, and `helpdesk:email` in the value of `EVENT_STREAM_CONSUMERS`, and keep `pager:identity` in the value of `EVENT_STREAM_READERS`, because a value that you set replaces the default. Without the pager items, the pager does not consume events and does not read the revocation events. Without `helpdesk:email`, the helpdesk gets `NOPERM` on its consumer group, and it does not read inbound email. `XINFO STREAM` also permits the `FULL` form. It shows group names, consumer names, and pending entry IDs. The ACL cannot limit this argument.

The stream key prefix is `events.stream:`. It has a dot. A service name cannot have a dot, so the pattern `<svc>:*` of the root rule never matches a stream key.

Limit: the ACL cannot limit the group name, because it is an argument and not a key. A service that has consumer group commands on a stream can touch each group on that stream. It can acknowledge or claim the messages of the group of another service, and delete a consumer of another group. Thus only the services that consume a stream get these commands on it. With the default settings, only the events service, the pager, and the helpdesk have them. The pager has them on the stream of the events service only. The helpdesk has them on the stream of the email service only. No service can write or trim the stream of another app, and no service can delete a stream.

An existing install gets the selectors after `docker compose run --rm provision-valkey`.

## Audit service

The service `audit` is the audit service of the platform. It uses the image `ghcr.io/techorionai/constellation-audit:0.2.2`, the database `audit`, and the Valkey user `audit`. It has no published port. Only services on the network `services` call it. Its API port `8080` and its admin port `9090` are not published.

- It is a service client with no role. It reads the private key as the Compose secret `audit_client_key` from the file `AUDIT_CLIENT_KEY_FILE`. It is ready only after it publishes its manifest to identity. If `readyz` does not give 200, examine `AUDIT_CLIENT_KEY_ID` and the clients file first.
- The manifest of the audit service has the role `reader`. Identity makes the role `audit:reader`, which gives the permission `audit:log:read`. Give this role to the person or the service that searches and exports audit entries.
- Pool rule: the service needs `AUDIT_DATABASE__MAX_CONNS` of at least `4 + 2 x AUDIT_EXPORT__CONCURRENCY`. The default concurrency is 2, so the minimum is 8. `compose.yaml` sets `AUDIT_DATABASE__MAX_CONNS` to 8. If you set a higher `AUDIT_EXPORT__CONCURRENCY`, also set a higher `AUDIT_DATABASE__MAX_CONNS`. Else the service stops with a configuration error. The value must stay lower than `SERVICE_DB_CONNECTION_LIMIT`.
- `AUDIT_HTTP__TRUSTED_PROXIES` stays empty in `compose.yaml`, because the service has no proxy. If a caller that is not a proxy could send forwarded headers, the caller could write a false IP address into its own export entry. If you add a reverse proxy in front of the audit service, set `AUDIT_HTTP__TRUSTED_PROXIES` to the CIDR of the proxy.
- The images of identity `0.9.1` and events `0.2.1` write audit entries to the Valkey streams `audit.stream:identity` and `audit.stream:events`. See "Audit stream retention".

## Helpdesk service

The service `helpdesk` keeps customers and tickets. It uses the image `ghcr.io/techorionai/constellation-helpdesk:0.14.1`, the database `helpdesk`, and the Valkey user `helpdesk`. It publishes its API port `8080` as `${HELPDESK_BIND:-127.0.0.1}:${HELPDESK_PORT:-8081}`. The admin port `9090` is not published.

- The helpdesk is a service client, as the events service is (see "Service clients"). Make its key with `bash scripts/new-service-client.sh helpdesk events:producer email:sender email:inbound_reader`. The role `events:producer` lets the helpdesk register its event types. The role `email:sender` lets it send replies. The role `email:inbound_reader` lets it read inbound mail. The role `email:inbound_reader` reads all inbound mail of the install, so give it to the helpdesk client only. The helpdesk reads the private key as the Compose secret `helpdesk_client_key` from the file `HELPDESK_CLIENT_KEY_FILE`.
- It starts after identity and events are healthy. It is ready only after it publishes its event types and its manifest to the events service. If `readyz` does not give 200, examine `HELPDESK_CLIENT_KEY_ID` and the clients file first.
- The helpdesk checks a token with the keys of identity. For an opaque token, it calls the introspection endpoint at `http://identity:8080/oauth/introspect`. `compose.yaml` sets this URL, because the default URL comes from the issuer, which is not the address in the Compose network.
- The manifest of the helpdesk has 3 roles: `support_agent` (the five scopes for customers and tickets, with `helpdesk:ticket:reply`), `viewer` (the two read scopes), and `admin`. The role `viewer` cannot send a reply. The role `admin` has `helpdesk:sla_policy:write`. It is for the users who change the SLA policies on the page `/settings/sla` of the UI. The role `support_agent` cannot change an SLA policy. Identity makes the roles `helpdesk:support_agent`, `helpdesk:viewer`, and `helpdesk:admin`. Give a role to a person or to a service with the operation `UserRoles_assign` of identity, or in the clients file for a service client.
- The audience of a token for the helpdesk is `helpdesk`. A token of another audience gives 401. A token with too few scopes gives 403.
- `HELPDESK_TRUSTED_PROXIES` is the CIDR list of the reverse proxies in front of the helpdesk. If you use a proxy and do not set it, the helpdesk sees the address of the proxy as the client address of all callers, and the audit entries have the proxy address. Each trusted proxy must append the address of its peer to `X-Forwarded-For`.
- Keep `HELPDESK_BIND` on `127.0.0.1` unless a TLS reverse proxy runs on the same host. With `HELPDESK_BIND=0.0.0.0`, the helpdesk serves plain HTTP on all interfaces, and tokens go on the network in plain text. A port that Docker publishes also bypasses host firewalls such as `ufw`.
- The helpdesk pool has 13 connections (`HELPDESK_DATABASE__MAX_CONNS`). The rule of the image `0.12.0` is in `docs/configuration.md` of the helpdesk. The image `0.8.0` needed 8 or more. The reply worker, the stream consumer, the key cleanup, the retention job `inbound_log`, and the SLA worker each need a connection, so the value is 13. The SLA worker is the new user of one connection. The web form transaction uses a connection of the API, so it needs no extra connection. 13 is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change. A change of this value must not go below 13 or the rule in `docs/configuration.md` of the helpdesk image. Check 18 of `scripts/check-compose.sh` fails for a value less than 13.
- The SLA worker claims the due SLA targets. Two variables set it. They are empty by default, so the image default applies: `HELPDESK_SLA_POLL_INTERVAL` maps to `HELPDESK_SLA__POLL_INTERVAL` (default `30s`, range `5s` to `5m`) and `HELPDESK_SLA_BATCH_SIZE` maps to `HELPDESK_SLA__BATCH_SIZE` (default `100`, range `1` to `1000`). Set a value in `.env` with no change to `compose.yaml`. The helpdesk stops at the start if a value is out of range. Check 17 examines the values of `.env.example`.
- The image `0.12.0` has the page `/settings/sla` in the UI and 2 more MCP tools: `list_sla_policies` (scope `helpdesk:ticket:read`) and `update_sla_policy` (scope `helpdesk:sla_policy:write`). A ticket has the field `sla`. The API has the operations `SlaPolicies_list` and `SlaPolicies_update`.
- The helpdesk has an MCP server. The endpoint is `POST /mcp` on the helpdesk port. The metadata of the protected resource is at `GET /.well-known/oauth-protected-resource/mcp`. A client asks identity for a token with the parameter `audience=helpdesk`. Identity does not support the RFC 8707 parameter `resource`. The tools check the scopes of the token. A token with too few scopes gives 403 with the code `insufficient_scope`.
- `HELPDESK_PUBLIC_BASE_URL` is required. An install that is not local must use an `https://` address with no path and no `/` at the end. The helpdesk does not start with a value that breaks this rule.
- `HELPDESK_MCP_ALLOWED_ORIGINS` is empty by default. A request with no `Origin` header is always accepted. Server clients send no `Origin` header.
- Bifrost settings (roadmap item R20): set the connection type to Streamable HTTP and the URL to `<HELPDESK_PUBLIC_BASE_URL>/mcp`. Set `auth_type` to `none` and `allowed_extra_headers` to `["authorization"]`. Bifrost then sends the `Authorization` header of the caller to the helpdesk. Callers must authenticate to Bifrost with its own header, for example `x-bf-vk`. Never put a Bifrost key in `Authorization`, because the key goes to the helpdesk. Only a helpdesk token with the audience `helpdesk` goes in `Authorization: Bearer <token>`.
- The smoke test makes the client `smoke_helpdesk` with the roles `helpdesk:support_agent` and `events:reader`. It gets a token with a `private_key_jwt` assertion and creates a customer and a ticket with the REST API and with the MCP endpoint (checks M1 to M10, with 13 tools in M6). It also makes the sender rule of the helpdesk, sends a reply, and examines the email in Mailpit (check 049-S2). Then it examines the audit entry in the audit database and the event types in the event catalog. The check 026-S3 lists the 4 SLA policies. The check 026-S5 asks for the scope `helpdesk:sla_policy:write` with the client `smoke_helpdesk` (role `support_agent`). It passes if identity refuses the scope with `invalid_scope`, or if the token has no such scope. The checks 026-S1, 026-S2, and 026-S4 examine the web form (see "Web form in the helpdesk").

### Email replies

The helpdesk sends the reply of an agent to the customer by email, through the email service at `http://email:8080`. `compose.yaml` sets `HELPDESK_EMAIL__URL` and `HELPDESK_EMAIL__ALLOW_INSECURE_HTTP`, as for the other internal clients. The helpdesk does not start without `HELPDESK_EMAIL__URL` and `HELPDESK_EMAIL__FROM`. `HELPDESK_EMAIL__FROM` comes from `HELPDESK_EMAIL_FROM` in `.env`. The default is `support@example.com`. The domain `example.com` cannot send real mail, so set your own address. `HELPDESK_EMAIL__FROM_NAME` comes from `HELPDESK_EMAIL_FROM_NAME`. The default is `Support`.

The permission `helpdesk:ticket:reply` lets a principal send a reply. The role `support_agent` has it. The role `viewer` does not have it. The helpdesk client needs the role `email:sender` in `secrets/identity-clients.yaml`. Without it, each reply fails with a token error, and the helpdesk tries again until `HELPDESK_REPLIES__MAX_AGE` (2 hours).

The install makes no sender rule. An email admin makes it. Without the rule, each reply fails with the kind `sender_not_allowed`. Make the rule for the app `helpdesk` and the address `HELPDESK_EMAIL_FROM`. The helpdesk sends from one address only, so the rule has the kind `address`. Do not use the kind `domain` for the helpdesk. With a `domain` rule, a helpdesk token can send email from all addresses of the domain. The example uses the address `support@example.com`:

```sh
docker compose run --rm --no-deps -T email sender-rules create --app helpdesk --kind address --value support@example.com
```

The command prints `created <id>`, or `exists <id>` if the rule exists. Use `--no-deps` so that Compose does not check the dependencies again on a stack that runs. The command `sender-rules list --app helpdesk` shows the rules, and `sender-rules delete --id <id>` deletes one. If a command does not end, see "Troubleshooting: an email CLI command does not end". The second way is the email API with a token that has the scope `email:sender:write`:

```sh
curl -fsS -X POST http://<email host>:8080/v1/sender-rules \
  -H "Authorization: Bearer $EMAIL_ADMIN_TOKEN" -H "Content-Type: application/json" \
  -d '{"app":"helpdesk","kind":"address","value":"support@example.com"}'
```

The email service has no published port in the default install. For the API call, use a port forward, or run the call from a container in the network `services`.

The subject of a reply is `Re: <ticket subject> [#<number>]`. The token `[#<number>]` lets the inbound path find the ticket when a mail client drops the headers.

### Inbound email in the helpdesk

The helpdesk makes a ticket from an inbound email. The email service publishes the event `email.inbound.received`. The helpdesk consumes it from `events.stream:email` with the group `helpdesk`, reads the message with its own token (role `email:inbound_reader`), and makes a ticket or adds a message to a ticket. The inbound path is off when `HELPDESK_INBOUND_ADDRESSES` is empty. To turn it on, set `HELPDESK_INBOUND_ADDRESSES` in `.env` to the SES receiving addresses (see "Inbound email"), with a comma between the items. The email service must also have `EMAIL_INBOUND_ENABLED=true`. `scripts/check-compose.sh` shows a warning if only the helpdesk part is set. The helpdesk treats a sender as verified only when the DMARC verdict is `pass`.

The table gives each setting. A `.env` name of "None" means that Compose does not pass the setting, and the image default applies.

| `.env` name | Config name | Default | Rule |
| ----------- | ----------- | ------- | ---- |
| `HELPDESK_INBOUND_ADDRESSES` | `HELPDESK_INBOUND__ADDRESSES` | empty | A comma list of email addresses. An empty list turns the path off. |
| `HELPDESK_INBOUND_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `HELPDESK_INBOUND__MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | 20 | 1 to 1000. Lower it during a flood, then restart the helpdesk. |
| `HELPDESK_INBOUND_MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR` | `HELPDESK_INBOUND__MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR` | 200 | 1 to 100000. Lower it during a flood, then restart the helpdesk. |
| None | `HELPDESK_INBOUND__READ_TIMEOUT` | `60s` | `5s` to `5m`. |
| None | `HELPDESK_INBOUND__CLAIM_IDLE` | `10m` | 2 times `HELPDESK_INBOUND__READ_TIMEOUT` or more. |
| None | `HELPDESK_RETENTION__INBOUND_LOG__PERIOD` | `168h` | `72h` or more. |
| None | `HELPDESK_EMAIL__TIMEOUT` | `10s` | `1s` to `60s`. |
| None | `HELPDESK_REPLIES__POLL_INTERVAL` | `2s` | `100ms` to `1m`. |
| None | `HELPDESK_REPLIES__MAX_AGE` | `2h` | `10m` to `24h`. |
| None | `HELPDESK_REPLIES__LEASE` | `60s` | Larger than `HELPDESK_EMAIL__TIMEOUT`. |
| None | `HELPDESK_REPLIES__BATCH_SIZE` | 10 | 1 to 100. |

`scripts/check-compose.sh` (check 16) examines the 3 `.env` names of the first rows in `.env.example`.

The smoke test cannot receive real email, because it has no SES. It adds an `email.inbound.received` event with an unknown message ID to `events.stream:email`. It proves the stream ACL, the group, the role, and the token of the read path: the helpdesk reads the event, gets 404, and records the outcome `expired`. The audit entry of the email service has the result `invalid`.

### Helpdesk UI

The helpdesk image serves a web UI for support agents and viewers. The UI is at `<HELPDESK_PUBLIC_BASE_URL>/`. It logs in users through identity, with a public client and PKCE.

- Set `HELPDESK_PUBLIC_BASE_URL` in `.env`. Then make the public client with the value of that variable: `bash scripts/new-public-client.sh helpdesk-ui helpdesk <HELPDESK_PUBLIC_BASE_URL>` (see "Public clients"). `compose.yaml` sets `HELPDESK_UI__CLIENT_ID` to `helpdesk-ui`. The client ID in the clients file must be the same. Do not use another ID in the command, because the UI and identity then do not match and the login fails. If you must use another ID, change `HELPDESK_UI__CLIENT_ID` in `compose.yaml` to the same value.
- The redirect URI must be equal to `<HELPDESK_PUBLIC_BASE_URL>/auth/callback`. If you change `HELPDESK_PUBLIC_BASE_URL`, change the entry in the clients file and restart identity. Identity reads the clients file at the start only. The script refuses to add a client that exists. Delete the old `helpdesk-ui` entry from the clients file by hand and then run the script again. A loopback entry (`http://localhost:8081/auth/callback`) that stays in the clients file of a public install lets a local process on the machine of a user get a login code. Replace it, and then restart identity.
- `IDENTITY_ISSUER` must be a URL that the browser can open. The Content Security Policy of the UI allows `connect-src` to the helpdesk origin and the origin of the issuer.
- Give the role `helpdesk:support_agent`, `helpdesk:viewer`, or `helpdesk:admin` to a user with the command `docker compose exec identity /identity assign-role <email> helpdesk:<role>`. Run it after the service `helpdesk` is `healthy`. The second way is the operation `UserRoles_assign` of identity, with the token of an admin. The user must log in again after the change, because a token that was issued before the change does not have the new scopes. A user with no helpdesk role gets `invalid_scope` at the login. After an upgrade to the image `0.12.0`, no user has the role `helpdesk:admin`. Give it to the users who change the SLA policies.
- Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser to use the UI.
- Routes of the helpdesk port: the API is on `/v1/` and `/v1`. The MCP endpoint is `/mcp`. The MCP metadata is at `/.well-known/oauth-protected-resource/mcp`. The UI is on `/` and on all other paths. Other paths under `/.well-known/` give 404.
- A TLS reverse proxy must forward all paths of the `HELPDESK_PUBLIC_BASE_URL` origin to the helpdesk. If it forwards only `/v1/` and `/mcp`, the UI and `/auth/callback` do not work.
- The smoke test examines that the helpdesk serves the UI (checks UI1 to UI3), that identity gives the CORS header to the origin of the helpdesk (UI4), that identity accepts the authorization request of the UI with 6 helpdesk scopes, with `helpdesk:sla_policy:write` (UI5), and that the API and the well-known paths keep their behavior (UI6 to UI8). It does not run a browser. The browser tests of the helpdesk repository run the login.

### Web form in the helpdesk

The helpdesk image has a public web form. A person with no account sends a request, and the helpdesk makes a ticket with the channel `web`. The web form is off in `compose.yaml`. The override file `compose.webform.yaml` turns it on.

1. Make the challenge key. It must have 32 bytes or more. The helpdesk reads it with the user `65532`:

   ```sh
   openssl rand -base64 48 > secrets/helpdesk-webform-key
   sudo chown 65532:65532 secrets/helpdesk-webform-key
   chmod 0400 secrets/helpdesk-webform-key
   ```

   On Docker Desktop, use the mode `0444` for the file and the mode `0700` for the folder `secrets`.
2. Set `HELPDESK_WEBFORM_KEY_FILE=./secrets/helpdesk-webform-key` in `.env`. The key is a Compose secret `helpdesk_webform_key`. It is never an environment variable value, because `docker inspect` shows a value. All helpdesk instances must use the same key.
3. Start the helpdesk with the override file: `docker compose -f compose.yaml -f compose.webform.yaml up -d`. Use the same two `-f` options for each later `docker compose` command that changes the helpdesk. If you start with `compose.yaml` alone, the helpdesk starts again with the web form off.

The override file sets `HELPDESK_WEBFORM__ENABLED` to `true` and `HELPDESK_WEBFORM__CHALLENGE_KEY_FILE` to `/run/secrets/helpdesk_webform_key`. It maps 7 optional variables of `.env`. Each is empty by default, so the default of the image applies:

| Variable of `.env` | Variable of the image | Default | Range |
| ------------------ | --------------------- | ------- | ----- |
| `HELPDESK_WEBFORM_ALLOWED_ORIGINS` | `HELPDESK_WEBFORM__ALLOWED_ORIGINS` | empty | A comma list of origins |
| `HELPDESK_WEBFORM_CHALLENGE_MAX_NUMBER` | `HELPDESK_WEBFORM__CHALLENGE_MAX_NUMBER` | `100000` | `1000` to `10000000` |
| `HELPDESK_WEBFORM_CHALLENGE_TTL` | `HELPDESK_WEBFORM__CHALLENGE_TTL` | `10m` | `1m` to `1h` |
| `HELPDESK_WEBFORM_CHALLENGE_IP_LIMIT_PER_MINUTE` | `HELPDESK_WEBFORM__CHALLENGE_IP_LIMIT_PER_MINUTE` | `30` | `1` to `10000` |
| `HELPDESK_WEBFORM_SUBMIT_IP_LIMIT_PER_HOUR` | `HELPDESK_WEBFORM__SUBMIT_IP_LIMIT_PER_HOUR` | `10` | `1` to `10000` |
| `HELPDESK_WEBFORM_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `HELPDESK_WEBFORM__MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `5` | `1` to `1000` |
| `HELPDESK_WEBFORM_MAX_NEW_TICKETS_PER_HOUR` | `HELPDESK_WEBFORM__MAX_NEW_TICKETS_PER_HOUR` | `200` | `1` to `100000` |

- The hosted form is at `<HELPDESK_PUBLIC_BASE_URL>/support`. The 2 public operations are `POST /v1/public/web-form/challenges` and `POST /v1/public/web-form/submissions`. They need no token. With the web form off, they give 404.
- The page `/support` needs a secure context, because it uses `crypto.subtle`. `HELPDESK_PUBLIC_BASE_URL` must start with `https://`, or it must be a loopback address for a local install. On plain HTTP to another host, the page shows the text of 503.
- The TLS reverse proxy must set `X-Forwarded-For`. Set `HELPDESK_TRUSTED_PROXIES` to the addresses of the proxies. Without it, all visitors share the IP limits of the proxy address, and the global limit still applies.
- `HELPDESK_WEBFORM_ALLOWED_ORIGINS` is only for a form on another website. The hosted page is on the same origin and needs no CORS.
- The address of a request is not verified. A person can type any address. An agent must check a web request before a reply. The helpdesk sends no email after a request.
- To stop abuse, lower the limits, or start the helpdesk with `compose.yaml` alone. The 2 operations then give 404.
- The checks 17 and 18 of `scripts/check-compose.sh` examine the variables, the override file, and the base file. The smoke test starts the helpdesk with the override file (checks 026-S1 to 026-S4). It sets `HELPDESK_WEBFORM_CHALLENGE_MAX_NUMBER=1000` in `tests/smoke.env`, so the solve of the challenge in the shell is short.

## Email service

The service `email` sends email for the platform. It uses the image `ghcr.io/techorionai/constellation-email:0.7.0`, the database `email`, and the Valkey user `email`. It publishes no host port. The override file `compose.ses.yaml` publishes `${EMAIL_BIND:-127.0.0.1}:${EMAIL_PORT:-8082}` for the SES notification endpoint (see "SES provider"). Callers are in the network `services`. The service is also on the network `mail`, which it shares only with Mailpit. The admin port `9090` is not published.

The email domain has provider-independent ports. The variable `EMAIL_PROVIDER` selects the provider with config only. The default is `EMAIL_PROVIDER=smtp`. The providers are `smtp` and `ses`. A change of the provider is a change of config, not of code (see "Select the email provider"). `compose.yaml` requires no variable of one provider, so `docker compose config` works for both providers. The email service checks the variables of the selected provider at start and names a missing variable.

- The email service is a service client (see "Service clients"). Make its key with `bash scripts/new-service-client.sh email events:producer`. The role `events:producer` lets the service register its 7 event types.
- The audience of a token for the email service is `email`. A token of another audience gives 401. A token with too few scopes gives 403.
- The roles are `sender` (send a message, read the own messages, read templates), `viewer` (the read permissions, also `email:message:read_all`), and `admin` (all 10 permissions, also `email:inbound:read`). A principal with `email:message:read_all` reads the messages of all apps. Thus `viewer` and `admin` read the messages of all apps. Give a caller service the role `email:sender` only. The role `email:inbound_reader` is only for the helpdesk client. A principal with `email:inbound:read` reads all inbound email of the install, for all apps. The role `email:admin` has this permission. Give `email:admin` only to operators who can read all customer mail.
- Before a send, an admin must make a sender rule for the app of the caller and the domain of the `from` address, and the template if the send uses one. Without a sender rule, a send gives 422 `sender_not_allowed`.
- The email pool has 15 connections (`EMAIL_DATABASE__MAX_CONNS`): 10, 4 for the send workers, and 1 for the inbound concurrency. The rule is `10 + workers + inbound concurrency`. 15 is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change. The image defaults apply to the workers (4) and to the age limit of a message (`12h`).
- The email service has a send queue in Valkey. The queue uses one Lua script, so the user `email` needs `EVAL` and `EVALSHA`. `provision/valkey.sh` gives `+eval +evalsha` only to the names in `VALKEY_SCRIPTING_SERVICES`. Valkey checks each command and each key of the script against the ACL of the user, so the script cannot touch a key of another service. `-function` and the other `@scripting` commands stay refused. Each name in the list must be in `CONSTELLATION_SERVICES`. Otherwise the provisioner stops with an error. If `email` is in `CONSTELLATION_SERVICES`, it must also be in `VALKEY_SCRIPTING_SERVICES`. Otherwise the provisioner stops with an error, because the send queue would fail with `NOPERM` while the service shows healthy.

### SMTP variables

| `.env` name | Config name | Use |
| ----------- | ----------- | --- |
| `EMAIL_PROVIDER` | `EMAIL_PROVIDER` | The provider. Use `smtp`. |
| `EMAIL_SMTP_HOST` | `EMAIL_SMTP__HOST` | Host of the SMTP server. The value `change-me` is a placeholder. |
| `EMAIL_SMTP_PORT` | `EMAIL_SMTP__PORT` | Port of the SMTP server. |
| `EMAIL_SMTP_TLS` | `EMAIL_SMTP__TLS` | `starttls`, `implicit`, or `none`. |
| `EMAIL_SMTP_ALLOW_INSECURE` | `EMAIL_SMTP__ALLOW_INSECURE` | `true` is necessary for `none`. |
| `EMAIL_SMTP_USERNAME` | `EMAIL_SMTP__USERNAME` | User name. An empty value sends with no auth. |
| `EMAIL_SMTP_HELO_NAME` | `EMAIL_SMTP__HELO_NAME` | HELO name. An empty value gives the image default. |
| `EMAIL_SMTP_TIMEOUT` | `EMAIL_SMTP__TIMEOUT` | Time limit. The default is `30s`. |
| None | `EMAIL_SMTP__PASSWORD_SECRET` | The image default `smtp/password` is the name of the password in the secrets store. |

For a real SMTP server, use `EMAIL_SMTP_TLS=starttls` and port `587`, or `EMAIL_SMTP_TLS=implicit` and port `465`. The adapter sends the password with `PLAIN` and only on TLS. The image has the public CA certificates. A private CA is not supported in this release.

If you keep `EMAIL_SMTP_HOST=change-me`, the service starts, but it cannot connect. The log shows the reason `connection_failed`. Each send retries for approximately 2 hours and then fails with `attempts_exhausted`. Set the host before the first send.

### Select the email provider

The variable `EMAIL_PROVIDER` selects the provider. `compose.yaml` does not require the variables of the other provider, so `docker compose config` works with `EMAIL_PROVIDER=smtp` and no SES variable, and with `EMAIL_PROVIDER=ses` and no SMTP variable. The static check 11 tests both cases.

From `smtp` to `ses`:

1. Do the steps 1 to 3 of "AWS setup steps".
2. In `.env`, set `EMAIL_PROVIDER=ses`, `EMAIL_SES_REGION`, `EMAIL_SES_SNS_TOPIC_ARNS`, and `EMAIL_SES_CONFIGURATION_SET` if you use event publishing. Keep `EMAIL_BIND` on `127.0.0.1`. You can keep the SMTP values. The email service does not use them with the provider `ses`, and a switch back needs no new values.
3. For a static key only: set `EMAIL_SES_ACCESS_KEY_ID` and put the secret (see "SES provider").
4. Run `docker compose -f compose.yaml -f compose.ses.yaml up -d email`. The override file publishes the email port. Make sure that the service is healthy. To use the override file in each command, set `COMPOSE_FILE=compose.yaml:compose.ses.yaml` in your shell.
5. Do the steps 5 to 7 of "AWS setup steps". Step 5 sets `EMAIL_TRUSTED_PROXIES` and restarts the email service.

From `ses` to `smtp`:

1. Set `EMAIL_PROVIDER=smtp`. Make sure that the SMTP values are correct.
2. Run `docker compose up -d email`. Do not use the override file. The email service then has no published port.
3. Remove the proxy route and the SNS subscription.

After a switch to `smtp`, the notification endpoint gives 403 `notification_refused` to SNS. SNS retries and then drops the late notifications for the messages that SES sent. Thus these messages get no `delivered`, `bounced`, or `complained` state, and a bad address gets no automatic suppression. If this is important, wait for the SNS retry period before you remove the subscription.

### SES provider

With `EMAIL_PROVIDER=ses`, the email service sends through Amazon SES and gets the delivery, bounce, and complaint notifications from SNS. The service reads the SES variables only for this provider. The SES lines in `.env.example` are comments.

| `.env` name | Config name | Use |
| ----------- | ----------- | --- |
| `EMAIL_SES_REGION` | `EMAIL_SES__REGION` | The AWS region. Necessary. |
| `EMAIL_SES_CONFIGURATION_SET` | `EMAIL_SES__CONFIGURATION_SET` | The configuration set, if you use event publishing. |
| `EMAIL_SES_SNS_TOPIC_ARNS` | `EMAIL_SES__SNS__TOPIC_ARNS` | The SNS topic ARNs that the endpoint accepts, 1 to 10. Necessary. |
| `EMAIL_SES_MAX_MESSAGE_BYTES` | `EMAIL_SES__MAX_MESSAGE_BYTES` | The message size limit. The range is 4 MiB to 28 MiB. |
| `EMAIL_SES_SNS_MAX_AGE` | `EMAIL_SES__SNS__MAX_AGE` | The age limit of a notification. The range is 5 minutes to 24 hours. |
| `EMAIL_PROVIDER_NOTIFICATIONS_RETENTION` | `EMAIL_RETENTION__PROVIDER_NOTIFICATIONS__PERIOD` | The retention of stored notifications. It must be more than the age limit. Otherwise the service does not start. |
| `EMAIL_SES_ACCESS_KEY_ID` | `EMAIL_SES__ACCESS_KEY_ID` | The ID of a static key. An empty value gives the default AWS credential chain. |
| `EMAIL_TRUSTED_PROXIES` | `EMAIL_HTTP__TRUSTED_PROXIES` | The CIDR list of the reverse proxies. |
| None | `EMAIL_SES__SECRET_ACCESS_KEY_SECRET` | The image default `ses/secret-access-key` is the name of the secret key in the secrets store. |

`compose.yaml` does not pass `EMAIL_SES__ENDPOINT` and `EMAIL_SES__ALLOW_INSECURE`. They are for emulators only.

AWS credentials. Do not write an AWS credential in `compose.yaml`, `compose.ses.yaml`, or `.env.example`. Static check 10 stops `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, and `AWS_PROFILE` in these 3 files. Prefer an IAM role. On EC2, the instance metadata needs IMDSv2 with a hop limit of 2, because the container is in a bridge network.

Warning about the hop limit. With the hop limit 2, each container on the host can get the credentials of the instance role, not only the email service. A container with a flaw or a bad image can then call the SES operations that the role allows. Reduce the risk: give the role only `ses:SendEmail` and `ses:SendRawEmail`, with a `ses:FromAddress` condition where possible. Or block the address `169.254.169.254` for the other containers with a firewall rule on the host. Or use a static key from the secrets store, as the next paragraph shows. Run only images that you trust on this host. For a static key, set `EMAIL_SES_ACCESS_KEY_ID` in `.env`. Put the secret in the secrets store. Start the stack with `docker compose up -d` before this step. The command reads it from standard input:

```sh
docker compose run --rm -T email secrets put ses/secret-access-key < ses-secret-access-key.txt
rm ses-secret-access-key.txt
docker compose restart email
```

The adapter reads the secret only at start, so restart the service after each change.

IAM permission. Give the role or the user `ses:SendEmail` and `ses:SendRawEmail` on the ARN of the sender identity and on the ARN of the configuration set. See `https://docs.aws.amazon.com/ses/latest/dg/control-user-access.html`.

The notification endpoint. SNS must reach `POST /v1/provider-notifications/ses` over HTTPS. The override file `compose.ses.yaml` publishes the email port on `127.0.0.1`. Keep `EMAIL_BIND` on `127.0.0.1`. A TLS reverse proxy on the same host connects to `127.0.0.1`. If you set `EMAIL_BIND=0.0.0.0`, the email API is open to the network on plain HTTP, and Docker published ports go around host firewalls such as ufw. For a proxy in a container, attach the container to the network `services` and do not use the override file. Use a TLS reverse proxy of your own. Forward only this method and this path from the internet. Give no route to other paths and methods, because the other operations are for callers in the network. Set the body limit of the proxy to 512 KiB. The endpoint has no token. The service checks the signature of each notification and the topic ARN.

Use an exact match for the path. A prefix match also forwards the other provider keys. This nginx example forwards only the one path and the one method:

```nginx
location = /v1/provider-notifications/ses {
    limit_except POST { deny all; }
    client_max_body_size 512k;
    proxy_pass http://127.0.0.1:8082;
    proxy_set_header X-Forwarded-For $remote_addr;
}
location / { return 404; }
```

The directive `proxy_set_header X-Forwarded-For $remote_addr` replaces a value that the client sends. With Caddy, use a `handle` block for the exact path with the matcher `method POST` and `request_body { max_size 512KB }`, and a `respond 404` for all other paths.

Trusted proxies. Set `EMAIL_TRUSTED_PROXIES` to the /32 address of the proxy as the email service sees it. For a proxy on the host with the bind `127.0.0.1`, this is the gateway address of the network that the port mapping uses. Do not use the CIDR of the whole network, because a subnet CIDR trusts all containers on the network. The email service is on 2 networks (`services` and `mail`), so use the gateway of the correct network. Find the gateways with this command, and use `<gateway>/32`:

```sh
docker inspect --format '{{range $name, $net := .NetworkSettings.Networks}}{{$name}}={{$net.Gateway}} {{end}}' "$(docker compose ps -q email)"
```

Set `EMAIL_TRUSTED_PROXIES` only with the bind `127.0.0.1`. With another bind, each client connects from the gateway address and is then a trusted proxy. A client can then send a false `X-Forwarded-For` and get a new client address for each request. For a proxy in a container, use the /32 address of that container. Each trusted proxy must append the address of its peer to `X-Forwarded-For`. If you do not set it, the service sees the proxy address for all SNS requests. The service counts more than 5 refused requests in 10 seconds from one address and then gives 429. An attacker can then block all SNS deliveries.

#### AWS setup steps

1. Add the sender domain as an SES identity. Add the DKIM records. A new SES account is in the sandbox. It sends only to verified addresses until AWS gives production access. Ask for production access.
2. Make an SNS topic. Set its attribute `SignatureVersion` to `2`. Give the topic a policy that lets SES publish to it (`sns:Publish` for the service principal `ses.amazonaws.com` with the source account).
3. Give the IAM role or the IAM user the permission above.
4. Do the steps 2 to 4 of "From `smtp` to `ses`".
5. Add the proxy route. Find the gateway address (see "Trusted proxies"). Set `EMAIL_TRUSTED_PROXIES` in `.env`. The service reads the value only at start, so run `docker compose -f compose.yaml -f compose.ses.yaml up -d email` again. Make sure that the service is healthy before step 6.
6. Make an HTTPS subscription to `https://<public host>/v1/provider-notifications/ses`. The email service sends the subscription confirmation. Make sure that the subscription status is not `PendingConfirmation`. Set an SNS delivery retry policy for the subscription.
7. Select one notification form. Use a configuration set with an SNS event destination for `Delivery`, `Bounce`, and `Complaint`, or the identity notifications to the topic. Do not use the 2 forms.

The smoke test uses SMTP with Mailpit. It does not use AWS. It does not test SES receiving, because that needs a real AWS account (see "Inbound email"). It checks that the base install publishes no email port, that the override file `compose.ses.yaml` publishes the port on `127.0.0.1`, and that the notification endpoint gives 403 `notification_refused` when the provider is `smtp`.

### Inbound email

The email service can receive email through Amazon SES. It stores each raw message in PostgreSQL and publishes the event `email.inbound.received`. The service has no SMTP receiving adapter, so inbound email needs all of these:

- `EMAIL_PROVIDER=ses`.
- `EMAIL_INBOUND_ENABLED=true`.
- The override file `compose.ses.yaml` and the TLS reverse proxy of "SES provider".

Inbound email is off by default. An SMTP install needs no inbound variable and no SES variable. No inbound variable is required with `:?`. The inbound lines in `.env.example` are comments. If you set `EMAIL_INBOUND_ENABLED=true` with `EMAIL_PROVIDER=smtp`, the service starts and needs no S3 variable. It receives no message, because the provider `smtp` has no receiving path.

The inbound notices from SNS use the same path as the delivery notices: `POST /v1/provider-notifications/ses`. The proxy rule does not change. The read API (`/v1/inbound-messages`) stays on the network `services`. Do not forward it from the internet. The helpdesk reads the messages on the internal network.

| `.env` name | Config name | Use |
| ----------- | ----------- | --- |
| `EMAIL_INBOUND_ENABLED` | `EMAIL_INBOUND__ENABLED` | `true` turns inbound email on. An empty value gives the image default `false`. |
| `EMAIL_INBOUND_MAX_MESSAGE_BYTES` | `EMAIL_INBOUND__MAX_MESSAGE_BYTES` | The size limit of an inbound message. The range is 1 MiB to 40 MiB. An empty value gives 40 MiB. |
| `EMAIL_INBOUND_MESSAGES_RETENTION` | `EMAIL_RETENTION__INBOUND_MESSAGES__PERIOD` | The retention of inbound messages. The image default is `72h`. It must be more than `24h`. |
| `EMAIL_SES_INBOUND_S3_BUCKET` | `EMAIL_SES__INBOUND__S3_BUCKET` | The S3 bucket for the messages that SES stores. Necessary when inbound is on. |
| `EMAIL_SES_INBOUND_S3_PREFIX` | `EMAIL_SES__INBOUND__S3_PREFIX` | The key prefix in the bucket. It must agree with the S3 action of the receipt rule. |
| `EMAIL_SES_INBOUND_S3_REGION` | `EMAIL_SES__INBOUND__S3_REGION` | The region of the bucket. An empty value gives `EMAIL_SES__REGION`. |
| None | `EMAIL_INBOUND__CONCURRENCY` | The image default is 1 (range 1 to 8). |
| None | `EMAIL_INBOUND__POLL_INTERVAL` | The image default is `5s`. |
| None | `EMAIL_INBOUND__MAX_ATTEMPTS` | The image default is 10. |
| None | `EMAIL_INBOUND__MAX_AGE` | The image default is `24h` (range 1 h to 48 h). |
| None | `EMAIL_INBOUND__PROCESS_TIMEOUT` | The image default is `5m` (range 30 s to 15 min). |
| None | `EMAIL_INBOUND__ATTACHMENT_CONCURRENCY` | The image default is 4 (range 1 to 16). |
| None | `EMAIL_SES__INBOUND__S3_TIMEOUT` | The image default is `60s` (range 5 s to 300 s). It must be less than the process timeout. |
| None | `EMAIL_SES__INBOUND__S3_ENDPOINT` | For an emulator only. With no value, the S3 client uses the AWS S3 endpoint of the region. |

Compose does not pass the settings with the `.env` name "None". The image defaults apply. If you change `EMAIL_INBOUND__CONCURRENCY`, also change `EMAIL_DATABASE__MAX_CONNS` in `compose.yaml` to `10 + workers + inbound concurrency`. The service does not start with a smaller pool when inbound is on. The service also does not start if `EMAIL_INBOUND__MAX_AGE` (`24h`) is not less than the retention. Use `72h` for the retention (the image default).

Storage estimate. The database keeps each raw inbound message for the retention period. The estimate is the mail volume for 3 days times the average message size, plus the parsed parts. A message can have up to 40 MiB. The service has no limit on the total volume. For example, 100 messages of 39 MiB use about 3.8 GB for 3 days. Limit the volume at SES: use the recipient condition of the receipt rule (step 8), monitor the free disk space of the PostgreSQL volume, and set an alert. If the disk is small, lower `EMAIL_INBOUND_MAX_MESSAGE_BYTES` or the retention.

AWS setup steps for receiving. Do them in this order. The SNS subscription must exist before SES sends a notice. The bucket policy must exist before you save the receipt rule.

1. Make an S3 bucket for inbound mail only. Do not share it with other data. Turn on S3 Block Public Access and default encryption (SSE-S3 or SSE-KMS). Add a lifecycle rule that deletes objects after 3 days or more. Add a bucket policy statement that denies all requests with `aws:SecureTransport` `false`.
2. Add a bucket policy that permits `s3:PutObject` for the service principal `ses.amazonaws.com`, with the conditions `AWS:SourceAccount` and `AWS:SourceArn`. The resource is `arn:aws:s3:::<bucket>/<prefix>*`. The prefix must not be empty (for example `inbound/`).
3. Make an SNS topic with `SignatureVersion` `2`. Use a topic for inbound mail only. Give it a policy that permits `sns:Publish` for `ses.amazonaws.com` with the conditions `AWS:SourceAccount` and `AWS:SourceArn` (the ARN of the SES receipt rule set). Add no other `sns:Publish` permission. Then no other principal of the account can publish a forged notice. Each topic ARN must be in `EMAIL_SES_SNS_TOPIC_ARNS` (a maximum of 10).
4. Make the HTTPS subscription to `https://<public host>/v1/provider-notifications/ses`.
5. Set the topic ARN in `EMAIL_SES_SNS_TOPIC_ARNS`. Set `EMAIL_SES_INBOUND_S3_BUCKET`, `EMAIL_SES_INBOUND_S3_PREFIX`, and `EMAIL_INBOUND_ENABLED=true` in `.env`. Run `docker compose -f compose.yaml -f compose.ses.yaml up -d email`.
6. Give the IAM role of the service one statement: `s3:GetObject` on the resource `arn:aws:s3:::<bucket>/<prefix>*` only. Name the role of the service as the principal. Give no other S3 permission. The service reads any key that a notice names, so the grant limits what the service can read.
7. Verify the receiving domain in SES. Add the MX record of the SES receiving endpoint for the region.
8. Make the receipt rule. Set `ScanEnabled` to `true` (spam and virus scan). Set a recipient condition with the support addresses only. Add an S3 action (the bucket and the prefix) and the SNS topic. Do not set a KMS key on the S3 action. Without the scan, the service stores a message with the virus verdict `none` and publishes it. The service stops a message only for the verdict `fail`.

SES receiving is available only in some AWS regions. See `https://docs.aws.amazon.com/ses/latest/dg/regions.html` for the list. The bucket can be in another region (`EMAIL_SES_INBOUND_S3_REGION`).

Manual check with a real account: send a message to an address of the receiving domain. Make sure that the log of the email service shows no warning, the event `email.inbound.received` is in the event stream, and the message is in the read API. The smoke test does not do this check.

### Master key and SMTP password

The secrets store of the email service has the SMTP password. It is a Compose file secret `email_secrets_master_key` that reads the file `EMAIL_SECRETS_MASTER_KEY_FILE`. Set `EMAIL_SECRETS_MASTER_KEY_ID` to the ID of the key. Make the key and set the mode like the master key of identity (see "Master key"):

```sh
openssl rand -base64 32 > secrets/email-master-key
sudo chown 65532:65532 secrets/email-master-key && chmod 0400 secrets/email-master-key
```

On Docker Desktop, use `chmod 0444` on the file and keep the mode `0700` on the folder `secrets/`. Keep a copy of the file. The stored secrets are unreadable without it. Never put the key in `.env`.

If the SMTP server needs a login, set `EMAIL_SMTP_USERNAME` in `.env`. Then start the stack with `docker compose up -d`. Then put the password in the secrets store. The command reads the password from standard input, so it is not in the shell history or in the list of processes. `-T` gives the standard input to the command:

```sh
docker compose run --rm -T email secrets put smtp/password < smtp-password.txt
docker compose restart email
rm smtp-password.txt
```

The service reads the secret only at start, so restart it after each change. Remove the password file after the command. If `EMAIL_SMTP_USERNAME` is set and the secret does not exist, the service does not start.

The smoke test does not test an authenticated SMTP send. Mailpit in this install has no TLS, and the adapter sends the password only on TLS. Test this flow by hand with your SMTP server.

### Mailpit

Mailpit is an SMTP test server. It starts only with the profile `mailpit`. A production install sends through a real SMTP server and does not start Mailpit. To use Mailpit, set these values in `.env` and start the profile:

```txt
COMPOSE_PROFILES=mailpit
EMAIL_SMTP_HOST=mailpit
EMAIL_SMTP_PORT=1025
EMAIL_SMTP_TLS=none
EMAIL_SMTP_ALLOW_INSECURE=true
EMAIL_SMTP_USERNAME=
```

Open the UI at `http://127.0.0.1:8025` to see each email that the service sent. The UI and the API have no login, so keep `MAILPIT_BIND` on `127.0.0.1`. Mailpit is on the network `mail` only, so only the email service and the host port reach it. Mailpit does not check for a new version, so it makes no outbound request. Mailpit keeps its messages in memory and accepts mail for each recipient. Do not use it as a real mail server.

### Upgrade and smoke test

See "Upgrade from v0.10.0 to v0.11.0". The smoke test makes the clients `smoke_email` (role `email:sender`) and `smoke_email_admin` (role `email:admin`). The admin makes a sender rule and a template. The sender sends the template to Mailpit, and the test reads the message from the Mailpit API. Then it examines the audit entry, the 7 event types, the denied cases, the refusal of the inbound read API, the secrets store, and the logs (checks E1 to E16).

The checks 027-S1 to 027-S7 run the commands `assign-role` and `list-roles` of identity and `sender-rules create` and `sender-rules list` of the email service. They examine the output, the repeat of a command, the unknown role, and the invalid value. The check 027-S7 runs `sender-rules create --app pager` two times. Each email CLI call of the smoke test has the flag `--timeout 60s` and an outer limit of 120 seconds. The checks 068-S1 to 068-S8 run the command `identity invite` and examine the sender rule, the new invite, the email, the role, the second invite, the active user, the option `--print-link`, and the logs for the invite token. The email image of this release is `0.7.0` and the identity image is `0.13.0`.

### Troubleshooting: an email CLI command does not end

The commands `sender-rules` and `secrets` of the email service normally end in about 10 seconds on Docker Desktop. They run no migration and take no migration lock. They read the version of each migration set, and then they run the command. Each command has the flag `--timeout`. The default is `60s`. Put the flag after the subcommand and before the other flags and arguments, for example `sender-rules create --timeout 60s --app pager --kind address --value <address>`. The Go flag parser stops at the first argument that is not a flag. The command ends in the value of `--timeout` plus 2 seconds at most. A second Ctrl+C stops the process at once.

The command can give one of these errors:

1. `<subcommand>: time limit <d> passed while <step>.` The step is `connect`, `migration check: <set name>`, or `command`. A session of the database holds a lock, or the database does not answer. Do these steps:
   1. Run `docker compose ps email postgres`. Both services must be healthy.
   2. Look for a session that holds a lock on the table `sender_rules`. Run these queries:

      ```sh
      docker compose exec -T postgres psql -U postgres -d email -c "SELECT pid, state, wait_event_type, left(query, 80) AS query FROM pg_stat_activity WHERE datname = 'email'"
      docker compose exec -T postgres psql -U postgres -d email -c "SELECT l.pid, l.mode, l.granted, c.relname FROM pg_locks l JOIN pg_class c ON c.oid = l.relation WHERE c.relname = 'sender_rules'"
      ```
   3. End the session that holds the lock. Then run the command again.
2. `migration set <set> is not current. Start the email service first`: the email service did not run the migrations of this version. Run `docker compose up -d email` and wait until it is healthy. Then run the command again. This error is normal on a new database before the first start of the email service.
3. `migration set <set> has a dirty version <v>`: a migration stopped in the middle. Read `docker compose logs email` of the last start. See "A migration set has a dirty version" in [docs/operations.md of constellation-email at the tag v0.7.0](https://github.com/techorionai/constellation-email/blob/v0.7.0/docs/operations.md). The section "A CLI command does not end" in the same file gives more data.

If a command still does not end after the steps above, the cause can be outside the email binary, for example a stalled `docker compose run` on Docker Desktop. Restart Docker Desktop, or use the email API as the second way (see "Email replies").

## Pager service

The pager receives alerts from Grafana and from services, groups them, and tracks the acknowledge and resolve steps. The image is `ghcr.io/techorionai/constellation-pager:0.2.0`. The service has no published port (the callers are in the Compose networks). To reach the API from the host, use a port forward.

- Make the client key with `bash scripts/new-service-client.sh pager events:producer email:sender`. The role `email:sender` lets the pager send email with its own token. Set `PAGER_CLIENT_KEY_FILE` and `PAGER_CLIENT_KEY_ID` in `.env`. Make the clients of the callers with the roles `pager:reporter`, `pager:responder`, `pager:viewer`, or `pager:admin`. Restart identity after you change the clients file.
- Set `PAGER_DB_PASSWORD`, `PAGER_DB_PASSWORD_URLENCODED`, and `PAGER_VALKEY_PASSWORD` in `.env`. Add `pager` to `CONSTELLATION_SERVICES`. The pool limit is 14 connections for the service (see "Pool size"). `POSTGRES_MAX_CONNECTIONS` is 350 for 6 services with the limit 50. Raise it when you add a service.
- The secrets store of the pager needs a master key (see "Master key and channels"). The pager does not start without it.
- The pager sends email through the email service and sends webhooks to the receivers of the channels. See "Email channels" and "Webhook channels".
- The pager sets the age limit of its audit stream with `AUDIT_STREAM_RETENTION` (see "Audit stream retention").

### Master key and channels

The pager keeps the URL and the signing secret of each webhook channel in its secrets store, wrapped with a master key. The key is the Compose file secret `pager_secrets_master_key`. It reads the file `PAGER_SECRETS_MASTER_KEY_FILE`. Set `PAGER_SECRETS_MASTER_KEY_ID` to the ID of the key. `docker compose config` stops with a message if one of them is not set. Make the key and set the mode like the master key of the events service:

```sh
openssl rand -base64 32 > secrets/pager-master-key
sudo chown 65532:65532 secrets/pager-master-key && chmod 0400 secrets/pager-master-key
```

On Docker Desktop, use `chmod 0444` on the file and keep the mode `0700` on the folder `secrets/`. Keep a copy of the file in a safe place. A lost key makes all stored channel URLs and signing secrets unreadable. Never put the key in `.env` or in the repository. The container `pager-import-grafana-source` also mounts the secret, because it has the same environment as the pager.

### Email channels

The pager sends email through the email service at `http://email:8080`. `compose.yaml` sets `PAGER_EMAIL__URL` and `PAGER_EMAIL__ALLOW_INSECURE_HTTP`, as for the other internal clients. The pager does not start without `PAGER_EMAIL__URL` and `PAGER_EMAIL__FROM`. `PAGER_EMAIL__FROM` comes from `PAGER_EMAIL_FROM` in `.env`. The default is `pager@example.com`. The domain `example.com` cannot send real mail, so set your own address.

The install makes no sender rule. A sender rule allows a real address, so an email admin makes it. Without the rule, each email send fails with `permanent_rejection` and the kind `sender_not_allowed`. Make the rule for the app `pager` and the address `PAGER_EMAIL_FROM`. The pager sends from one address only, so the rule has the kind `address`. Do not use the kind `domain` for the pager. With a `domain` rule, a pager token can send email from all addresses of the domain. The example uses the address `pager@example.com`:

```sh
docker compose run --rm --no-deps -T email sender-rules create --app pager --kind address --value pager@example.com
```

The command prints `created <id>`, or `exists <id>` if the rule exists. Use `--no-deps` so that Compose does not check the dependencies again on a stack that runs. If a command does not end, see "Troubleshooting: an email CLI command does not end". The second way is the email API with a token that has the scope `email:sender:write`:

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

The create of a `generic` channel gives the signing secret one time. Keep it in the receiver at once. Then call `POST /v1/notification-channels/{id}/test` to send a test notification. The result is in the log of the channel (`GET /v1/notification-channels/{id}/notifications`). A channel can be a different kind of receiver, so read the pager docs `outputs.md` for the formats and the results.

### Pool size

`PAGER_DATABASE__MAX_CONNS` is 14. The value is 10 (the image default) plus 4 (the default of `PAGER_WORKER__CONCURRENCY`). The pager needs 10 plus the concurrency or more. A change of `PAGER_WORKER__CONCURRENCY` needs a change of this value in `compose.yaml`. If the pool is too small, the pager can stop. 14 is less than `SERVICE_DB_CONNECTION_LIMIT` (50), so `POSTGRES_MAX_CONNECTIONS` does not change. The other new settings (`PAGER_EMAIL__FROM_NAME`, `PAGER_EMAIL__TIMEOUT`, `PAGER_WORKER__MAX_AGE`, and `PAGER_RETENTION__TEST_NOTIFICATIONS__PERIOD`) use the image defaults.

### Intake token of Grafana

Grafana sends its alerts to `http://pager:8080/v1/intake/grafana` with a static intake token. The token is the Compose file secret `pager_grafana_token`. `PAGER_GRAFANA_TOKEN_FILE` in `.env` gives the path of the file. Do not put the token in `.env` or in `environment`. A value in `environment` shows in `docker inspect`.

1. Make the file as the install steps say. The token has the form `pgi_` and 43 characters of `A-Z`, `a-z`, `0-9`, `-`, and `_`.
2. Set the owner and the mode of the file. 2 users read it: the pager user (UID 65532) and the Grafana user (UID 472, GID 0). On Linux, run `sudo chown 65532:0 secrets/pager-grafana-token` and `chmod 0440 secrets/pager-grafana-token`. On Docker Desktop, run `chmod 0444` on the file and `chmod 0700` on the folder `secrets/`. The mode `0400` with the owner `65532:65532` that the key files use stops Grafana from reading the file.
3. The one-shot container `pager-import-grafana-source` runs `pager alert-sources import` with the file. It makes the alert source `grafana` in the pager database, or it changes its token. The command is idempotent. The command loads the full config of the pager before it connects to the database. Thus the job has the same environment as the pager (the YAML anchor `pager-environment`) and the secret `pager_client_key`. The job does not call identity, events, or Valkey. The pager and Grafana start after it exits with 0.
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

## Audit stream retention

Identity, events, the helpdesk, the email service, and the pager trim their audit stream by age. `compose.yaml` sets `IDENTITY_RETENTION__AUDIT_STREAM__PERIOD`, `EVENTS_RETENTION__AUDIT_STREAM__PERIOD`, `HELPDESK_RETENTION__AUDIT_STREAM__PERIOD`, `EMAIL_RETENTION__AUDIT_STREAM__PERIOD`, and `PAGER_RETENTION__AUDIT_STREAM__PERIOD` to `AUDIT_STREAM_RETENTION`. The default is `24h`. The image default is `168h`.

- The trim also deletes entries that the audit service did not read. If the audit service stops for longer than the period, the platform loses audit entries without a sign. Set `AUDIT_STREAM_RETENTION` to a value that is longer than the longest stop of the audit service. After a stop, examine the audit service and make it read the streams before the period ends.
- A short period keeps the streams small. Identity writes a `denied` audit entry for each failed request to `/oauth/token`. An unauthenticated caller can make these entries. Identity `0.9.0` and later limit them with four buckets. A request of an unauthenticated caller goes through `token_denied` (30 in 1 minute for each IP), `token_denied_daily` (1000 in 24 hours for each IP), and `token_denied_global` (100000 in 24 hours). A request of a client that authenticated goes through `token_denied` and `token_denied_client` (600 in 1 hour for each client ID). The counter `identity.audit.denied_dropped` counts the dropped entries, with the `reason` values `rate_limit_token_denied`, `rate_limit_token_denied_daily`, `rate_limit_token_denied_global`, `rate_limit_token_denied_client`, `rate_limit_admin_denied`, `rate_limit_admin_denied_daily`, and `fallback_limit`. Watch it in Grafana. An attacker can use up the global bucket and stop the denied token entries of unauthenticated callers for 24 hours. The denied token entries of authenticated clients still pass. Behind a proxy without `IDENTITY_TRUSTED_PROXIES`, all clients share one `token_denied` bucket. See "Valkey" for the sizing rules.
- The outbox tables of identity and events keep their image default of `168h`. A row that is not published stays.

## Audit stream ACL

The text of the selectors is from `constellation-platform-go` `v0.9.0` and decision D12 of `constellation-platform-go#29`. The trusted set `audit.apps` lists the audit apps. Only `provision-valkey` writes it, as the admin user. It registers each name of `CONSTELLATION_SERVICES` and deletes the other names. A producer cannot write `audit.apps`. The reader lists it with `SSCAN` and has no write command. No selector has `+srem`.

`provision-valkey` gives each Valkey user one selector to write audit entries. `(~audit.stream:<svc> +xadd +xtrim)` lets a service write and trim only its own audit stream. It is the same as `AuditProducerSelectors(app)`. No selector gives access to the old set `audit.streams`.

Only the user that `AUDIT_STREAM_READER` names also gets two reader selectors. The default is `audit`.

- `(~audit.stream:* +xreadgroup +xack +xautoclaim +xpending +xinfo|groups +xinfo|stream +xinfo|consumers +xgroup|create +xgroup|createconsumer +xgroup|delconsumer +xrange)` lets the reader read and acknowledge entries on each audit stream.
- `(~audit.apps +sscan)` lets the reader list the trusted set with `SSCAN`. The ACL does not allow `SMEMBERS`.

`AUDIT_STREAM_READER` must be in `CONSTELLATION_SERVICES` and must follow the name rule. `provision/valkey.sh` checks this before it changes anything. A service that is not the reader cannot read an audit stream or list the set.

Limits: a producer cannot add a name to `audit.apps`. No producer can write `audit.streams`, so a producer cannot use Valkey memory through that set. An older set `audit.streams` can stay in Valkey after the upgrade to `v0.6.0`. See "Upgrade from v0.5.0 to v0.6.0" for the optional delete. The ACL cannot isolate consumer groups on the audit streams, as on the event streams.

An existing install gets the selectors after `docker compose run --rm provision-valkey`.

## Service clients

A platform service that gets tokens from identity needs a client entry in the clients file of identity and a private key. The script `scripts/new-service-client.sh` makes both.

```sh
bash scripts/new-service-client.sh [--secrets-dir DIR] [--clients-file FILE] [--kid KID] [--rotate] <svc> [role ...]
```

- `<svc>` is the name of the service. The script refuses the name `identity` and each name that `provision/valkey.sh` refuses.
- A role has the form `<app>:<role>`, for example `events:producer`.
- The script makes an EC P-256 private key (PKCS #8 PEM) as `<secrets dir>/<svc>-client-key.pem` with the mode `0400`. It does not overwrite a key file. The default key ID is `<svc>-1`. `--kid` sets another ID.
- The script computes the public JWK and adds the client entry to the clients file. The default clients file is `./secrets/identity-clients.yaml`. `--clients-file` sets another path. The script does not read `.env`. If `IDENTITY_CLIENTS_PATH` has another value, give the same path with `--clients-file`.
- The rules of the clients file are in `scripts/lib/clients-file.sh`. The clients file can be in one of three forms: no file, a file with the line `clients: []`, or a file with the line `clients:` and block list entries that start with `  - id: `. The script refuses each other form, for example a flow list, and changes nothing. It refuses a client `id` that exists. The script writes a temporary file in the same folder and renames it, so the change is atomic. The mode of the clients file is `0644`. The file has public keys only.
- Run the script before `docker compose up -d`. Compose mounts the clients file with `create_host_path: false`. If the file does not exist, Docker refuses the mount and makes no directory. Docker Desktop on Windows can make a directory at the missing path and ignore this option. Identity then stops with the error "is a directory". Remove the directory and run the script.
- The script prints the next steps. They are the key owner, the two variables of the service in `.env` (`<SVC>_CLIENT_KEY_FILE` and `<SVC>_CLIENT_KEY_ID`), and a restart of identity.

Key owner and mode: the container user has the UID 65532. A Compose file secret keeps the owner and the mode of the host file. On Linux, run `sudo chown 65532:65532 secrets/<svc>-client-key.pem`. The script does not use `sudo`. On Docker Desktop, where you cannot change the owner, use `chmod 0444` on the key file. Keep the mode `0700` on the folder `secrets/`. That mode is then the only control. The script stops if the folder has a permission for group or other.

Rotation of a key:

1. Run `bash scripts/new-service-client.sh --rotate --kid <svc>-2 <svc>`. The script makes the key file `<svc>-client-key-<svc>-2.pem` and prints a `keys` entry. It does not change the clients file.
2. Add the printed entry to the `keys` of the client in the clients file. Restart identity.
3. Set the new key file and the new key ID in `.env`. Restart the service.
4. Delete the old key entry from the clients file. Restart identity.

Backup: keep a copy of the folder `secrets/`. It has the master key of identity, the client keys, and the clients file.

## Public clients

A browser app that logs in a person needs a public client in the clients file of identity. A public client has no key and no roles. The script `scripts/new-public-client.sh` adds the entry.

```sh
bash scripts/new-public-client.sh [--clients-file FILE] <id> <app> <base-url>
```

- `<id>` is the client ID, for example `helpdesk-ui`. `<app>` is the app name, for example `helpdesk`. `<base-url>` is the public base URL of the app.
- The script adds this entry. The redirect URI is the only URI that identity accepts for the login. The match is exact.

  ```yaml
    - id: helpdesk-ui
      app: helpdesk
      type: public
      name: helpdesk UI
      redirect_uris:
        - http://localhost:8081/auth/callback
      post_logout_redirect_uris:
        - http://localhost:8081/
  ```

- The base URL has the same rule as `HELPDESK_PUBLIC_BASE_URL`: `http` or `https`, a host, an optional port, no path, no `/` at the end, no query, and no user info. The script accepts an `http` URL for `localhost`, `127.0.0.1`, and `[::1]` only.
- The script uses the rules of the clients file of "Service clients" (`scripts/lib/clients-file.sh`): the 3 forms of the file, a refusal of an ID that exists, an atomic write, and the mode `0644`. The default clients file is `./secrets/identity-clients.yaml`.
- Identity uses the origins of the redirect URIs of the enabled public clients as the CORS origins of `/oauth/token`, `/oauth/revoke`, and `/oauth/userinfo`.
- Run the script before `docker compose up -d`, or restart identity after it.

## Provisioning

`CONSTELLATION_SERVICES` has the service names, for example `identity,audit`. A name matches `^[a-z][a-z0-9_]{0,31}$`. The names `default`, `public`, `postgres`, `template0`, `template1`, `backup`, and each name that starts with `pg_` are reserved. For each name `<svc>`, `.env` has `<SVC>_DB_PASSWORD` and `<SVC>_VALKEY_PASSWORD` (upper case).

Two one-shot services make the objects. They are idempotent. A second run gives the same result.

- `provision-postgres` makes the role `<svc>` and the database `<svc>` with the role as owner. It removes the `CONNECT` permission of `PUBLIC` and gives it to the role. A service cannot connect to the database of another service. The script also removes `CONNECT` and `TEMP` of `PUBLIC` on the databases `postgres` and `template1`, and it sets `CONNECTION LIMIT` of each role to `SERVICE_DB_CONNECTION_LIMIT`. It also makes the read-only role `backup` for the backup job (see "Backup and restore"). It checks `BACKUP_DB_PASSWORD` like the other passwords, before it changes anything.
- `provision-valkey` makes the ACL user `<svc>`. The user can use the keys `<svc>:*` and the commands `+@all -@admin -@dangerous -@scripting -function -scan -randomkey -dbsize -memory`. A service in `VALKEY_SCRIPTING_SERVICES` also gets `+eval +evalsha` (see "Email service"). Valkey does not filter `SCAN`, `RANDOMKEY`, `DBSIZE`, and `MEMORY` by key pattern, so they would show the key names of other services. A script (`EVAL`) can block Valkey for all services, so only the services in `VALKEY_SCRIPTING_SERVICES` can run one. The risk is accepted for the email service: a script of the email user that loops for ever makes Valkey answer `BUSY` to all users after 5 seconds, and the user `email` cannot stop it. To recover, run `SCRIPT KILL` with the admin user. If the script wrote a key, `SCRIPT KILL` gives `UNKILLABLE`. Then run `SHUTDOWN NOSAVE` with the admin user and start Valkey again. Valkey loses the writes after the last save. An attacker needs the Valkey password of the email service or code execution in its container. Each user also has the selectors for the event streams (see "Event stream ACL") and one selector for the audit streams (see "Audit stream ACL"). The reader user has two more. The script registers each service in the set `audit.apps` (see "Audit stream ACL"). The script saves the users to the ACL file in the `valkey-data` volume, so they stay after a restart. The ACL file has the SHA-256 hash of each password, not the password. When you delete a name from `CONSTELLATION_SERVICES`, `provision-valkey` deletes it from `audit.apps`. The ACL user of the name stays.

The scripts do not print passwords, and they do not put passwords on a command line. The scripts reject the placeholder `change-me`, a password with fewer than 12 characters, and a Valkey password with white space, before they change anything. Services connect to PostgreSQL directly. Do not put a pooler in transaction mode between them, because it breaks the advisory locks of the migrations.

## Add a service

1. Add the name to `CONSTELLATION_SERVICES` in `.env`.
2. Add `<SVC>_DB_PASSWORD` and `<SVC>_VALKEY_PASSWORD` to `.env`.
3. If the service gets tokens from identity, run `bash scripts/new-service-client.sh <svc> [role ...]` and follow the steps that it prints (see "Service clients").
4. Add a service block to `compose.yaml` (the template below). The `events` block is an example of a service client.
5. A new service gets 3 selectors: two for event streams and one for audit streams. A custom producer must use `constellation-platform-go` `v0.9.0` or later. An older producer logs a warning for each `SADD audit.streams`, because no user can write that set. `provision-valkey` registers the new service in `audit.apps`. The audit service does not find a service that is not registered, so run `provision-valkey` before the service starts. Only the user that `AUDIT_STREAM_READER` names reads audit streams. Do not name a new service as the reader.
6. Run the provisioning services: `docker compose run --rm provision-postgres` and `docker compose run --rm provision-valkey`. Then run `docker compose up -d`. Use `docker compose run --rm` because `docker compose up -d` does not start an exited one-shot container again when its configuration did not change.

Template for a service `identity`. Use the exact version tag of the image in place of `<version>` (for example `0.1.0`). Replace `identity` and `IDENTITY` with the name of the service. URL-encode the password in `DATABASE__URL`. A platform service joins the `services` network only. Add the same hardening as the base services.

```yaml
  identity:
    image: ghcr.io/techorionai/constellation-identity:<version>
    restart: unless-stopped
    depends_on:
      provision-postgres:
        condition: service_completed_successfully
      provision-valkey:
        condition: service_completed_successfully
      otel-collector:
        condition: service_started
    environment:
      IDENTITY_DATABASE__URL: postgres://identity:${IDENTITY_DB_PASSWORD_URLENCODED}@postgres:5432/identity?sslmode=disable
      IDENTITY_DATABASE__NAME: identity
      IDENTITY_VALKEY__ADDRESS: valkey:6379
      IDENTITY_VALKEY__USERNAME: identity
      IDENTITY_VALKEY__PASSWORD: ${IDENTITY_VALKEY_PASSWORD}
      IDENTITY_VALKEY__KEY_PREFIX: identity
      OTEL_EXPORTER_OTLP_ENDPOINT: http://otel-collector:4318
    security_opt:
      - no-new-privileges:true
    cap_drop:
      - ALL
    networks:
      - services
```

Values for a service that calls identity. Add the lines that the service needs to its `environment`. Replace `<SVC>` with the upper case name of the service.

```yaml
      # A service that gets tokens with auth/clientcred of platform-go.
      <SVC>_CLIENT__ISSUER: ${IDENTITY_ISSUER}
      <SVC>_CLIENT__TOKEN_URL: http://identity:8080/oauth/token
      # Local Compose only. The issuer and the token URL use http here. In production, both use https and this stays false.
      <SVC>_CLIENT__ALLOW_INSECURE_HTTP: "true"
      # A service that calls the identity API with clients/identity of platform-go.
      <SVC>_IDENTITY__URL: http://identity:8080
      # Local Compose only. In production, the URL uses https and this stays false.
      <SVC>_IDENTITY__ALLOW_INSECURE_HTTP: "true"
      # A service that verifies tokens with auth/jwt of platform-go.
      <SVC>_AUTH__ISSUER: ${IDENTITY_ISSUER}
      <SVC>_AUTH__JWKS_URL: http://identity:8080/.well-known/jwks.json
      # The audience of the service. Use the name of the service. Never use "identity".
      <SVC>_AUTH__AUDIENCE: <svc>
      # Local Compose only. The issuer and the JWKS URL use http here. In production, both use https and this stays false.
      <SVC>_AUTH__ALLOW_INSECURE_HTTP: "true"
      # Client values for auth/clientcred. The ID and the key ID come from the entry of the service in clients.yaml.
      <SVC>_CLIENT__ID: <client id>
      <SVC>_CLIENT__KEY_ID: <key id>
      <SVC>_CLIENT__PRIVATE_KEY_FILE: /run/secrets/<svc>_client_key
```

Give the private key of the client as a Compose secret. Never put the key in `.env` or in an `environment` value, because `docker inspect` shows it. Add this to the service block and to the top level of `compose.yaml`. Keep the key file in the folder `secrets/` with the owner `65532:65532` and the mode `0400` (see "Service clients"):

```yaml
    # In the service block:
    secrets:
      - <svc>_client_key

# At the top level:
secrets:
  <svc>_client_key:
    file: ./secrets/<svc>-client-key.pem
```

Each of the three `ALLOW_INSECURE_HTTP` options is necessary in local Compose. The libraries return an error at the start if a URL does not use `https` and the option is not `true`. The libraries do not follow redirects. The `identity` service does not need these options. It sets its own option from the loopback rule of `IDENTITY_ISSUER`. A client assertion for identity has the issuer `IDENTITY_ISSUER` as `aud`, and not the token URL.

Add `IDENTITY_DB_PASSWORD_URLENCODED` to `.env` with the URL-encoded form of `IDENTITY_DB_PASSWORD`.

The internal network has no TLS. With `sslmode=disable`, `constellation-platform-go` writes a `warn` log record at each start. The warning is expected on the internal network.

## Valkey

Valkey runs with AOF (`appendonly yes`) and `maxmemory-policy noeviction`. Streams must not lose events. When the memory is full, write commands return an error and Valkey does not remove keys. Set `VALKEY_MAXMEMORY` to a value that fits your data.

Persistence settings of Valkey:

| Setting | Value | Reason |
| ------- | ----- | ------ |
| `appendonly` | `yes` | The AOF is the only persistence method. The event streams, the audit streams, and the email queue stay after a restart. |
| `save` | `""` | No RDB save points. A snapshot adds a fork and a second large write on the same disk. The AOF uses the RDB preamble, so a restart stays fast. |
| `appendfsync` | `everysec` | Valkey calls fsync one time each second. |
| `no-appendfsync-on-rewrite` | `yes` | Valkey does not call fsync while an AOF rewrite runs. This keeps the main thread free when the disk is busy. |
| `latency-monitor-threshold` | `100` | Valkey records each event of 100 ms or more. Read the events with `LATENCY LATEST` and `LATENCY DOCTOR`. |

A container restart loses no data, because the data is in the page cache of the host. A crash of the host during an AOF rewrite loses the Valkey writes of the time that the rewrite runs. For a large dataset this time can be longer than 30 seconds. Valkey data is not durable business data. All durable data is in PostgreSQL, and the outbox in PostgreSQL keeps the events that are not published.

### Troubleshooting: identity gives 503 with `identity.rate_limit.unavailable`

Identity gives each Valkey call a limit of 2 seconds. The bucket `oauth_public` fails closed. If the main thread of Valkey stops for more than 2 seconds, `GET /oauth/authorize` gives 503 "Service not available". The identity log has `identity.rate_limit.unavailable` and `count request: context deadline exceeded`. The usual cause is a busy disk. The AOF `write()` blocks the main thread of Valkey. Do these steps:

1. Read the latency events. Use the admin password:

   ```sh
   docker compose exec -e REDISCLI_AUTH="$VALKEY_ADMIN_PASSWORD" valkey valkey-cli LATENCY LATEST
   docker compose exec -e REDISCLI_AUTH="$VALKEY_ADMIN_PASSWORD" valkey valkey-cli LATENCY DOCTOR
   ```

   An event `aof-write` or `aof-fsync-always` of 2000 ms or more is the cause.
2. Look for the text "Asynchronous AOF fsync is taking too long" in `docker compose logs valkey`. The text shows that the disk is busy.
3. If the disk is slow or busy, move the Docker data directory to a faster disk. Do not run other jobs with heavy disk writes on the same disk.
4. Do not increase the limit of identity at this time. A longer limit hides the stall and keeps the page waiting.

Known limit on a slow or busy disk: the Valkey settings of this repository reduce the stalls, but they do not stop all of them. On a slow or busy disk, for example Docker Desktop on Windows, a Valkey write can stall for more than the identity Valkey call limit of 2000 ms. Then a rare 503 at `/oauth/authorize` is possible. On a Linux host with a normal disk, the 503 does not occur. Use a faster disk, or a separate disk, for the `valkey-data` volume. Roadmap item R44 is the follow-up. R44 makes the Valkey call limit of identity longer and configurable with an environment variable.

Sizing rules for `VALKEY_MAXMEMORY`:

- Valkey holds the event streams, the audit streams, the login counters, the authorization codes, and the rate limit keys. When the memory is full, all writes of all services fail.
- Audit streams: plan for the audit entries of `AUDIT_STREAM_RETENTION` (see "Audit stream retention"). A denied token entry is approximately 1 KB. Identity `0.9.1` limits them. Denied token entries: approximately `(R / 24 + 1) x TOKEN_DENIED_GLOBAL limit x 1 KB`. `R` is the longer of `AUDIT_STREAM_RETENTION` and the longest stop of the audit service, in hours. With the default limit 100000 and `R` = 24, this is approximately 200 MB. Add approximately `(R / 24 + 1) x 14400 x 1 KB` (approximately 14 MB for `R` = 24) for each registered client, for the bucket `token_denied_client`. Add approximately 4800 denied login entries (approximately 5 MB) for each IP that you expect in 24 hours. Add approximately 2 MB of rate limit keys for each IPv6 /48 prefix. When the rate limits are off, the denied token bound is for each replica. Add a rate limit in the reverse proxy. When the memory is full, `provision-valkey` cannot register a new service.
- Use the longer of `AUDIT_STREAM_RETENTION` and the longest stop of the audit service. Do not make it shorter to save memory.
- Add the memory of the event streams and the other keys. Then add at least 25 percent of free memory. The AOF rewrite also needs memory.
- Watch `used_memory` and `maxmemory` in the metrics. Raise `VALKEY_MAXMEMORY` before `used_memory` is at 80 percent of it.

`valkey-server` does not run as root. A first start with an empty `valkey-data` volume writes the ACL file with the `default` user and the SHA-256 hash of `VALKEY_ADMIN_PASSWORD`. A later start does not change the file. `provision-valkey` always runs `ACL SAVE`, also with no service, so an old ACL file with a plain text password changes to a hash.

## Change an admin password

PostgreSQL, Valkey, and Grafana read the admin password at the first start of an empty volume only. A change of the value in `.env` alone has no effect. Use these steps, and then change the value in `.env`.

- PostgreSQL: `docker compose exec postgres psql -U postgres -c "ALTER ROLE postgres PASSWORD '<new>'"`.
- Valkey: `docker compose exec -e REDISCLI_AUTH=<old> valkey valkey-cli ACL SETUSER default '><new>'`. Then run `ACL SAVE` the same way. Then remove the old password with `ACL SETUSER default '<old'`, where `old` is the old password.
- Grafana: `docker compose exec grafana grafana cli admin reset-admin-password <new>`.

To change the password of a service, change the two values in `.env` and run both provisioning services again (see "Add a service", step 5). Then restart the service.

## Backup and restore

The service `backup` runs the backup CLI of `constellation-backup` (image `ghcr.io/techorionai/constellation-backup:0.2.0`) with the command `schedule`. Docker Compose has no cron, so the CLI starts the runs. Each run makes an encrypted backup of all service databases and keeps the newest `BACKUP_KEEP` complete sets in the volume `backup-data`. The config file is `config/backup.yaml`. It has `discover: true`, so a new service is in the backup with no change.

The role `backup` does the backup. `provision-postgres` makes it with the membership in `pg_read_all_data`, the connection limit 5, and `CONNECT` on the database `postgres` and on each service database. The script removes `TEMP` of `PUBLIC` on each service database, so the role cannot make temporary tables. The role can read data. It cannot change data or make objects. The membership in `pg_read_all_data` also lets the role read the password hashes in `pg_authid`, so a person who gets `BACKUP_DB_PASSWORD` can try to crack the hashes of the admin role and of the service roles offline. Use long random passwords for the admin role and for each service role, and keep `.env` and the output of `docker inspect` private. Its password is `BACKUP_DB_PASSWORD`. The script checks the password like the other passwords, before it changes anything. The name `backup` is reserved, so it is not a service name.

Valkey is not in the backup. All durable business data is in PostgreSQL.

| Variable | Default | Use |
| -------- | ------- | --- |
| `BACKUP_DB_PASSWORD` | `change-me` | The password of the role `backup`. Required. |
| `BACKUP_AGE_RECIPIENT` | `change-me` | The public key for the encryption. Required. The service does not start with `change-me`. |
| `BACKUP_KEEP` | `7` | The number of complete sets to keep. |
| `BACKUP_CRON` | `0 2 * * *` | The time of the run, as a cron expression with 5 fields in UTC. |

Keep `BACKUP_CRON` out of the upgrade times. A backup during an upgrade waits on migration locks. The config file has the cron value in quotes. A value that starts with `*`, for example `*/15 * * * *`, is valid.

### Troubleshooting: `provision-postgres` gives `password authentication failed`

An old volume `postgres-data` of the same Compose project name keeps the old password of the PostgreSQL admin role. PostgreSQL reads the password from `.env` only when it makes a new data folder. If you made a new `.env` with new passwords and the old volume stays, `provision-postgres` stops with `password authentication failed`. Do one of these actions:

1. For a test install with no data to keep, remove the project and its volumes. This command deletes all data of the project, and you cannot undo it:

   ```sh
   docker compose -f compose.yaml -f compose.webform.yaml down -v
   ```

   Then start the stack again.
2. To keep the old data, set a new `COMPOSE_PROJECT_NAME` in `.env`. Compose then makes new volumes. The old volumes stay and keep the old data.

### Make the key pair

The backups have password hashes and wrapped secrets. They are encrypted with `age`. The host keeps only the public key (the recipient). A thief of the host cannot read a backup that he copies to another place.

1. Make the key pair in a folder of your own. The image runs as the user `65532`, so `--user "$(id -u)"` makes the identity file belong to you:

   ```sh
   install -d -m 0700 backup-keys
   docker run --rm --user "$(id -u)" -v "$PWD/backup-keys:/out" \
     ghcr.io/techorionai/constellation-backup:0.2.0 keygen --out /out/backup.agekey
   ```

   Git Bash on Windows. Git Bash changes the path `/out`, so use this form:

   ```sh
   install -d -m 0700 backup-keys
   MSYS_NO_PATHCONV=1 docker run --rm --user "$(id -u)" -v "$(cygpath -m "$PWD")/backup-keys:/out" \
     ghcr.io/techorionai/constellation-backup:0.2.0 keygen --out /out/backup.agekey
   ```

2. Copy the recipient (`age1...`) that the command prints to `BACKUP_AGE_RECIPIENT` in `.env`.
3. Move the identity file `backup.agekey` away from the host. Keep 2 copies offline. A lost identity file makes all backups useless. For a second key pair, add its recipient to the list `recipients` in `config/backup.yaml` and in `config/backup-s3.yaml`.
4. Test a restore with the identity file before you trust the backups.

### Run and examine

`docker compose up -d` starts the service. It is `healthy` after the config check at the start. To make a backup now:

```sh
docker compose exec backup /constellation-backup create --all
docker compose exec backup /constellation-backup list
```

### Rule for the stop time

`schedule` waits for an active run after `SIGTERM`, up to `schedule.stopTimeout` (`30m` in the config files). Docker Compose sends `SIGKILL` after `stop_grace_period`, and the default is 10 seconds. The service `backup` has `stop_grace_period: 31m`. The value of `stop_grace_period` must be equal to or longer than `schedule.stopTimeout`. Check 15 enforces this rule.

### Copy of the volume

The volume `backup-data` is on the same host as PostgreSQL. A loss of the host loses the backups. Use the S3 target (see "Backup to S3"), or copy the volume to another place:

```sh
docker run --rm -v constellation_backup-data:/data:ro -v "$PWD:/out" alpine tar -C /data -czf /out/backup-data.tar.gz .
```

The sets are encrypted, so the copy is safe to store.

### Backup to S3

The override file `compose.backup-s3.yaml` keeps the sets in an S3-compatible bucket. It changes only the service `backup`. It mounts `config/backup-s3.yaml` in place of `config/backup.yaml`.

1. Set these values in `.env` (see `.env.example`): `BACKUP_S3_BUCKET`, `BACKUP_S3_PREFIX`, `BACKUP_S3_REGION`, `BACKUP_S3_ENDPOINT`, and `BACKUP_S3_USE_PATH_STYLE`. For MinIO and other stores that need path-style addresses, set `BACKUP_S3_USE_PATH_STYLE=true`.
2. Put the access key ID and the secret access key in 2 files. Set their paths in `BACKUP_S3_ACCESS_KEY_ID_FILE` and `BACKUP_S3_SECRET_ACCESS_KEY_FILE`. The files are Compose secrets. They keep the owner and the mode of the host file. On Linux, run `sudo chown 65532:65532 <file>` and `chmod 0400 <file>` for each file. On Docker Desktop, run `chmod 0444 <file>` in a folder with the mode `0700`. Do not put the key in a variable, and do not use the variables `AWS_*` in a Compose file (check 10).
3. Start the service: `docker compose -f compose.yaml -f compose.backup-s3.yaml up -d`.

The S3 target needs encryption. The role of the key needs `s3:PutObject`, `s3:GetObject`, `s3:DeleteObject`, and `s3:ListBucket`. Use object versioning or Object Lock on the bucket.

### Restore

A restore needs the admin role of PostgreSQL. The override file `compose.backup-restore.yaml` adds the one-shot service `backup-restore`. It is not in `compose.yaml`, so the identity file and the admin role stay out of the normal install. It mounts the volume `backup-data` read-only. It has the environment `BACKUP_DB_USER`, `BACKUP_DB_PASSWORD` (the admin password), `BACKUP_AGE_RECIPIENT`, and `OTEL_EXPORTER_OTLP_ENDPOINT`. It has no password of a service and no Valkey password.

The identity file is the Compose secret `backup_age_identity`. Set `BACKUP_AGE_IDENTITY_FILE` in `.env` or in the shell. A Compose file secret keeps the owner and the mode of the host file. `keygen` makes the file with the owner of the operator and the mode `0600`, so the user `65532` cannot read it. On Linux, run `sudo chown 65532:65532 <file>` and `chmod 0400 <file>`. On Docker Desktop, run `chmod 0444 <file>` in a folder with the mode `0700`.

The procedure has 6 steps. Restore all databases from one set. A restore of one database can break the links between services, for example the audit entries and the events of other services. Valkey is not in the backup, so the event streams and the consumer groups in Valkey can refer to events that are not in the restored databases. Restore one database only if you know this effect.

0. Copy the identity file to the host. Set its owner and mode as above.
1. Stop `backup` and each service that uses PostgreSQL: `docker compose stop backup identity events audit helpdesk email pager`. Add each service of your own that uses a database.
2. Run the restore from one set. The arguments after the service name go to the command `restore`:

   ```sh
   docker compose -f compose.yaml -f compose.backup-restore.yaml run --rm backup-restore --all --terminate-connections
   ```

   The default set is the newest complete set. Use `--set <id>` to select another set. The CLI restores into the copies `<db>__restore` first. If a copy fails, it changes no current database. Then it renames each current database to `<db>__pre_<set id>`, and the copy to `<db>`. The exit code 5 means that a session uses a database. Use `--terminate-connections` to end the sessions. The option `--drop-previous` deletes the `__pre_` copies after all swaps. Use it only for a restore with no manual check.
3. Start the services: `docker compose up -d`. A service runs its migrations at the start. The image version of each service must be the same as or newer than at the backup time.
4. Examine the health: `docker compose ps`.
5. Examine the data. Then drop the `__pre_` copies with `psql`, if you did not use `--drop-previous`. Delete the identity file from the host.

### Restore from S3

A restore from the S3 target uses 4 files. `compose.backup-s3.yaml` has the secrets of the S3 keys. `compose.backup-restore-s3.yaml` mounts `config/backup-s3.yaml` in the service `backup-restore` and adds the key secrets and the `BACKUP_S3_*` values:

```sh
docker compose -f compose.yaml -f compose.backup-s3.yaml -f compose.backup-restore.yaml \
  -f compose.backup-restore-s3.yaml run --rm backup-restore --all --terminate-connections
```

Without `compose.backup-restore-s3.yaml`, a restore reads the local volume.

### Restore to a new host

Make a new install with the same service names and run `provision-postgres`. Then restore as above. An old set gives an older schema when the images are older. The services run their migrations at the next start.

## Telemetry

Services send traces, metrics, and logs with OTLP to the collector. The collector sends metrics to Prometheus, logs to Loki, and traces to Tempo. Services push metrics. Prometheus does not scrape. Grafana has the three data sources, with links between logs and traces. No container sends usage data.

## Tests

Run the tests from the repository root. They need Docker.

```sh
bash scripts/check-compose.sh        # Static checks. No container runs.
bash tests/check-compose-cases.sh    # Negative cases of the static checks.
bash tests/new-service-client-cases.sh  # Tests of scripts/new-service-client.sh. Needs openssl, no Docker.
bash tests/new-public-client-cases.sh   # Tests of scripts/new-public-client.sh. No Docker.
bash scripts/smoke-test.sh           # Live containers. Up to about 30 minutes on a slow host.
```

Check 16 examines the helpdesk inbound variables of `.env.example`. Check 17 examines the web form variables and the 2 SLA variables of `.env.example`: an integer must be empty or in its range, and `HELPDESK_WEBFORM_CHALLENGE_TTL` and `HELPDESK_SLA_POLL_INTERVAL` must be empty or a duration such as `30s`, `10m`, or `1h`. Check 18 fails if `compose.yaml` sets `HELPDESK_WEBFORM__ENABLED`, if `compose.webform.yaml` sets the challenge key as a value, or if `HELPDESK_DATABASE__MAX_CONNS` is less than 13. Check 1 also runs `docker compose config` with `compose.webform.yaml`. Check 3 reads the published ports of `compose.yaml` alone and of `compose.yaml` with `compose.ses.yaml`. Check 10 stops an AWS credential variable in each `compose*.yaml` file, in `.env.example`, and in `config/backup-s3.yaml`. Check 11 runs `docker compose config` for the provider `smtp` with no SES variable, and for the provider `ses` with no SMTP variable. Check 12 makes sure that the network `alerts` has `grafana` and `pager` only, and that Grafana is not on the network `services`. Check 13 makes sure that the network `pager-webhooks` is `internal: true` and has `pager` and `webhook-receiver` only.

Check 5 of `scripts/check-compose.sh` requires the value `change-me` for each variable in `.env.example` that has `PASSWORD`, `SECRET`, `TOKEN`, or `KEY` in its name. Only the 22 exact names `HELPDESK_WEBFORM_KEY_FILE`, `IDENTITY_MASTER_KEY_FILE`, `IDENTITY_MASTER_KEY_ID`, `EVENTS_CLIENT_KEY_FILE`, `EVENTS_CLIENT_KEY_ID`, `AUDIT_CLIENT_KEY_FILE`, `AUDIT_CLIENT_KEY_ID`, `HELPDESK_CLIENT_KEY_FILE`, `HELPDESK_CLIENT_KEY_ID`, `EMAIL_CLIENT_KEY_FILE`, `EMAIL_CLIENT_KEY_ID`, `EMAIL_SECRETS_MASTER_KEY_FILE`, `EMAIL_SECRETS_MASTER_KEY_ID`, `EVENTS_SECRETS_MASTER_KEY_FILE`, `EVENTS_SECRETS_MASTER_KEY_ID`, `PAGER_CLIENT_KEY_FILE`, `PAGER_CLIENT_KEY_ID`, `PAGER_GRAFANA_TOKEN_FILE`, `PAGER_SECRETS_MASTER_KEY_FILE`, `PAGER_SECRETS_MASTER_KEY_ID`, `BACKUP_S3_ACCESS_KEY_ID_FILE`, and `BACKUP_S3_SECRET_ACCESS_KEY_FILE` can have any value. A name with the suffix `_FILE` or `_ID` is not exempt.

Check 6 also rejects the name `backup` in both provisioning scripts. Check 15 runs the backup job checks: the services `backup` and `backup-restore` use the same image tag, `config/backup.yaml` and `config/backup-s3.yaml` have `discover: true`, `stop_grace_period` of `backup` is equal to or longer than `schedule.stopTimeout` of each config file, `docker compose config` works for the 4 combinations of the override files, and `compose.backup-restore-s3.yaml` mounts `config/backup-s3.yaml` in `backup-restore`. The smoke test makes an age key pair, makes a backup, deletes a marker row, stops the services, restores all databases, and starts the services again. It runs these checks last, because the restore replaces the data of all databases.

The smoke test also checks the revocation of a personal API token. It makes a user and a token in the identity database. The client `smoke_identity_admin` has the role `identity:admin` and revokes the token. The test checks that the helpdesk and the email service refuse the token within 5 s of the revoke, and that the user `email` has no consumer group command on `events.stream:identity`. The key of the client stays on the host.

The smoke test starts the profile `webhook-receiver`. The receiver is the image `mendhak/http-https-echo`, pinned with a digest, on the internal network `webhooks`. `tests/smoke.env` allows private targets and HTTP for the smoke install only, so the events service can send to the receiver. The test sends a real webhook, checks its signature, the audit entry, a permission failure, and the refusal of a metadata address.

Run `scripts/smoke-test.sh` directly on the host, not under `act`. A relative bind mount does not work under `act` with a Docker Desktop host. The script uses the project name `constellation-smoke` and the values of `tests/smoke.env`. The values in this file are for tests only. The script removes its containers and volumes at the end. The limit of the check I1 is 1800 seconds (30 minutes). The variable `SMOKE_UP_TIMEOUT` changes it. The value must be a positive integer with no leading zero. Grafana can need about 8 minutes at the first start on a slow host.

### Test U11: clone on Windows with `autocrlf`

This test shows that `.gitattributes` keeps LF line endings in the shell files, in `.env.example`, and in `tests/smoke.env` when Git converts line endings. Do it on Windows, or on any host with this setting.

1. Clone the repository into a new folder with the setting: `git clone -c core.autocrlf=true <repository URL> <new folder>`.
2. Go to the new folder and select the branch to test: `git switch <branch>`.
3. Run `bash scripts/check-compose.sh`. Expected result: `check-compose: all checks passed`. Check 7 fails if a `*.sh` file has a CR character.
4. Run `bash tests/check-compose-cases.sh`. Expected result: `check-compose-cases: all cases passed`.
5. Run `git ls-files --eol -- .env.example tests/smoke.env`. Expected result: `w/lf` for the 2 files.
6. Remove the new folder.

## Upgrade

Change an image tag in a release of this repository. Read the release notes of the image before you change a tag. Then run `docker compose pull` and `docker compose up -d`. Each release of this repository examines the tags.

Upgrade from identity `0.5.0` to `0.6.0`: the new version adds the database migrations `0014` and `0015`. The migrations only add objects. Read the release notes of identity `v0.6.0` and make a backup of the database before you update. The new settings of the upstream login are optional. With no client ID, identity has no upstream login.

## Upgrade from v0.2.0 to v0.3.0

The release `v0.3.0` adds the events service and the event stream ACL. It moves the clients file of identity. Do these steps in this order:

1. Make a backup of the databases and of the folder `secrets/`.
2. Before you get the new files, copy the old clients file: `install -m 0644 config/identity/clients.yaml secrets/identity-clients.yaml`.
3. Get the files of the release `v0.3.0`.
4. In `.env`, add `events` to `CONSTELLATION_SERVICES`. Add `EVENTS_DB_PASSWORD`, `EVENTS_DB_PASSWORD_URLENCODED`, `EVENTS_VALKEY_PASSWORD`, `EVENTS_CLIENT_KEY_FILE`, and `EVENTS_CLIENT_KEY_ID`. Until these values exist, each Compose command stops with an error that names the variable.
5. Run `bash scripts/new-service-client.sh events`. Set the owner of the key as the script says.
6. Run `docker compose pull`, `docker compose run --rm provision-postgres`, `docker compose run --rm provision-valkey`, then `docker compose up -d`.
7. Examine the states with `docker compose ps`.

Identity `0.6.0` to `0.7.1`: client credentials tokens get the `app` claim. Read the release notes of identity `v0.7.0` and `v0.7.1` before the update.

## Upgrade from v0.3.0 to v0.4.0

The release `v0.4.0` adds the audit service and the audit stream ACL. Do these steps in this order:

1. Make a backup of the databases and of the folder `secrets/`.
2. Get the files of the release `v0.4.0`.
3. In `.env`, add `audit` to `CONSTELLATION_SERVICES`. Add `AUDIT_STREAM_READER=audit`, `AUDIT_DB_PASSWORD`, `AUDIT_DB_PASSWORD_URLENCODED`, `AUDIT_VALKEY_PASSWORD`, `AUDIT_CLIENT_KEY_FILE`, and `AUDIT_CLIENT_KEY_ID`. Until these values exist, each Compose command stops with an error that names the variable.
4. Run `bash scripts/new-service-client.sh audit`. Set the owner of the key as the script says.
5. Restart identity, because it reads the clients file only at the start: `docker compose restart identity`.
6. Run `docker compose pull`, `docker compose run --rm provision-postgres`, and `docker compose run --rm provision-valkey`, then `docker compose up -d`. Without the run of `provision-valkey`, the Valkey users keep the old ACL.
7. Examine the states with `docker compose ps`. The service `audit` shows `healthy`.

The audit service adds one more service role in PostgreSQL. Each service role can use up to `SERVICE_DB_CONNECTION_LIMIT` (default 50) connections. Keep the number of services times this value lower than `POSTGRES_MAX_CONNECTIONS`. Increase `POSTGRES_MAX_CONNECTIONS` before you add a service if the total is not lower.

## Upgrade from v0.4.x to v0.5.0

The release `v0.5.0` adds the trusted set `audit.apps`, identity `0.9.0`, and audit `0.2.0`. Do these steps in this order:

1. Make a backup of the databases and of the folder `secrets/`.
2. Get the files of the release `v0.5.0`.
3. Run `docker compose pull`.
4. Run `docker compose run --rm provision-valkey`. This registers each service in `audit.apps` and gives the transition selectors. It also removes the names that are not in `CONSTELLATION_SERVICES` from `audit.apps`. If the script exits with a nonzero code, stop the upgrade. The step 4 can fail on `SADD` when the Valkey memory is full. Fix the cause and run step 4 again before step 5.
5. Run `docker compose up -d`. This starts the audit image `0.2.0`.
6. As the admin user, run these checks. `<reader>` is the user that `AUDIT_STREAM_READER` names (default `audit`).
   - `SISMEMBER audit.apps <svc>` returns `1` for each name of `CONSTELLATION_SERVICES`.
   - `ACL DRYRUN <reader> SSCAN audit.apps 0` returns `OK`.
   - `ACL DRYRUN <reader> SREM audit.apps x` returns a text that has `no permissions`.
   - `ACL DRYRUN <svc> SADD audit.apps x` returns a text that has `no permissions` for each producer.

If step 5 comes before step 4, the audit service gets `NOPERM` on `SSCAN audit.apps` and counts `apps_error`. It finds no new producer. The table `known_apps` keeps the intake of the known apps. The fix is step 4.

The release `v0.6.0` deletes the transition selectors. See "Upgrade from v0.5.0 to v0.6.0".

Identity `0.9.0` limits the denied token entries. See "Audit stream retention" and "Valkey" for the buckets, the counter, and the new sizing rule.

## Upgrade from v0.20.x to v0.21.0

The release `v0.21.0` changes the identity image from `0.12.1` to `0.13.0`. The new image has the command `identity invite`. The command sends the invite email through the email service. The release adds the variables `IDENTITY_EMAIL_FROM` and `IDENTITY_EMAIL_FROM_NAME`. The new image has the same API and the same database. Do these steps in this order:

1. Get the files of the release `v0.21.0`.
2. Set `IDENTITY_EMAIL_FROM` in `.env` if the default `no-reply@example.com` is wrong. The value must be a valid address. `IDENTITY_EMAIL_FROM_NAME` has 100 characters at most and no control character. The service `identity` does not check these values at the start. The command `invite` checks them.
3. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see "Web form in the helpdesk").
4. Make the sender rule of the app `identity` and the kind `address` for the value of `IDENTITY_EMAIL_FROM` (see "Add users and agents").

### Roll back to v0.20.6

1. Get the files of the release `v0.20.6`. Run `docker compose up -d`. The files set the identity image `0.12.1`.
2. The sender rule can stay. The image `0.12.1` has no command `invite`.

## Upgrade from v0.20.x to v0.20.6

The release `v0.20.6` changes the identity image from `0.12.0` to `0.12.1`. The new image serves a favicon at `/favicon.ico` and permits it in the page CSP. The browser console no longer shows a CSP error for the icon on the pages of identity. The new image has the same API, the same database, and the same settings. It has no new migration. Do these steps in this order:

1. Get the files of the release `v0.20.6`.
2. Run `docker compose pull identity` and `docker compose up -d identity`. If you use the web form, use the same two `-f` options as before (see "Web form in the helpdesk").

### Roll back to v0.20.5

1. Get the files of the release `v0.20.5`. Run `docker compose up -d`. The files set the identity image `0.12.0`.
2. The database does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.5

The release `v0.20.5` changes the email image from `0.6.0` to `0.7.0`. The new image has the flag `--timeout` for the commands `sender-rules` and `secrets`, and it sets a lock time limit and a statement time limit on the connection of each command. It adds no setting and no migration. One behavior change: the commands `sender-rules` and `secrets` no longer run the migrations. On a new database, start the email service one time before the first command. If you do not, the command stops with exit 1 and the error `migration set <set> is not current. Start the email service first`. The smoke test uses the flag `--timeout 60s` and an outer limit of 120 seconds for each email CLI call. Do these steps in this order:

1. Get the files of the release `v0.20.5`.
2. Run `docker compose pull email` and `docker compose up -d email`. If you use the web form, use the same two `-f` options as before (see "Web form in the helpdesk").

See "Troubleshooting: an email CLI command does not end" for the errors of the new commands.

### Roll back to v0.20.4

1. Get the files of the release `v0.20.4`. Run `docker compose up -d`. The files set the email image `0.6.0`.
2. The database does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.4

The release `v0.20.4` changes the identity image from `0.11.0` to `0.12.0`. The new image logs the cause and the elapsed time of each rate limit store error. This helps to find the cause of a 503 response at `/oauth/authorize`. The new image has the same API, the same database, and the same settings. It has no new migration. Do these steps in this order:

1. Get the files of the release `v0.20.4`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see "Web form in the helpdesk").

### Roll back to v0.20.3

1. Get the files of the release `v0.20.3`. Run `docker compose up -d`. The files set the identity image `0.11.0`.
2. The database does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.3

The release `v0.20.3` changes the persistence settings of Valkey. It removes the RDB save points, stops the fsync during an AOF rewrite, and turns on the latency monitor. See "Valkey" for the settings. The change stops the disk stalls of Valkey that can give 503 at `/oauth/authorize`. Do these steps in this order:

1. Get the files of the release `v0.20.3`.
2. Run `docker compose up -d`. Compose makes the `valkey` container again with the new arguments. The data in the volume `valkey-data` stays.
3. The old file `dump.rdb` in the volume `valkey-data` is not used, because Valkey loads the AOF. The file can stay.

### Roll back to v0.20.2

1. Get the files of the release `v0.20.2`. Run `docker compose up -d`. Compose makes the `valkey` container again with the old arguments.
2. The data in the volume `valkey-data` does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.2

The release `v0.20.2` changes the helpdesk image from `0.14.0` to `0.14.1`. The new image has the same API, the same database, and the same settings. Only the web UI changes. The UI uses `constellation-ui-kit` `v0.4.2`. The accessible name of the user menu button starts with the visible initials of the user, for example "TU User menu". The UI asks for the same 6 scopes, so the roles do not change. From `v0.20.0`, the helpdesk image changes from `0.12.0` to `0.14.1`. Read also "Upgrade from v0.20.x to v0.20.1" for the UI changes of `0.14.0`. The steps are the same. Do these steps in this order:

1. Get the files of the release `v0.20.2`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see "Web form in the helpdesk").
3. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. Reload the page so that the browser gets the new UI files.

### Roll back to v0.20.1

1. Get the files of the release `v0.20.1`. Run `docker compose up -d`. The files set the helpdesk image `0.14.0`.
2. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. Reload the page so that the browser gets the old UI files.
3. The database does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.1

The release `v0.20.1` changes the helpdesk image from `0.12.0` to `0.14.0`. The new image has the same API, the same database, and the same settings. Only the web UI changes. The UI uses `constellation-ui-kit` `v0.4.1`. It shows the actions of the scopes of the user only, and it has a search with `Ctrl K` (`Cmd K` on macOS). The UI asks for the same 6 scopes, so the roles do not change. Do these steps in this order:

1. Get the files of the release `v0.20.1`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see "Web form in the helpdesk").
3. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. Reload the page so that the browser gets the new UI files.

### Roll back to v0.20.0

1. Get the files of the release `v0.20.0`. Run `docker compose up -d`. The files set the helpdesk image `0.12.0`.
2. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. Reload the page so that the browser gets the old UI files.
3. The database does not change, so no other step is necessary.

## Upgrade from v0.19.x to v0.20.0

The release `v0.20.0` changes the identity image from `0.10.1` to `0.11.0` and the email image from `0.5.0` to `0.6.0`. The new identity image has the commands `assign-role`, `revoke-role`, and `list-roles`. The new email image has the command `sender-rules` with the actions `create`, `list`, and `delete`. The release adds no setting. It also adds the events master key to the install steps. A stack that runs already has this key. Do these steps in this order:

1. Get the files of the release `v0.20.0`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see "Web form in the helpdesk").
3. If you need a role or a sender rule, run `assign-role` (see "First admin") and `sender-rules create` (see "Email replies" and "Email channels"). Each command is safe to run again.

### Roll back to v0.19.x

1. Get the files of the release `v0.19.x`. Run `docker compose up -d`. The files set the identity image `0.10.1` and the email image `0.5.0`.
2. The roles and the sender rules that the commands made stay. The old images read the same tables.

## Upgrade from v0.18.x to v0.19.0

The release `v0.19.0` changes the helpdesk image from `0.8.0` to `0.12.0`. The new helpdesk has SLA timers, the role `admin`, a public web form, and a hosted request form. `HELPDESK_DATABASE__MAX_CONNS` changes from 12 to 13. The web form stays off until you turn it on. Do these steps in this order:

1. Get the files of the release `v0.19.0`.
2. Run `docker compose pull` and `docker compose up -d`. The helpdesk runs the migrations `0005_sla` and `0006_web_form`. The SLA variables `HELPDESK_SLA_POLL_INTERVAL` and `HELPDESK_SLA_BATCH_SIZE` are optional.
3. Give the role `helpdesk:admin` to the users who change the SLA policies. The first way is the command `docker compose exec identity /identity assign-role <email> helpdesk:admin` (identity `0.11.0` or later). The second way is the operation `UserRoles_assign` of identity. No user has the role after the upgrade. The UI asks for the scope `helpdesk:sla_policy:write`, so a user with no such role cannot open the page `/settings/sla`.
4. To turn on the web form, make the key, set `HELPDESK_WEBFORM_KEY_FILE` and the optional variables, and run `docker compose -f compose.yaml -f compose.webform.yaml up -d` (see "Web form in the helpdesk").

### Roll back to v0.18.x

1. Get the files of the release `v0.18.x`. Run `docker compose up -d`.
2. The new tables of the helpdesk stay. The database is ahead of the image `0.8.0`, so read the release notes of the helpdesk before you roll back.
3. Keep the role `helpdesk:admin` and the key file. The old image does not use them.

## Upgrade from v0.17.x to v0.18.0

The release `v0.18.0` changes the helpdesk image from `0.5.0` to `0.8.0` and the email image from `0.4.0` to `0.5.0`. The new helpdesk sends replies by email and makes tickets from inbound email. It needs the roles `email:sender` and `email:inbound_reader`, the stream item `helpdesk:email`, and a sender rule. `HELPDESK_DATABASE__MAX_CONNS` changes from 8 to 12. The new permission `helpdesk:ticket:reply` is in the role `support_agent`. Do these steps in this order:

1. Add `email:sender` and `email:inbound_reader` to the `roles` of the entry `helpdesk` in `secrets/identity-clients.yaml`. Do not run `scripts/new-service-client.sh` for the existing client, because the script stops if the client exists.
2. If `.env` sets `EVENT_STREAM_CONSUMERS`, add `helpdesk:email` to the value. Run `docker compose run --rm provision-valkey` so that the user `helpdesk` gets the consumer selector for `events.stream:email`.
3. Add `HELPDESK_EMAIL_FROM` and `HELPDESK_EMAIL_FROM_NAME` from `.env.example` to `.env`. Set `HELPDESK_EMAIL_FROM` to your sender address. The other new variables are optional.
4. Get the files of the release `v0.18.0`. Restart identity so that it reads the new roles: `docker compose up -d identity`. Identity reads the clients file only at the start.
5. Run `docker compose pull` and `docker compose up -d`.
6. Make the sender rule of the app `helpdesk` and the kind `address` for the value of `HELPDESK_EMAIL_FROM` (not a `domain` rule) with a token of the email service (see "Email replies"). Without the rule, each reply fails with `sender_not_allowed`.
7. The role `support_agent` has the permission `helpdesk:ticket:reply`. Give this role to the agents that send replies. The role `viewer` cannot reply.
8. For inbound email, set `HELPDESK_INBOUND_ADDRESSES` and the email variables of "Inbound email". Then run `docker compose up -d`.

### Roll back to v0.17.x

1. Get the files of the release `v0.17.x`. Run `docker compose up -d`.
2. The new tables of the helpdesk stay. The database is ahead of the image `0.5.0`, so read the release notes of the helpdesk before you roll back.
3. Keep the roles and the stream item for a later upgrade. The old image does not use them.

## Upgrade to the helpdesk UI

This release changes the helpdesk image from `0.3.1` to `0.5.0`. The new image serves a web UI. It adds the variable `HELPDESK_UI__CLIENT_ID`, which `compose.yaml` sets to `helpdesk-ui`. Do these steps in this order:

1. Get the files of the new release.
2. Make the public client of the UI with the value of `HELPDESK_PUBLIC_BASE_URL` from `.env`: `bash scripts/new-public-client.sh helpdesk-ui helpdesk <HELPDESK_PUBLIC_BASE_URL>`. If the clients file has an old `helpdesk-ui` entry with a different URL (for example a loopback URL), delete that entry first. The script prints a warning for a loopback URL.
3. Run `docker compose up -d`. Identity restarts and reads the new client. The helpdesk starts with the new image.
4. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. If you use a reverse proxy, make sure that it forwards all paths (see "Helpdesk UI").

### Roll back to the previous release

1. Get the files of the previous release. Run `docker compose up -d`. The helpdesk image `0.3.1` ignores the variable `HELPDESK_UI__CLIENT_ID`.
2. The public client stays in the clients file. Identity does not need it to start. Delete the entry by hand if you do not need it.

## Upgrade from v0.15.x to v0.16.0

The release `v0.16.0` adds the service `backup`, the role `backup`, the volume `backup-data`, and the override files `compose.backup-restore.yaml`, `compose.backup-s3.yaml`, and `compose.backup-restore-s3.yaml`. The service `backup` needs the image `ghcr.io/techorionai/constellation-backup:0.2.0`. If a service in `CONSTELLATION_SERVICES` has the name `backup`, rename it first, because the name is now reserved.

1. Make the age key pair and keep the identity file away from the host (see "Make the key pair").
2. Add `BACKUP_DB_PASSWORD` and `BACKUP_AGE_RECIPIENT` from `.env.example` to `.env`. Set `BACKUP_DB_PASSWORD` to a new password with 12 or more characters. Set `BACKUP_AGE_RECIPIENT` to the public key. Without them, `docker compose config` stops with a message. `BACKUP_KEEP` and `BACKUP_CRON` are optional.
3. Get the files of the release `v0.16.0`. Run `docker compose up -d provision-postgres`. It makes the role `backup`.
4. Run `docker compose up -d`. The service `backup` starts and shows `healthy`.
5. Make a first backup and test a restore on a test host (see "Run and examine" and "Restore").

### Roll back to v0.15.x

1. Get the files of the release `v0.15.x`. Run `docker compose up -d --remove-orphans`. This deletes the service `backup`.
2. The role `backup` and the volume `backup-data` stay. Delete them by hand if you do not need them.

## Upgrade from v0.14.x to v0.15.0

The release `v0.15.0` changes the pager image from `0.1.0` to `0.2.0`. The new image sends the alert changes by email and by webhook. It needs a master key, the email client settings, and the role `email:sender`. `PAGER_DATABASE__MAX_CONNS` changes from 10 to 14. The release adds the network `pager-webhooks`. Do these steps in this order:

1. Make the master key file `secrets/pager-master-key` (see "Master key and channels"): `openssl rand -base64 32 > secrets/pager-master-key`. Set the owner and the mode (`sudo chown 65532:65532 secrets/pager-master-key && chmod 0400 secrets/pager-master-key`, or `chmod 0444` on Docker Desktop). Keep a copy.
2. Add `PAGER_SECRETS_MASTER_KEY_FILE` and `PAGER_SECRETS_MASTER_KEY_ID` from `.env.example` to `.env`. Without them, `docker compose config` stops with a message. Optional: set `PAGER_EMAIL_FROM` to your sender address. The default is `pager@example.com`.
3. Add `email:sender` to the `roles` of the entry `pager` in `secrets/identity-clients.yaml`. Do not run `scripts/new-service-client.sh` for the existing client, because the script stops if the client exists.
4. Get the files of the release `v0.15.0`. Restart identity so that it reads the new role: `docker compose up -d identity`. Identity reads the clients file only at the start.
5. Run `docker compose pull` and `docker compose up -d`. The pager runs its migration `0003`. It adds tables and 2 columns of `alert_activities`.
6. Make the sender rule of the app `pager` and the kind `address` for the value of `PAGER_EMAIL_FROM` (not a `domain` rule) with a token of the email service (see "Email channels"). Without the rule, each email send fails with `permanent_rejection`.
7. Make the notification channels with a token of the role `pager:admin` (see "Webhook channels").

### Roll back to v0.14.x

1. Get the files of the release `v0.14.x`. Run `docker compose up -d`.
2. The new tables and the 2 new columns of `alert_activities` stay (the migration only adds objects). The migrate package reports the database as ahead of the image and applies no migration, so the image `0.1.0` starts. Read the release notes of the pager `v0.2.0` for the new activity kinds.
3. The old image sends no notification. The channels stay stored and idle.
4. Keep the master key file and the role `email:sender` for a later upgrade. Without the key, the stored channel URLs and signing secrets are unreadable.

## Upgrade from v0.13.1 to v0.14.0

The release `v0.14.0` adds the pager service (`0.1.0`), the one-shot container `pager-import-grafana-source`, the network `alerts`, and the Grafana contact point `pager`. Do these steps in this order:

1. Get the files of the release `v0.14.0`.
2. Copy a custom root notification policy of Grafana into a provisioning file. The provisioned root policy replaces a policy that you made in the UI.
3. Add the pager variables from `.env.example` to `.env`: `PAGER_DB_PASSWORD`, `PAGER_DB_PASSWORD_URLENCODED`, `PAGER_VALKEY_PASSWORD`, `PAGER_CLIENT_KEY_FILE`, `PAGER_CLIENT_KEY_ID`, and `PAGER_GRAFANA_TOKEN_FILE`. Add `pager` to `CONSTELLATION_SERVICES`. Set `POSTGRES_MAX_CONNECTIONS` to 350 or more. A change of this value needs a restart of PostgreSQL.
4. If you set `EVENT_STREAM_CONSUMERS` or `EVENT_STREAM_READERS`, add `pager:events` to the first and `pager:identity` to the second.
5. Make the client key (`bash scripts/new-service-client.sh pager events:producer`) and the token file (see "Install"). Set the owner and the mode. Restart identity so that it reads the new client: `docker compose restart identity`.
6. Run `docker compose pull` and `docker compose up -d`. The provisioning services make the database and the Valkey user of the pager.

### Roll back to v0.13.1

1. Before you check out the release, remove the provisioned contact point and policy. Grafana keeps them in the volume `grafana-data` after the file is gone. Alerts then go to `http://pager:8080`, which does not resolve, and nobody gets the alert. Make the file `config/grafana/provisioning/alerting/pager-remove.yaml` with this content:

   ```yaml
   apiVersion: 1
   deleteContactPoints:
     - orgId: 1
       uid: pager-webhook
   resetPolicies:
     - 1
   ```

   Run `docker compose up -d --force-recreate grafana`. Grafana deletes the contact point `pager` and resets the policy to the default. Set a new contact point and policy in the Grafana UI for your own alerts.
2. Check out the release `v0.13.1`. Delete the file `pager-remove.yaml`.
3. Remove the entry `pager` from `secrets/identity-clients.yaml`. Delete the files `secrets/pager-client-key.pem` and `secrets/pager-grafana-token`. Restart identity with `docker compose restart identity`. Identity reads the clients file only at the start. Until the restart, the pager client can still get tokens.
4. As the admin user of Valkey, run `ACL DELUSER pager` and `SREM audit.apps pager`. Then run `ACL SAVE`. `provision-valkey` does not remove an ACL user. The Valkey user can otherwise still read and write the event streams.
5. Remove `pager` from `CONSTELLATION_SERVICES` in `.env`. Remove the pager variables from `.env`.
6. Run `docker compose up -d --remove-orphans`.
7. Optional: to remove the data, drop the database `pager` and the role `pager` in PostgreSQL. Do a backup first. To keep the data and block access, run `ALTER ROLE pager NOLOGIN`.

## Upgrade from v0.13.0 to v0.13.1

The release `v0.13.1` changes the images of identity (`0.10.0` to `0.10.1`), events (`0.3.1` to `0.3.2`), audit (`0.2.1` to `0.2.2`), and helpdesk (`0.3.0` to `0.3.1`). The 4 images use `constellation-platform-go` `v0.18.0` and the contract files of `v0.16.0`. The email image stays at `0.4.0` and uses `constellation-platform-go` `v0.17.0`. The new images add no setting and change no behavior on the wire. Do these steps in this order:

1. Get the files of the release `v0.13.1`.
2. Run `docker compose pull` and `docker compose up -d`.

No `provision-valkey` step is necessary. The per-service stream ACL of `v0.13.0` is enough for the new images.

### Roll back to v0.13.0

1. Check out the release `v0.13.0`. It has the images identity `0.10.0`, events `0.3.1`, audit `0.2.1`, and helpdesk `0.3.0`.
2. Run `docker compose up -d`.

## Upgrade from v0.12.0 to v0.13.0

The release `v0.13.0` changes the images of identity (`0.9.1` to `0.10.0`), events (`0.3.0` to `0.3.1`), audit (`0.2.0` to `0.2.1`), helpdesk (`0.2.0` to `0.3.0`), and email (`0.3.0` to `0.4.0`). The 5 images use `constellation-platform-go` `v0.17.0`. Do these steps in this order:

1. Get the files of the release `v0.13.0`.
2. Run `docker compose run --rm provision-valkey` before the new images start. It replaces the shared stream selector with the per-service rule (see "Event stream ACL"). The old images also work with the per-service rule. If you have a custom consumer of event streams, add it to `EVENT_STREAM_CONSUMERS` first, and keep `events:*` in the value.
3. If you use your own Compose override for identity, add `IDENTITY_EVENTS__URL` (for example `http://events:8080`). For an `http` URL, add `IDENTITY_EVENTS__ALLOW_INSECURE_HTTP=true`. The identity image `0.10.0` does not start without `IDENTITY_EVENTS__URL`. The file `compose.yaml` of the release sets both.
4. Run `docker compose pull` and `docker compose up -d`. Identity adds the outbox table at startup. It registers the event type `identity.api_token.revoked` with the events service in the background. Registration retries until the events service is ready.

After the upgrade, the helpdesk and the email service refuse a revoked personal API token within seconds, not after the cache time of 30 s. The poll interval of the listener is 1 s. The settings `HELPDESK_AUTH__INTROSPECT__REVOCATION__POLL_INTERVAL` and `EMAIL_AUTH__INTROSPECT__REVOCATION__POLL_INTERVAL` keep the defaults in Compose.

### Roll back to v0.12.0

1. Check out the release `v0.12.0`. It has the images identity `0.9.1`, events `0.3.0`, audit `0.2.0`, helpdesk `0.2.0`, and email `0.3.0`. The identity image ignores the 2 new variables.
2. Run `docker compose up -d`.
3. The outbox table of identity stays (expand only). The old image ignores it.
4. The per-service stream ACL stays. The old images do not need the shared selector.

## Upgrade from v0.11.0 to v0.12.0

The release `v0.12.0` changes the events image from `0.2.1` to `0.3.0`. The new image has outgoing webhooks. It needs a master key for the signing secrets, and `EVENTS_DATABASE__MAX_CONNS` changes from 10 to 18. Do these steps in this order:

1. Get the files of the release `v0.12.0`.
2. Make the master key file of the events service (see "Webhook endpoints"). Keep a backup of the file.
3. In `.env`, add `EVENTS_SECRETS_MASTER_KEY_FILE` and `EVENTS_SECRETS_MASTER_KEY_ID`. The 3 `EVENTS_WEBHOOKS_*` variables are optional. Leave them out for the safe defaults.
4. Run `docker compose pull` and `docker compose up -d`. The events service applies its new migrations. They add tables only (the secrets, the outbox, the endpoints, and the deliveries).
5. Give the role `events:webhook_admin` to an admin client (see "Service clients"), if you use webhooks.

The pool of 18 connections is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change. The upgrade adds no port and no Valkey user. Do not change the key or the key ID later without the steps in "Rotate the events master key".

### Roll back to v0.11.0

1. Check out the release `v0.11.0`. It has the events image `0.2.1`. The image ignores the new variables.
2. Run `docker compose up -d`.
3. The new tables stay (expand only). The migrate package reports the database as ahead and applies no migration, so the image `0.2.1` starts. The old image sends no webhook, so the endpoints stay stored and idle.
4. Keep the master key file for a later upgrade. Without it, the stored signing secrets are unreadable.

## Upgrade from v0.10.0 to v0.11.0

The release `v0.11.0` changes the email image from `0.2.0` to `0.3.0`. The new image has inbound email through SES. It adds the variables `EMAIL_INBOUND_ENABLED`, `EMAIL_INBOUND_MAX_MESSAGE_BYTES`, `EMAIL_INBOUND_MESSAGES_RETENTION`, `EMAIL_SES_INBOUND_S3_BUCKET`, `EMAIL_SES_INBOUND_S3_PREFIX`, and `EMAIL_SES_INBOUND_S3_REGION`. All are optional. Inbound email stays off until you set `EMAIL_INBOUND_ENABLED=true`. Do these steps in this order:

1. Get the files of the release `v0.11.0`. The email image changes to `0.3.0`, and `EMAIL_DATABASE__MAX_CONNS` changes from 14 to 15.
2. Run `docker compose pull` and `docker compose up -d`. The email service applies the migration `0004_inbound_messages`. The migration adds a table only. The service registers the event type `email.inbound.received`.
3. Optional: turn on inbound email with the steps of "Inbound email".

The pool of 15 connections is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change. The upgrade adds no client, no Valkey user, and no port.

### Roll back to v0.10.0

1. Turn off the receipt rule in SES. The image `0.2.0` gives 204 to an inbound notice and does nothing with it, so a message that arrives after the rollback is not stored.
2. Check out the release `v0.10.0`. It has the email image `0.2.0`.
3. Run `docker compose up -d`.
4. Remove the inbound lines from `.env`.
5. The table `inbound_messages` stays and keeps customer mail with no retention, because the image `0.2.0` has no retention job for it. Before the rollback, stop inbound (step 1) and let the processor finish the pending messages. Make sure that the helpdesk has its copy. Then run `DELETE FROM inbound_messages` in the database `email`. The image `0.2.0` does not use the table. The migrate package reports the database as ahead and applies no migration, so the image `0.2.0` starts.

## Upgrade from v0.9.0 to v0.10.0

The release `v0.10.0` changes the email image from `0.1.1` to `0.2.0`. The new image has the provider `ses`. It adds the variables `EMAIL_PROVIDER` (default `smtp`), the SES variables, `EMAIL_TRUSTED_PROXIES`, `EMAIL_BIND`, and `EMAIL_PORT`. `compose.yaml` no longer requires `EMAIL_PROVIDER`, `EMAIL_SMTP_HOST`, `EMAIL_SMTP_PORT`, or `EMAIL_SMTP_TLS`. The base file publishes no email port, so the upgrade adds no host port and has no port collision. The new file `compose.ses.yaml` publishes `${EMAIL_BIND:-127.0.0.1}:${EMAIL_PORT:-8082}` and is only for installs with the provider `ses`. If another process on the host uses port `8082` and you use the override file, set `EMAIL_PORT` to a free port before you run `docker compose up -d`. Do these steps in this order:

1. Get the files of the release `v0.10.0`. The email image changes to `0.2.0`.
2. Run `docker compose pull` and `docker compose up -d`. Do not use the override file at this time. The email service applies the migration `0003_provider_notifications` and stays on `smtp`.
3. Optional: switch to `ses` with the steps of "Select the email provider".

The upgrade adds no client, no Valkey user, no `audit.apps` entry, and no pool change. `EMAIL_DATABASE__MAX_CONNS` stays 14 and `POSTGRES_MAX_CONNECTIONS` stays 300.

### Roll back to v0.9.0

1. If the provider is `ses`, do the steps of "From `ses` to `smtp`".
2. Check out the release `v0.9.0`. It has the email image `0.1.1`. Remove the file `compose.ses.yaml` if it stays in the folder. The release `v0.9.0` requires these 4 variables with `:?`. Make sure that `.env` has them: `EMAIL_PROVIDER=smtp`, `EMAIL_SMTP_HOST`, `EMAIL_SMTP_PORT`, and `EMAIL_SMTP_TLS`. If you use `EMAIL_SMTP_TLS=none`, also set `EMAIL_SMTP_ALLOW_INSECURE=true`.
3. Run `docker compose up -d --remove-orphans`.
4. Remove `EMAIL_BIND`, `EMAIL_PORT`, `EMAIL_TRUSTED_PROXIES`, and the SES lines from `.env`. If you used a static key, deactivate the AWS access key in IAM.
5. The table `provider_notifications`, the secret `ses/secret-access-key`, and the suppressions stay. The migrate package reports the database as ahead and applies no migration, so the image `0.1.1` starts. The image `0.1.1` reads the recipient states `delivered`, `bounced`, and `complained`.

## Upgrade from v0.8.0 to v0.9.0

The release `v0.9.0` adds the email service `0.1.1` and the optional Mailpit profile. It changes the default of `POSTGRES_MAX_CONNECTIONS` from `250` to `300`. The email service is a fifth service role, and 5 times 50 is not lower than 250. Do these steps in this order:

1. Make a backup of the databases and of the folder `secrets/`.
2. Get the files of the release `v0.9.0`.
3. In `.env`, add `email` to `CONSTELLATION_SERVICES` and to `VALKEY_SCRIPTING_SERVICES`. Add `EMAIL_DB_PASSWORD`, `EMAIL_DB_PASSWORD_URLENCODED`, `EMAIL_VALKEY_PASSWORD`, `EMAIL_CLIENT_KEY_FILE`, `EMAIL_CLIENT_KEY_ID`, `EMAIL_SECRETS_MASTER_KEY_FILE`, `EMAIL_SECRETS_MASTER_KEY_ID`, `EMAIL_PROVIDER=smtp`, `EMAIL_SMTP_HOST`, `EMAIL_SMTP_PORT`, `EMAIL_SMTP_TLS`, and `EMAIL_SMTP_ALLOW_INSECURE`. With the provider `smtp`, the email service needs `EMAIL_SMTP_HOST` and does not start without it.
4. If `.env` sets `POSTGRES_MAX_CONNECTIONS`, set it to 300 or more. An install with no value gets the new default.
5. Run `bash scripts/new-service-client.sh email events:producer`. Set the owner of the key as the script says. Restart identity: `docker compose restart identity`.
6. Make the master key file of the email service with its mode (see "Email service"). Set `EMAIL_SECRETS_MASTER_KEY_FILE` and `EMAIL_SECRETS_MASTER_KEY_ID`.
7. Run `docker compose pull`. Run `docker compose up -d`. The two provisioning services run first. They make the database, the role, and the Valkey user of the email service, and they register `email` in `audit.apps`.
8. If the SMTP server needs a login, set `EMAIL_SMTP_USERNAME`, run `docker compose run --rm -T email secrets put smtp/password < <file>`, and run `docker compose restart email`.
9. Make the sender rule and the template with a token that has the role `email:admin`.
10. Examine the states with `docker compose ps`. The service `email` shows `healthy`.

### Roll back to v0.8.0

1. Remove `email` from `CONSTELLATION_SERVICES` and from `VALKEY_SCRIPTING_SERVICES` in `.env`. Remove the email variables from `.env`.
2. Remove the entry `email` from `secrets/identity-clients.yaml`. Delete the key file `secrets/email-client-key.pem`. Restart identity with `docker compose restart identity`. Identity reads the clients file only at the start.
3. As the admin user of Valkey, run `ACL DELUSER email` and `SREM audit.apps email`. Then run `ACL SAVE`. The Valkey user can otherwise still write to `audit.stream:email` and `events.stream:email`.
4. Run `docker compose up -d --remove-orphans`.
5. Keep the file `secrets/email-master-key` while the database `email` exists, because the stored secrets need it.
6. Optional: to remove the data, drop the database `email` and the role `email` in PostgreSQL. Do a backup first. This step deletes the messages, the templates, the sender rules, and the stored SMTP password. To keep the data and block access, run `ALTER ROLE email NOLOGIN`.

## Upgrade from v0.7.0 to v0.8.0

The release `v0.8.0` changes the helpdesk image from `0.1.0` to `0.2.0`. The new version has an MCP server. It needs the new variable `HELPDESK_PUBLIC_BASE_URL`. Do these steps in this order:

1. Make a backup of the databases and of the folder `secrets/`.
2. Get the files of the release `v0.8.0`.
3. In `.env`, add `HELPDESK_PUBLIC_BASE_URL`. See "Helpdesk service" for the rule. Until the variable exists, each Compose command stops with an error that names the variable. Optional: `HELPDESK_MCP_ALLOWED_ORIGINS`.
4. Run `docker compose pull`.
5. Run `docker compose up -d`. This starts the helpdesk `0.2.0`.
6. Examine the states with `docker compose ps`. The service `helpdesk` shows `healthy`.

### Roll back to v0.7.0

1. Get the files of the release `v0.7.0`.
2. Run `docker compose up -d`. The helpdesk `0.1.0` ignores the new variables. The helpdesk `0.2.0` made no database change that `0.1.0` cannot read. Read the release notes of the helpdesk before you roll back.

## Upgrade from v0.6.0 to v0.7.0

The release `v0.7.0` adds the helpdesk service `0.1.0`. It also changes the default of `POSTGRES_MAX_CONNECTIONS` from `200` to `250`. The helpdesk is a fourth service role, and 4 times 50 is not lower than 200. Do these steps in this order:

1. Make a backup of the databases and of the folder `secrets/`.
2. Get the files of the release `v0.7.0`.
3. In `.env`, add `helpdesk` to `CONSTELLATION_SERVICES`. Add `HELPDESK_DB_PASSWORD`, `HELPDESK_DB_PASSWORD_URLENCODED`, `HELPDESK_VALKEY_PASSWORD`, `HELPDESK_CLIENT_KEY_FILE`, and `HELPDESK_CLIENT_KEY_ID`. Until these values exist, each Compose command stops with an error that names the variable. Optional: `HELPDESK_BIND`, `HELPDESK_PORT`, and `HELPDESK_TRUSTED_PROXIES`.
4. If `.env` sets `POSTGRES_MAX_CONNECTIONS`, set it to 250 or more. An install with no value gets the new default. Keep the number of services times `SERVICE_DB_CONNECTION_LIMIT` lower than this value.
5. Run `bash scripts/new-service-client.sh helpdesk events:producer`. Set the owner of the key as the script says. The script changes the clients file, so restart identity: `docker compose restart identity`. A change of the clients file needs a restart of identity.
6. Run `docker compose pull`.
7. Run `docker compose run --rm provision-postgres` and `docker compose run --rm provision-valkey`. This makes the database, the role, and the Valkey user of the helpdesk, and it registers `helpdesk` in `audit.apps`.
8. Run `docker compose up -d`. If you changed `POSTGRES_MAX_CONNECTIONS`, this restarts PostgreSQL.
9. Examine the states with `docker compose ps`. The service `helpdesk` shows `healthy`.

### Roll back to v0.6.0

1. Get the files of the release `v0.6.0`.
2. Remove the entry `helpdesk` from `secrets/identity-clients.yaml`. Delete the key file `secrets/helpdesk-client-key.pem`. Restart identity with `docker compose restart identity`. Identity reads the clients file only at the start. Until the restart, the helpdesk client can still get tokens.
3. As the admin user of Valkey, run `ACL DELUSER helpdesk` and `SREM audit.apps helpdesk`. Then run `ACL SAVE`. The Valkey user can otherwise still write to `audit.stream:helpdesk` and `events.stream:helpdesk`.
4. In `.env`, remove `helpdesk` from `CONSTELLATION_SERVICES`. Remove `HELPDESK_DB_PASSWORD`, `HELPDESK_DB_PASSWORD_URLENCODED`, `HELPDESK_VALKEY_PASSWORD`, `HELPDESK_CLIENT_KEY_FILE`, and `HELPDESK_CLIENT_KEY_ID`. Remove the other helpdesk variables.
5. Run `docker compose up -d --remove-orphans`.
6. Optional: to remove the data, drop the database `helpdesk` and the role `helpdesk` in PostgreSQL. Do a backup first. To keep the data and block access, run `ALTER ROLE helpdesk NOLOGIN`.

## Upgrade from v0.5.0 to v0.6.0

The release `v0.6.0` uses identity `0.9.1` and events `0.2.1`. Both images use `constellation-platform-go` `v0.9.0`. They write only the streams `audit.stream:<app>`. The release deletes the two transition selectors for the set `audit.streams` from each Valkey user. A custom producer must use `constellation-platform-go` `v0.9.0` or later before you upgrade. An older producer logs a warning for each `SADD audit.streams`. Do these steps in this order:

1. Make a backup of the databases and of the folder `secrets/`.
2. Get the files of the release `v0.6.0`.
3. Run `docker compose pull`.
4. Run `docker compose run --rm provision-valkey`. Each run replaces all selectors of each user. Identity `0.9.0` and events `0.2.0` still run until step 5. They log the warning `streams: cannot add the app to the audit index`. This warning is normal. No audit entry is lost.
5. Run `docker compose up -d`. This starts identity `0.9.1` and events `0.2.1`.
6. As the admin user, run these checks. `<reader>` is the user that `AUDIT_STREAM_READER` names (default `audit`).
   - `ACL DRYRUN <svc> SADD audit.streams x` returns a text that has `no permissions` for each service.
   - `ACL DRYRUN <reader> SSCAN audit.streams 0` returns a text that has `no permissions`.
   - Run `ACL USERS`. Do the `ACL DRYRUN <user> SADD audit.streams x` check for each user in the list, also for a user that you deleted from `CONSTELLATION_SERVICES` before the upgrade. The provision script does not delete an ACL user, thus such a user keeps its `v0.5.0` rule. Delete each old user that you do not use with `ACL DELUSER <user>`, then run `ACL SAVE`.
7. Optional: as the admin user, run `DEL audit.streams`. The set has no effect on the discovery, and no active service user can write it again. The delete has a lasting effect after this release.

Use the identity and events images of this release. Older producers log a warning for each `SADD audit.streams`.

### Roll back to v0.5.0

1. Get the files of the release `v0.5.0`.
2. Run `docker compose pull`.
3. Run `docker compose run --rm provision-valkey`. The script of `v0.5.0` gives the transition selectors again.
4. Run `docker compose up -d`.

A previous `DEL audit.streams` has no effect on the discovery, because the audit image `0.2.0` reads only `audit.apps`.
