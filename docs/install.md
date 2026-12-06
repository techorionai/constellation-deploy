# Install the platform

This page tells how to install the platform with Docker Compose. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Requirements](#requirements)
- [Install](#install)

## Requirements

- Docker Engine with Docker Compose 2.38 or later.
- `openssl` to make passwords, the master key of identity, and the client keys of services.
- `jq` for the smoke test of the webhooks.

## Install

1. Copy the example file: `cp .env.example .env`.
2. Protect the file: `chmod 600 .env`.
3. Replace each `change-me` value in `.env` with a new password. To make a password, run `openssl rand -base64 32`. The containers reject the placeholder `change-me` and each password with fewer than 12 characters, and they do not start. This includes `GRAFANA_SECRET_KEY`. Set `IDENTITY_DB_PASSWORD_URLENCODED` to the URL-encoded form of `IDENTITY_DB_PASSWORD`. A password from `openssl rand -base64 32` can have the characters `+`, `/`, and `=`, so encode it. Set `BACKUP_AGE_RECIPIENT` to the public key of an age key pair (see ["Backup and restore"](operations.md#backup-and-restore)). The service `backup` does not start with the value `change-me`.
4. Make the master key of identity (see ["Identity"](identity.md#identity)). Make the master key of the events service (see ["Events service"](events.md#events-service)), the master key of the email service (see ["Email service"](email.md#email-service)), and the master key of the pager (see ["Pager service"](pager.md#pager-service)) too. The events service does not start without its master key:

   ```sh
   install -d -m 0700 secrets
   chmod 0700 secrets
   openssl rand -base64 32 > secrets/identity-master-key
   openssl rand -base64 32 > secrets/events-master-key
   openssl rand -base64 32 > secrets/email-master-key
   openssl rand -base64 32 > secrets/pager-master-key
   ```

   Then set the owner and the mode of the files (see ["Master key"](identity.md#master-key), "Events service", "Email service", and "Pager service").

5. Make the client keys of the events, audit, helpdesk, email, and pager services, the public client of the helpdesk UI, and the clients file of identity (see ["Service clients"](clients.md#service-clients) and "Public clients"). Run this step before `docker compose up -d`. Without the clients file, identity does not start, and Docker makes no directory at the missing path.

   ```sh
   bash scripts/new-service-client.sh events
   bash scripts/new-service-client.sh audit
   bash scripts/new-service-client.sh helpdesk events:producer email:sender email:inbound_reader
   bash scripts/new-service-client.sh email events:producer
   bash scripts/new-service-client.sh pager events:producer email:sender
   bash scripts/new-public-client.sh helpdesk-ui helpdesk "$(sed -n 's/^HELPDESK_PUBLIC_BASE_URL=//p' .env | tr -d "\"'\r")"
   ```

   The last command reads `HELPDESK_PUBLIC_BASE_URL` from `.env`. Set it in `.env` first. The command removes quotes and CR characters from the value. The script refuses a value that is not a correct base URL. The default value `http://localhost:8081` is for local use only. For a public install, set the real `https://` URL first, because the script cannot change an entry later.

   Then set the owner of the key as the script prints (`sudo chown 65532:65532 secrets/events-client-key.pem secrets/audit-client-key.pem secrets/helpdesk-client-key.pem secrets/email-client-key.pem secrets/pager-client-key.pem secrets/pager-master-key`). Set the owner of `secrets/events-master-key` the same way and use `chmod 0400` on it. On Docker Desktop, use the fallback in ["Service clients"](clients.md#service-clients).

   Make the intake token of Grafana for the pager (see ["Pager service"](pager.md#pager-service)):

   ```sh
   printf 'pgi_%s' "$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\r\n')" > secrets/pager-grafana-token
   # On Linux: sudo chown 65532:0 secrets/pager-grafana-token && chmod 0440 secrets/pager-grafana-token
   # On Docker Desktop: chmod 0444 secrets/pager-grafana-token and chmod 0700 secrets
   ```

   Also set `EMAIL_SMTP_HOST` in `.env` to the host of your SMTP server, or select the SES provider (see ["Select the email provider"](email.md#select-the-email-provider)). The value `change-me` makes each send fail (see ["Email service"](email.md#email-service)). For a local test, use Mailpit (see ["Mailpit"](email.md#mailpit)).

6. Start the base: `docker compose up -d`.
7. Examine the states: `docker compose ps`. At the first start, Grafana can need up to 15 minutes to be `healthy`. The services `postgres`, `valkey`, `prometheus`, `grafana`, `identity`, `events`, `audit`, `helpdesk`, `email`, `pager`, and `backup` show `healthy`. With the profile `mailpit`, the service `mailpit` also shows `healthy`. The collector, Loki, and Tempo show `running`, because their images have no shell for a health check. The services `provision-postgres`, `provision-valkey`, and `pager-import-grafana-source` show `exited (0)`.
8. Open Grafana at `http://127.0.0.1:3000`. Log in with `GRAFANA_ADMIN_USER` and `GRAFANA_ADMIN_PASSWORD`.

Use `docker compose up -d` and not `docker compose up -d --wait` for the base. Compose 5 returns an error for `--wait` when a one-shot service exits and no other service depends on it. A service block that depends on both provisioning services (see ["Add a service"](clients.md#add-a-service)) works with `--wait`.
