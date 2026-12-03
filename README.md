# constellation-deploy

Deployment files of the Constellation platform.

## Compose base

`compose.yaml` runs PostgreSQL, Valkey, and the Grafana LGTM stack (OpenTelemetry Collector, Prometheus, Loki, Tempo, and Grafana) on one host. A provisioning step makes one PostgreSQL database and role, and one Valkey ACL user, for each platform service. The first platform services are `identity`, the identity provider, `events`, the events service, `audit`, the audit service, `helpdesk`, the helpdesk service, `email`, the email service, and `pager`, the pager service. The service `backup` runs a scheduled, encrypted backup of all service databases. Override files add the restore job, an S3 target, the SES port (`compose.ses.yaml`), and the helpdesk web form (`compose.webform.yaml`). See `docs/compose.md`. The profile `mailpit` adds an SMTP test server.

```sh
cp .env.example .env
# Replace each "change-me" value in .env.
# Make the master key of identity.
install -d -m 0700 secrets
chmod 0700 secrets
openssl rand -base64 32 > secrets/identity-master-key
# On Linux: sudo chown 65532:65532 secrets/identity-master-key && chmod 0400 secrets/identity-master-key
# Where you cannot change the owner: chmod 0444 secrets/identity-master-key (see docs/compose.md).
# Make the client keys of the events, audit, helpdesk, email, and pager services and the clients file of identity.
bash scripts/new-service-client.sh events
bash scripts/new-service-client.sh audit
bash scripts/new-service-client.sh helpdesk events:producer email:sender email:inbound_reader
bash scripts/new-service-client.sh email events:producer
bash scripts/new-service-client.sh pager events:producer email:sender
# Make the public client of the helpdesk UI. The UI is at HELPDESK_PUBLIC_BASE_URL.
bash scripts/new-public-client.sh helpdesk-ui helpdesk "$(sed -n 's/^HELPDESK_PUBLIC_BASE_URL=//p' .env | tr -d "\"'\r")"
# Make the intake token of Grafana for the pager (see docs/compose.md).
printf 'pgi_%s' "$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\r\n')" > secrets/pager-grafana-token
# On Linux: sudo chown 65532:0 secrets/pager-grafana-token && chmod 0440 secrets/pager-grafana-token
# Make the master key of the email service and set EMAIL_SMTP_HOST (or select the SES provider) in .env (see docs/compose.md).
openssl rand -base64 32 > secrets/email-master-key
# Make the master key of the pager (see docs/compose.md).
openssl rand -base64 32 > secrets/pager-master-key
# On Linux: sudo chown 65532:65532 secrets/events-client-key.pem secrets/audit-client-key.pem secrets/helpdesk-client-key.pem secrets/email-client-key.pem secrets/email-master-key secrets/pager-client-key.pem secrets/pager-master-key
# Where you cannot change the owner: chmod 0444 secrets/*-client-key.pem (see docs/compose.md).
docker compose up -d
docker compose ps
```

See [docs/compose.md](docs/compose.md) for the configuration, the identity setup, the service template, and the steps to add a service.

## Tests

```sh
bash scripts/check-compose.sh      # Static checks
bash tests/new-service-client-cases.sh  # Tests of the client key script
bash tests/new-public-client-cases.sh   # Tests of the public client script
bash tests/check-compose-cases.sh  # Negative cases of the static checks
bash scripts/smoke-test.sh         # Live containers (needs Docker)
```

Lint: `yamllint --strict .`, `shellcheck` on each `*.sh` file, and `actionlint`.

CI calls the Compose workflow of `techorionai/constellation-ci`.
