# constellation-deploy

Deployment files of the Constellation platform.

## Local quick start

These steps run the whole platform on one computer with Docker. They are for a test or a demo. They do not make a public install (see the [Docker Compose docs](docs/compose.md)).

1. Requirements: Docker with Compose, `bash`, and `openssl`. On Windows, use Git Bash or WSL. In WSL, keep the repository on the Linux file system, so that `chmod` works. See [Requirements](docs/install.md#requirements).
2. Windows only: if `secrets/identity-clients.yaml` is a directory, remove it. Docker Desktop makes this directory when the file is missing at the first `up`.
3. Make the `.env` file. Each `change-me` password gets a new value. A hex value needs no URL encoding, so the `_URLENCODED` value is the same value. Then set the Mailpit values and the web form key. Keep `IDENTITY_ISSUER=http://localhost:8080` and `HELPDESK_PUBLIC_BASE_URL=http://localhost:8081`.

   ```sh
   cp .env.example .env
   chmod 600 .env
   for name in $(sed -n 's/^\([A-Z_]*PASSWORD\)=change-me$/\1/p;s/^\(GRAFANA_SECRET_KEY\)=change-me$/\1/p' .env); do
     value="$(openssl rand -hex 24)"
     sed -i.bak "s/^${name}=change-me\$/${name}=${value}/;s/^${name}_URLENCODED=change-me\$/${name}_URLENCODED=${value}/" .env
   done
   sed -i.bak 's/^EMAIL_SMTP_HOST=.*/EMAIL_SMTP_HOST=mailpit/;s/^EMAIL_SMTP_PORT=.*/EMAIL_SMTP_PORT=1025/;s/^EMAIL_SMTP_TLS=.*/EMAIL_SMTP_TLS=none/;s/^EMAIL_SMTP_ALLOW_INSECURE=.*/EMAIL_SMTP_ALLOW_INSECURE=true/;s/^# HELPDESK_WEBFORM_KEY_FILE=/HELPDESK_WEBFORM_KEY_FILE=/' .env
   echo 'COMPOSE_PROFILES=mailpit' >> .env
   rm -f .env.bak
   ```

4. Make the secrets: the master keys of identity, events, email, and pager, the service clients, the public client `helpdesk-ui`, the intake token of Grafana for the pager, the web form key, and the backup key pair. The `make_keys` function of `scripts/smoke-test.sh` makes the same files.

   ```sh
   install -d -m 0700 secrets
   chmod 0700 secrets
   for key in identity events email pager; do openssl rand -base64 32 > "secrets/$key-master-key"; done
   bash scripts/new-service-client.sh events
   bash scripts/new-service-client.sh audit
   bash scripts/new-service-client.sh helpdesk events:producer email:sender email:inbound_reader
   bash scripts/new-service-client.sh email events:producer
   bash scripts/new-service-client.sh pager events:producer email:sender
   bash scripts/new-public-client.sh helpdesk-ui helpdesk "$(sed -n 's/^HELPDESK_PUBLIC_BASE_URL=//p' .env | tr -d "\"'\r")"
   printf 'pgi_%s' "$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\r\n')" > secrets/pager-grafana-token
   openssl rand -base64 48 > secrets/helpdesk-webform-key
   ```

   Make the backup key pair:

   ```sh
   install -d -m 0700 backup-keys
   docker run --rm --user "$(id -u)" -v "$PWD/backup-keys:/out" \
     ghcr.io/techorionai/constellation-backup:0.2.0 keygen --out /out/backup.agekey
   ```

   Git Bash on Windows. This block replaces the key pair block above:

   ```sh
   install -d -m 0700 backup-keys
   MSYS_NO_PATHCONV=1 docker run --rm --user "$(id -u)" -v "$(cygpath -m "$PWD")/backup-keys:/out" \
     ghcr.io/techorionai/constellation-backup:0.2.0 keygen --out /out/backup.agekey
   ```

   Copy the recipient (`age1...`) that the last command prints to `BACKUP_AGE_RECIPIENT` in `.env`. The service `backup` does not start with the value `change-me`. Keep the file `backup-keys/backup.agekey` out of the repository.

   Notes for step 4:

   - In Git Bash, the command `install -d -m 0700` can print "Permission denied". It still makes the folder. Continue.
   - The client scripts print "Next steps" lines with `sudo chown` and "Restart identity". These lines apply to a stack that runs. For a new install, identity does not run yet. Ignore these lines and continue with step 5.

5. File modes. On Linux, run these commands. The commands cover all key files, including `helpdesk-webform-key` and the master keys:

   ```sh
   sudo chown 65532:65532 secrets/*-master-key secrets/*-client-key.pem secrets/helpdesk-webform-key
   sudo chmod 0400 secrets/*-master-key secrets/*-client-key.pem secrets/helpdesk-webform-key
   sudo chown 65532:0 secrets/pager-grafana-token
   sudo chmod 0440 secrets/pager-grafana-token
   ```

   On Docker Desktop, run `chmod 0444` on all key files in `secrets/` and keep the mode `0700` on the folder `secrets/`. See [Install](docs/install.md#install) for the reason.
6. Start the stack. Run `docker compose ps` until the services are `healthy`:

   ```sh
   docker compose -f compose.yaml -f compose.webform.yaml up -d
   docker compose ps
   ```

   Notes for step 6:

   - At the first start, Grafana can need up to 15 minutes to be `healthy`. It shows `health: starting` in this time. Wait. No other service waits for Grafana.
   - The collector, Loki, and Tempo show `running` and not `healthy`, because their images have no shell for a health check. This is normal.
   - Log lines such as "will retry" are normal during the start.
   - If `provision-postgres` fails with `password authentication failed`, an old volume of the same project keeps an old password. See [Troubleshooting: `provision-postgres` gives `password authentication failed`](docs/operations.md#troubleshooting-provision-postgres-gives-password-authentication-failed).

7. Make the first admin. Open the link that the command prints and make the admin:

   ```sh
   docker compose exec identity /identity setup-link
   ```

   Git Bash on Windows:

   ```sh
   MSYS_NO_PATHCONV=1 docker compose exec identity /identity setup-link
   ```

8. Give the admin a helpdesk role. Run it after `helpdesk` is `healthy`, because the role must be in the published manifest:

   ```sh
   docker compose exec identity /identity assign-role <admin email> helpdesk:admin
   ```

   Git Bash on Windows:

   ```sh
   MSYS_NO_PATHCONV=1 docker compose exec identity /identity assign-role <admin email> helpdesk:admin
   ```

   The admin must log in again in the helpdesk UI after this step. A token that was issued before the change does not have the new scopes.
9. Make the sender rules. Use the values of `HELPDESK_EMAIL_FROM`, `PAGER_EMAIL_FROM`, and `IDENTITY_EMAIL_FROM` in `.env`:

   ```sh
   docker compose run --rm --no-deps -T email sender-rules create --app helpdesk --kind address --value <HELPDESK_EMAIL_FROM>
   docker compose run --rm --no-deps -T email sender-rules create --app pager --kind address --value <PAGER_EMAIL_FROM>
   docker compose run --rm --no-deps -T email sender-rules create --app identity --kind address --value <IDENTITY_EMAIL_FROM>
   ```

   Each command prints `created <id>` or `exists <id>` in about 10 seconds. If a command does not end or stops with an error, see [Troubleshooting: an email CLI command does not end](docs/email.md#troubleshooting-an-email-cli-command-does-not-end).

10. Add users and agents. This example invites a support agent. Identity sends the invite email through the email service. With the profile `mailpit`, open Mailpit at `http://127.0.0.1:8025`, open the invite email, and use the link to set a password:

    ```sh
    docker compose exec identity /identity invite agent@example.com helpdesk:support_agent
    ```

    Git Bash on Windows:

    ```sh
    MSYS_NO_PATHCONV=1 docker compose exec identity /identity invite agent@example.com helpdesk:support_agent
    ```

    The roles, the agents, and the errors are in the section [Add users and agents](docs/identity.md#add-users-and-agents).
11. Open the URLs in the table below.
12. Optional: run `bash scripts/smoke-test.sh`. It uses its own Compose project, so it does not change the local data. It needs `jq`. It can take up to about 30 minutes on a slow host. The variable `SMOKE_UP_TIMEOUT` (seconds, default 1800) changes the limit of the check I1.
13. Stop the stack with `docker compose -f compose.yaml -f compose.webform.yaml down`. The command `down -v` also removes all data.

| URL | What it shows |
| --- | ------------- |
| `http://localhost:8081` | Helpdesk UI: tickets with the SLA column, the ticket page with the SLA panel and the reply form, customers, and the SLA policy page `/settings/sla` (role `helpdesk:admin`). |
| `http://localhost:8081/support` | The public web form. It needs `compose.webform.yaml`. |
| `http://localhost:8080/account/security` | Identity account pages: password, TOTP, passkeys, recovery codes. |
| `http://127.0.0.1:3000` | Grafana: logs, traces, and metrics in Explore. No dashboards yet. |
| `http://127.0.0.1:8025` | Mailpit: the emails that the platform sends. |

Windows notes:

- Use `localhost`, not `127.0.0.1`, for identity and the helpdesk. The login redirect and passkeys need the same host as `IDENTITY_ISSUER` and `HELPDESK_PUBLIC_BASE_URL`.
- Git Bash changes an argument that starts with `/`. The Git Bash blocks of the steps have `MSYS_NO_PATHCONV=1`. Put it also before other `docker compose exec identity /identity ...` commands, for example in [Add users and agents](docs/identity.md#add-users-and-agents).
- `.gitattributes` sets LF line endings for `.env.example` and `tests/smoke.env`. A clone that existed before this rule can have CRLF in these files, and the `sed` commands of step 3 then do not match. Get an LF copy of these 2 files: `rm .env.example tests/smoke.env && git checkout -- .env.example tests/smoke.env`. Do this only if you have no local changes in these files. Or run `sed -i 's/\r$//' .env.example` before step 3.
- On NTFS, `chmod` does not protect the files. Keep the repository in a folder that only your user can read, or use WSL.
- Repeat the 2 `-f` options in each `docker compose` command that changes the helpdesk. Without `compose.webform.yaml`, Compose starts the helpdesk again with the web form off. Do not use `COMPOSE_FILE` with `:` on Windows.

## Compose base

`compose.yaml` runs PostgreSQL, Valkey, and the Grafana LGTM stack (OpenTelemetry Collector, Prometheus, Loki, Tempo, and Grafana) on one host. A provisioning step makes one PostgreSQL database and role, and one Valkey ACL user, for each platform service. The first platform services are `identity`, the identity provider, `events`, the events service, `audit`, the audit service, `helpdesk`, the helpdesk service, `email`, the email service, and `pager`, the pager service. The service `backup` runs a scheduled, encrypted backup of all service databases. Override files add the restore job, an S3 target, the SES port (`compose.ses.yaml`), and the helpdesk web form (`compose.webform.yaml`). See the [Docker Compose docs](docs/compose.md). The profile `mailpit` adds an SMTP test server.

```sh
cp .env.example .env
# Replace each "change-me" value in .env.
# Make the master key of identity.
install -d -m 0700 secrets
chmod 0700 secrets
openssl rand -base64 32 > secrets/identity-master-key
# On Linux: sudo chown 65532:65532 secrets/identity-master-key && chmod 0400 secrets/identity-master-key
# Where you cannot change the owner: chmod 0444 secrets/identity-master-key (see docs/identity.md).
# Make the client keys of the events, audit, helpdesk, email, and pager services and the clients file of identity.
bash scripts/new-service-client.sh events
bash scripts/new-service-client.sh audit
bash scripts/new-service-client.sh helpdesk events:producer email:sender email:inbound_reader
bash scripts/new-service-client.sh email events:producer
bash scripts/new-service-client.sh pager events:producer email:sender
# Make the public client of the helpdesk UI. The UI is at HELPDESK_PUBLIC_BASE_URL.
bash scripts/new-public-client.sh helpdesk-ui helpdesk "$(sed -n 's/^HELPDESK_PUBLIC_BASE_URL=//p' .env | tr -d "\"'\r")"
# Make the intake token of Grafana for the pager (see docs/pager.md).
printf 'pgi_%s' "$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\r\n')" > secrets/pager-grafana-token
# On Linux: sudo chown 65532:0 secrets/pager-grafana-token && chmod 0440 secrets/pager-grafana-token
# Make the master key of the events service.
openssl rand -base64 32 > secrets/events-master-key
# Make the master key of the email service and set EMAIL_SMTP_HOST (or select the SES provider) in .env (see docs/email.md).
openssl rand -base64 32 > secrets/email-master-key
# Make the master key of the pager (see docs/pager.md).
openssl rand -base64 32 > secrets/pager-master-key
# On Linux: sudo chown 65532:65532 secrets/events-client-key.pem secrets/audit-client-key.pem secrets/helpdesk-client-key.pem secrets/email-client-key.pem secrets/email-master-key secrets/events-master-key secrets/pager-client-key.pem secrets/pager-master-key
# Where you cannot change the owner: chmod 0444 secrets/*-client-key.pem (see docs/clients.md).
docker compose up -d
docker compose ps
```

See the [Docker Compose docs](docs/compose.md) for all pages. The configuration is in [docs/configuration.md](docs/configuration.md), the identity setup is in [docs/identity.md](docs/identity.md), and the service template and the steps to add a service are in [docs/clients.md](docs/clients.md#add-a-service).

## Documentation

The [Docker Compose docs](docs/compose.md) have one page for each topic. Each page has a contents list at the top.

- [Install the platform](docs/install.md)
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
bash scripts/smoke-test.sh         # Live containers (needs Docker). Up to about 30 minutes on a slow host. SMOKE_UP_TIMEOUT changes the limit of I1.
```

Lint: `yamllint --strict .`, `shellcheck` on each `*.sh` file, and `actionlint`.

CI calls the Compose workflow of [`techorionai/constellation-ci`](https://github.com/techorionai/constellation-ci).
