# Install the platform

This page is the one install procedure for the platform with Docker Compose. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Requirements](#requirements)
- [Install](#install)
  - [Step 0. Get the files of a release](#step-0-get-the-files-of-a-release)
  - [Step 1. Check the requirements](#step-1-check-the-requirements)
  - [Step 2. Remove a wrong clients file directory (Windows)](#step-2-remove-a-wrong-clients-file-directory-windows)
  - [Step 3. Make the .env file](#step-3-make-the-env-file)
  - [Step 4. Make the secrets](#step-4-make-the-secrets)
  - [Step 5. Set the file modes](#step-5-set-the-file-modes)
  - [Step 6. Start the stack](#step-6-start-the-stack)
  - [Step 7. Make the first admin](#step-7-make-the-first-admin)
  - [Step 8. Give the admin a helpdesk role](#step-8-give-the-admin-a-helpdesk-role)
  - [Step 9. Make the sender rules](#step-9-make-the-sender-rules)
  - [Step 10. Add users and agents](#step-10-add-users-and-agents)
  - [Step 11. Open the URLs](#step-11-open-the-urls)
  - [Step 12. Run the smoke test (optional)](#step-12-run-the-smoke-test-optional)
  - [Step 13. Stop the stack](#step-13-stop-the-stack)
- [URLs](#urls)
- [Windows notes](#windows-notes)
- [Troubleshooting](#troubleshooting)

## Requirements

- Docker Engine with Docker Compose 2.38 or later.
- `git`, to get the files of a release.
- `bash` and `openssl` to make passwords, the master keys of the services, and the client keys of services. On Windows, use Git Bash or WSL. In WSL, keep the repository on the Linux file system, so that `chmod` works.
- `jq` for the smoke test of the webhooks (step 12).

## Install

These steps run the whole platform on one computer with Docker. This is the local mode. It uses Mailpit as the SMTP server and `localhost` as the host name. A box in step 3 gives the changes for a host with a real SMTP server and a public name. Each step ends with one line that starts with `You should see:`. If the output of a step is not the same, go to the [troubleshooting table](#troubleshooting).

### Step 0. Get the files of a release

Clone the repository and check out the latest release tag. Get the tag from the [releases page](https://github.com/techorionai/constellation-deploy/releases). You can also use the command `git tag --sort=-v:refname | head -n 1` after the clone. Replace `<X.Y.Z>` with the version.

```sh
git clone https://github.com/techorionai/constellation-deploy.git
cd constellation-deploy
git checkout v<X.Y.Z>
```

Continue with the file `docs/install.md` of the checked-out tag. You can also open the file at the tag on GitHub. Do not use the file on the branch `main`. The files of a release tag go with the image versions of that release. The branch `main` can have changes that are not in a release. The file `.gitattributes` sets LF line endings for the files that the steps read, so a Windows admin does not need a `core.autocrlf` setting.

You should see: the command `git describe --tags` prints the tag that you chose, for example `v0.21.1`.

### Step 1. Check the requirements

Make sure that the tools of the [requirements](#requirements) are present:

```sh
docker compose version
openssl version
bash --version
```

You should see: each command prints a version, and the version of Docker Compose is 2.38 or later.

### Step 2. Remove a wrong clients file directory (Windows)

Windows only. If `secrets/identity-clients.yaml` is a directory, remove it. Docker Desktop makes this directory when the file is missing at the first `up`. At a first install, the folder `secrets/` does not exist and you do nothing.

You should see: no directory with the name `secrets/identity-clients.yaml`. The command `ls -ld secrets/identity-clients.yaml` prints an error, or a line that does not start with `d`.

### Step 3. Make the .env file

Each `change-me` password gets a new value. A hex value needs no URL encoding, so the `_URLENCODED` value is the same value. Then set the Mailpit values and the web form key. Keep `IDENTITY_ISSUER=http://localhost:8080` and `HELPDESK_PUBLIC_BASE_URL=http://localhost:8081`.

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

The containers reject the placeholder `change-me` and each password with fewer than 12 characters, and they do not start. This includes `GRAFANA_SECRET_KEY`. The only `change-me` value that remains is `BACKUP_AGE_RECIPIENT`. Step 4 sets it.

> Host mode. Use these changes for a host with a real SMTP server and a public name:
>
> - Run the `for` loop of the block above. Do not run the `sed` command for the Mailpit values and do not run the `echo` command, because the profile `mailpit` must stay off.
> - Set `EMAIL_SMTP_HOST`, `EMAIL_SMTP_PORT`, `EMAIL_SMTP_TLS`, and `EMAIL_SMTP_USERNAME` in `.env` for your SMTP server (see [SMTP variables](email.md#smtp-variables)). For the SES provider, see [Select the email provider](email.md#select-the-email-provider).
> - For the web form, remove the `# ` before `HELPDESK_WEBFORM_KEY_FILE`.
> - Set `IDENTITY_ISSUER` and `HELPDESK_PUBLIC_BASE_URL` to the `https://` URLs of your names before step 4. The script of step 4 reads `HELPDESK_PUBLIC_BASE_URL` and cannot change an entry later.
> - Put a TLS reverse proxy in front of identity and the helpdesk. Compose has no proxy. See [Issuer, port, and clients file](identity.md#issuer-port-and-clients-file) and [Helpdesk UI](helpdesk.md#helpdesk-ui).
> - Keep `IDENTITY_BIND`, `HELPDESK_BIND`, and `GRAFANA_BIND` on `127.0.0.1`, unless the proxy runs on another host.

You should see: the command `grep -c '^[A-Z_]*=change-me$' .env` prints `1`. The one value is `BACKUP_AGE_RECIPIENT`.

### Step 4. Make the secrets

Make the secrets: the master keys of identity, events, email, and pager, the service clients, the public client `helpdesk-ui`, the intake token of Grafana for the pager, the web form key, and the backup key pair. The `make_keys` function of `scripts/smoke-test.sh` makes the same files.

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

Copy the recipient (`age1...`) that the last command prints to `BACKUP_AGE_RECIPIENT` in `.env`. The service `backup` does not start with the value `change-me`. Keep the file `backup-keys/backup.agekey` out of the repository. For the use of the key pair, see [Make the key pair](operations.md#make-the-key-pair).

Notes for step 4:

- In Git Bash, the command `install -d -m 0700` can print "Permission denied". It still makes the folder. Continue.
- The client scripts print "Next steps" lines with `sudo chown` and "Restart identity". These lines apply to a stack that runs. For a new install, identity does not run yet. Ignore these lines and continue with step 5.
- For more about the keys and the clients, see [Master key](identity.md#master-key), [Service clients](clients.md#service-clients), and [Public clients](clients.md#public-clients).

You should see: the folder `secrets/` has the 4 master key files, the 5 client key files `*-client-key.pem`, `identity-clients.yaml`, `pager-grafana-token`, and `helpdesk-webform-key`. The last command prints a public key that starts with `age1`, and `BACKUP_AGE_RECIPIENT` in `.env` has this key.

### Step 5. Set the file modes

On Linux, run these commands. The commands cover all key files, including `helpdesk-webform-key` and the master keys:

```sh
sudo chown 65532:65532 secrets/*-master-key secrets/*-client-key.pem secrets/helpdesk-webform-key
sudo chmod 0400 secrets/*-master-key secrets/*-client-key.pem secrets/helpdesk-webform-key
sudo chown 65532:0 secrets/pager-grafana-token
sudo chmod 0440 secrets/pager-grafana-token
```

On Docker Desktop, run `chmod 0444` on all key files in `secrets/` and keep the mode `0700` on the folder `secrets/`. Docker Desktop cannot change the owner of a file, so the container user can read a key file only if its mode is open.

You should see: on Linux, the command `ls -ln secrets` shows the owner `65532` and the mode `-r--------` for the key files. On Docker Desktop, it shows the mode `-r--r--r--`.

### Step 6. Start the stack

Start the stack. Use `docker compose up -d` and not `docker compose up -d --wait`. Compose 5 returns an error for `--wait` when a one-shot service exits and no other service depends on it. Run `docker compose ps -a` until the services are `healthy`:

```sh
docker compose -f compose.yaml -f compose.webform.yaml up -d
docker compose ps -a
```

Notes for step 6:

- At the first start, Grafana can need up to 15 minutes to be `healthy`. It shows `health: starting` in this time. Wait. No other service waits for Grafana.
- The collector, Loki, and Tempo show `running` and not `healthy`, because their images have no shell for a health check. This is normal.
- Log lines such as "will retry" are normal during the start.
- If `provision-postgres` fails with `password authentication failed`, an old volume of the same project keeps an old password. See [Troubleshooting: `provision-postgres` gives `password authentication failed`](operations.md#troubleshooting-provision-postgres-gives-password-authentication-failed).

You should see: the services `postgres`, `valkey`, `prometheus`, `grafana`, `identity`, `events`, `audit`, `helpdesk`, `email`, `pager`, and `backup` show `healthy`, and with the profile `mailpit` the service `mailpit` also shows `healthy`. The collector, Loki, and Tempo show `running`. The services `provision-postgres`, `provision-valkey`, and `pager-import-grafana-source` show `exited (0)`.

### Step 7. Make the first admin

Open the link that the command prints and make the admin:

```sh
docker compose exec identity /identity setup-link
```

Git Bash on Windows:

```sh
MSYS_NO_PATHCONV=1 docker compose exec identity /identity setup-link
```

The link is a secret. Do not put it in a log, a ticket, or a chat. See [First admin](identity.md#first-admin).

The admin must set up TOTP or a passkey on the setup page. Identity does not let an admin use the apps without a second factor. Finish all pages of the setup. With TOTP: the form, the TOTP page, and the recovery codes page. With a passkey: the form, the link "Use a passkey" on the TOTP page, and the passkeys page. A passkey needs the host `localhost` or a domain name, not an IP address. The passkey path gives no recovery codes. Register two passkeys, or also set up TOTP later. Without them, `reset-mfa` is the only recovery (see [Identity](identity.md)).

You should see: the command prints a URL that starts with `http://localhost:8080/setup`. The page of this URL has 4 fields: the email address, the name, the password, and the password again. After the form, identity shows a page that sets up TOTP, and then shows 10 recovery codes one time. The TOTP page has the link "Use a passkey". Select "Continue" on the recovery codes page (TOTP) or on the passkeys page (passkey). Identity then shows the page "You are logged in" with a link to each app, for example "helpdesk UI", and a link to "Account security". Keep the TOTP secret and the recovery codes in a safe place, because the admin cannot see the codes again.

### Step 8. Give the admin a helpdesk role

Do this step after the admin finished step 7, and after `helpdesk` is `healthy`, because the role must be in the published manifest:

```sh
docker compose exec identity /identity assign-role <admin email> helpdesk:admin
```

Git Bash on Windows:

```sh
MSYS_NO_PATHCONV=1 docker compose exec identity /identity assign-role <admin email> helpdesk:admin
```

The admin must log in again in the helpdesk UI after this step. A token that was issued before the change does not have the new scopes. If the admin selected "Log in" in the helpdesk before this step, the helpdesk shows the page "No help desk role". Select "Try again" after this step.

You should see: the command prints `assigned`, or `already assigned` if the admin has the role. If the admin does not exist, it prints `no user has this email`. Make the admin in step 7 first.

### Step 9. Make the sender rules

Use the values of `HELPDESK_EMAIL_FROM`, `PAGER_EMAIL_FROM`, and `IDENTITY_EMAIL_FROM` in `.env`:

```sh
docker compose run --rm --no-deps -T email sender-rules create --app helpdesk --kind address --value <HELPDESK_EMAIL_FROM>
docker compose run --rm --no-deps -T email sender-rules create --app pager --kind address --value <PAGER_EMAIL_FROM>
docker compose run --rm --no-deps -T email sender-rules create --app identity --kind address --value <IDENTITY_EMAIL_FROM>
```

Without these rules, each send fails with `sender_not_allowed`. If a command does not end or stops with an error, see [Troubleshooting: an email CLI command does not end](email.md#troubleshooting-an-email-cli-command-does-not-end).

You should see: each command prints `created <id>` or `exists <id>` in about 10 seconds.

### Step 10. Add users and agents

This example invites a support agent. Identity sends the invite email through the email service. With the profile `mailpit`, open Mailpit at `http://127.0.0.1:8025`, open the invite email, and use the link to set a password:

```sh
docker compose exec identity /identity invite agent@example.com helpdesk:support_agent
```

Git Bash on Windows:

```sh
MSYS_NO_PATHCONV=1 docker compose exec identity /identity invite agent@example.com helpdesk:support_agent
```

The roles, the agents, and the errors are in [Add users and agents](identity.md#add-users-and-agents).

You should see: the command prints `invited`, and the invite email is in Mailpit.

### Step 11. Open the URLs

Open the URLs in the [table of URLs](#urls). Log in to Grafana with `GRAFANA_ADMIN_USER` and `GRAFANA_ADMIN_PASSWORD` from `.env`. To see how customers reach the help desk, see [How customers reach you](customers.md).

You should see: each URL of the table opens its page. The helpdesk UI shows the ticket list, or a Log in button if you have no identity session. The button opens the login page of identity. You log in as the admin with the password and a TOTP code or a passkey from step 7.

### Step 12. Run the smoke test (optional)

Run `bash scripts/smoke-test.sh`. It uses its own Compose project, so it does not change the local data. It needs `jq`. It can take up to about 30 minutes on a slow host. The variable `SMOKE_UP_TIMEOUT` (seconds, default 1800) changes the limit of the check I1.

You should see: the last line of the output says that all checks passed, and the exit code is 0.

### Step 13. Stop the stack

Stop the stack with `docker compose -f compose.yaml -f compose.webform.yaml down`. The command `down -v` also removes all data.

You should see: the command removes the containers and the networks, and the command `docker compose ps -a` prints no service.

## URLs

| URL | What it shows |
| --- | ------------- |
| `http://localhost:8081` | Helpdesk UI: tickets with the SLA column, the ticket page with the SLA panel and the reply form, customers, and the SLA policy page `/settings/sla` (role `helpdesk:admin`). |
| `http://localhost:8081/support` | The public web form. It needs `compose.webform.yaml`. |
| `http://localhost:8080/account/security` | Identity account pages: password, TOTP, passkeys, recovery codes. |
| `http://127.0.0.1:3000` | Grafana: logs, traces, and metrics in Explore. No dashboards yet. |
| `http://127.0.0.1:8025` | Mailpit: the emails that the platform sends. |

## Windows notes

- Use `localhost`, not `127.0.0.1`, for identity and the helpdesk. The login redirect and passkeys need the same host as `IDENTITY_ISSUER` and `HELPDESK_PUBLIC_BASE_URL`.
- Git Bash changes an argument that starts with `/`. The Git Bash blocks of the steps have `MSYS_NO_PATHCONV=1`. Put it also before other `docker compose exec identity /identity ...` commands, for example in [Add users and agents](identity.md#add-users-and-agents). Other pages link to this note.
- `.gitattributes` sets LF line endings for `.env.example` and `tests/smoke.env`. A clone that existed before this rule can have CRLF in these files, and the `sed` commands of step 3 then do not match. Get an LF copy of these 2 files: `rm .env.example tests/smoke.env && git checkout -- .env.example tests/smoke.env`. Do this only if you have no local changes in these files. Or run `sed -i 's/\r$//' .env.example` before step 3.
- On NTFS, `chmod` does not protect the files. Keep the repository in a folder that only your user can read, or use WSL.
- Repeat the 2 `-f` options in each `docker compose` command that changes the helpdesk. Without `compose.webform.yaml`, Compose starts the helpdesk again with the web form off. Do not use `COMPOSE_FILE` with `:` on Windows.

## Troubleshooting

Find what you see in the first column. Each row links to a longer section when one exists.

| What you see | Cause | What to do |
| ------------ | ----- | ---------- |
| A service is `unhealthy`, or it restarts | A password, a key file, or a value in `.env` is wrong. Or the service waits for another service. | Run `docker compose logs <service>`. Read the last lines. Fix the value that the log names. Start again with `docker compose -f compose.yaml -f compose.webform.yaml up -d` (the `-f` options of step 6). Grafana can need up to 15 minutes at the first start (step 6). |
| A container stops and the log says that it refuses `change-me` or a short password | A password in `.env` is the placeholder `change-me` or has fewer than 12 characters. | Do step 3 again for the value. For `BACKUP_AGE_RECIPIENT`, do step 4. Then run `docker compose -f compose.yaml -f compose.webform.yaml up -d`. |
| The log says `permission denied` for a key file, or a service cannot read a key file | The owner is not `65532` or the mode is too closed (Linux), or the mode is not `0444` (Docker Desktop). | Do step 5 again. Use `sudo chown` and `chmod 0400` on Linux, or `chmod 0444` on Docker Desktop. Then run `docker compose -f compose.yaml -f compose.webform.yaml up -d`. |
| The login gives a `redirect_uri` error | The host in the browser is not the host of `IDENTITY_ISSUER` or `HELPDESK_PUBLIC_BASE_URL`, or the entry `helpdesk-ui` in the clients file has another URL. | Open the helpdesk with `localhost` and not `127.0.0.1`. If you changed `HELPDESK_PUBLIC_BASE_URL`, replace the entry `helpdesk-ui` and restart identity (see [Helpdesk UI](helpdesk.md#helpdesk-ui)). |
| The helpdesk shows "No help desk role", or a login error with `invalid_scope` | The user has no helpdesk role. Or the entry `helpdesk-ui` in the clients file has a wrong `app`. | Do step 8 for the user, then select "Try again". If the details text says "The scope has no permission of the application", correct the entry `helpdesk-ui` (see [Helpdesk UI](helpdesk.md#helpdesk-ui)). |
| A send fails with `sender_not_allowed` | No sender rule exists for the app and the `from` address. | Do step 9 for the app and the address that the error names. |
| Identity stops and the log says that `identity-clients.yaml` is a directory | Docker Desktop made a directory at the missing path. | Run `docker compose down`, remove the directory `secrets/identity-clients.yaml`, do the client scripts of step 4 again, and run `docker compose -f compose.yaml -f compose.webform.yaml up -d` (see [Service clients](clients.md#service-clients)). |
| Compose says `port is already allocated`, or `address already in use` | Another program uses the host port of Grafana (3000), identity (8080), the helpdesk (8081), or Mailpit (8025). | Find the program. On Linux, run `ss -ltnp`. On Windows, run `netstat -ano`. Stop it, or change the port in `.env`: `GRAFANA_PORT`, `IDENTITY_PORT`, `HELPDESK_PORT`, or `MAILPIT_PORT`. If you change `IDENTITY_PORT` or `HELPDESK_PORT`, change `IDENTITY_ISSUER` or `HELPDESK_PUBLIC_BASE_URL` to the same port before step 4. See [Ports](configuration.md#ports). |
| `provision-postgres` gives `password authentication failed` | An old volume of the same Compose project keeps an old password. | See [Troubleshooting: `provision-postgres` gives `password authentication failed`](operations.md#troubleshooting-provision-postgres-gives-password-authentication-failed). To start new, run `docker compose down -v`. This deletes all data of the project. |
| Grafana shows `health: starting` for many minutes | Grafana is slow at the first start. | Wait up to 15 minutes. No other service waits for Grafana. |
| The Grafana login fails after a change of `GRAFANA_ADMIN_PASSWORD` in `.env` | Grafana reads the password at the first start of an empty volume only. | Run `docker compose up -d grafana` so that the container gets the new value from `.env`. Then run `docker compose exec grafana sh -c 'grafana cli admin reset-admin-password "$GF_SECURITY_ADMIN_PASSWORD"'`. This keeps the password out of the shell history. See [Change an admin password](operations.md#change-an-admin-password). |
| A `sender-rules` command does not end, or stops with an error (step 9) | A database session holds a lock, or the email service is not ready. | See [Troubleshooting: an email CLI command does not end](email.md#troubleshooting-an-email-cli-command-does-not-end). |
| The `invite` command gives an error (step 10) | The user exists, the role is unknown, or the email service refuses the send. | See the table in [Add users and agents](identity.md#troubleshooting). |
