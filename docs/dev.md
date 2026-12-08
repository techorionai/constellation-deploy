# Dev environment

This page tells how to run the dev environment with one command. The dev environment is the whole platform on one computer with Mailpit. It is for development, tests, and demos. It is not for production. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Requirements](#requirements)
- [Start](#start)
- [Stop](#stop)
- [Remove](#remove)
- [URLs and ports](#urls-and-ports)
- [Files in .dev](#files-in-dev)
- [Run a command in the stack](#run-a-command-in-the-stack)
- [Test users](#test-users)
- [Help desk data](#help-desk-data)
- [Pager data](#pager-data)
- [Run beside the QA stack](#run-beside-the-qa-stack)
- [Windows notes](#windows-notes)
- [Troubleshooting](#troubleshooting)

## Requirements

- Docker Engine with Docker Compose 2.38 or later.
- `bash`, `openssl`, `jq`, and `curl`. On Windows, use Git Bash or WSL. In WSL, keep the repository on the Linux file system.
- The `timeout` tool is optional. The script uses it to stop an email command that does not end.
- About 5 GB of free disk space for the images and the volumes. About 2 GB of free memory.
- Free host ports: `13000`, `18080`, `18081`, and `18025`. See ["URLs and ports"](#urls-and-ports) to change them.

## Start

Run the command from the root of the repository:

```sh
bash scripts/dev.sh up
```

The command does these steps:

1. It makes the folder `.dev/` with the env file, the secrets, the OIDC clients, and the backup key. It makes only the files that do not exist. It never changes a file that exists.
2. It checks that the four host ports are free. It skips this check when the stack already runs.
3. It starts all services of `compose.yaml` and `compose.webform.yaml` with Mailpit. The Compose project is `constellation-dev`.
4. It waits until each service is healthy. The first start can need up to 15 minutes, because Grafana is slow at the first start. The limit is 1800 seconds. The shell variable `DEV_UP_TIMEOUT` changes it.
5. It makes the sender rules of identity, helpdesk, and pager in the email service.
6. It makes the email channel `dev-oncall-email` in the pager.
7. It prints the URLs.

A second `up` changes no file and keeps all data. It is safe to run it again.

You should see: the last lines are `The dev environment is ready.` and the list of URLs. The command prints no password and no key.

## Stop

```sh
bash scripts/dev.sh stop
```

The command stops the containers. The volumes and the folder `.dev/` stay. Run `bash scripts/dev.sh up` to start again. The data of PostgreSQL, Valkey, Grafana, and Mailpit is the same as before the stop.

## Remove

```sh
bash scripts/dev.sh down
```

The command removes the containers, the networks, and the volumes of the project. The folder `.dev/` stays. A new `up` makes a new empty stack with the same passwords.

To remove also the folder `.dev/`, use `--purge`. The command asks you to type `yes`. The option `--yes` skips the question:

```sh
bash scripts/dev.sh down --purge
bash scripts/dev.sh down --purge --yes
```

After `--purge`, the next `up` makes new passwords, new keys, and new clients. `down --purge` removes the secrets. It cannot be undone.

## URLs and ports

The ports are different from the ports of the default stack. All ports bind to `127.0.0.1`.

| Service | URL | Variable of the port |
| ------- | --- | -------------------- |
| Identity | `http://localhost:18080` | `IDENTITY_PORT` |
| Helpdesk | `http://localhost:18081` | `HELPDESK_PORT` |
| Web form | `http://localhost:18081/support` | `HELPDESK_PORT` |
| Grafana | `http://localhost:13000` | `GRAFANA_PORT` |
| Mailpit | `http://localhost:18025` | `MAILPIT_PORT` |

The user of Grafana is `admin`. The password is the value of `GRAFANA_ADMIN_PASSWORD` in `.dev/.env.dev`.

To use other ports, set the shell variables before the first `up`: `DEV_GRAFANA_PORT`, `DEV_IDENTITY_PORT`, `DEV_HELPDESK_PORT`, and `DEV_MAILPIT_PORT`. The script reads them only when it makes `.dev/.env.dev`. It sets the issuer and the public URL to the same ports. A value must be an integer from 1 to 65535. If `.dev/.env.dev` exists, the script ignores these variables. To change a port later, run `down --purge` and then `up`. You can also edit `.dev/.env.dev` by hand. Then change `IDENTITY_ISSUER` or `HELPDESK_PUBLIC_BASE_URL` to the same port. The public client `helpdesk-ui` keeps the old redirect URI, so run `down --purge` when you change `HELPDESK_PORT`.

The shell variable `DEV_PROJECT` changes the name of the Compose project. The default is `constellation-dev`.

## Files in .dev

All generated files are in the folder `.dev/` in the root of the repository. Git ignores this folder. The folder has the mode `0700`. The files have secrets, so do not commit them and do not copy them to a shared place.

| File | Content |
| ---- | ------- |
| `.dev/.env.dev` | The env file. It is a copy of `.env.example` with random passwords and the dev values. |
| `.dev/secrets/<service>-master-key` | The master keys of identity, events, email, and pager. |
| `.dev/secrets/<client>-client-key.pem` | The client keys of events, audit, helpdesk, email, pager, and `dev_pager_admin`. |
| `.dev/secrets/identity-clients.yaml` | The clients file of identity. It has the public client `helpdesk-ui`. |
| `.dev/secrets/pager-grafana-token` | The intake token of Grafana for the pager. |
| `.dev/secrets/helpdesk-webform-key` | The challenge key of the web form. |
| `.dev/backup-keys/backup.agekey` | The age key pair of the backup job. |
| `.dev/credentials.txt` | Your notes about the test users. You make this file (see ["Test users"](#test-users)). The script does not read or write it. |

The client `dev_pager_admin` has the role `pager:admin`. The script uses it to make the pager channel and to send the test notification. Its key stays on the host.

A client has two parts: the key file and the entry in the clients file. If only one part exists, `up` stops with exit code 1. It names the client and the missing part. It changes no file. Remove the part that remains, or run `down --purge`.

## Run a command in the stack

Use `dev.sh compose` in place of `docker compose`. It sets the project, the env file, the Compose files, and the profile of the dev environment:

```sh
bash scripts/dev.sh compose ps
bash scripts/dev.sh compose logs --tail 50 identity
bash scripts/dev.sh compose exec identity /identity setup-link
```

Git Bash on Windows: the script sets `MSYS_NO_PATHCONV=1` for you. The commands work the same. See [Windows notes](install.md#windows-notes) for more.

Other commands:

```sh
bash scripts/dev.sh status
bash scripts/dev.sh pager-test
```

The command `status` shows the containers and the URLs. The command `pager-test` sends a test notification on the pager channel `dev-oncall-email`. The email goes to Mailpit.

## Test users

The dev environment has no test users at the start. You make them with the normal flows of identity. The flows send emails, and Mailpit shows them at `http://localhost:18025`. Mailpit keeps its messages in the volume `mailpit-data`, so the links stay after a `stop` and an `up`.

| Test user | Email (example) | Roles | How |
| --------- | --------------- | ----- | --- |
| Admin | `admin@example.com` | identity admin, `helpdesk:admin` | The setup link. |
| Help desk manager | `manager@example.com` | `helpdesk:admin` | An invite. |
| Support agent | `agent@example.com` | `helpdesk:support_agent` | An invite. |
| Pager on-call user | `oncall@example.com` | `pager:responder` | An invite. |
| Customer | `customer@example.com` | None | The web form. A customer is a helpdesk record and has no identity account. |

The helpdesk has no manager role. The role `helpdesk:admin` changes the teams and the SLA policies, so the help desk manager has this role.

Do these steps. Use a separate browser profile for the dev environment (see ["Run beside the QA stack"](#run-beside-the-qa-stack)).

Git Bash on Windows: the commands of the steps work the same. See ["Run a command in the stack"](#run-a-command-in-the-stack).

1. Make the admin. Run the command and open the link that it prints:

   ```sh
   bash scripts/dev.sh compose exec identity /identity setup-link
   ```

   Set the email `admin@example.com`, the name, and a password. Set up TOTP on the next page. The page shows the TOTP secret and the recovery codes one time. Write them in `.dev/credentials.txt`. See [First admin](identity.md#first-admin).

2. Give the admin the help desk role:

   ```sh
   bash scripts/dev.sh compose exec identity /identity assign-role admin@example.com helpdesk:admin
   ```

3. Invite the other three users. Use `invite` with no `--print-link`, so that identity sends the email:

   ```sh
   bash scripts/dev.sh compose exec identity /identity invite manager@example.com helpdesk:admin
   bash scripts/dev.sh compose exec identity /identity invite agent@example.com helpdesk:support_agent
   bash scripts/dev.sh compose exec identity /identity invite oncall@example.com pager:responder
   ```

   Open each invite in Mailpit. Set the password. Then open `/account/security` of identity and set up TOTP. Write the email, the password, the TOTP secret, and the recovery codes in `.dev/credentials.txt`. See [Invite a person](identity.md#invite-a-person).

4. Make the customer in the section ["Help desk data"](#help-desk-data).

Use this format for `.dev/credentials.txt`. Replace each placeholder with your own value. Never put real values in a file that git tracks:

```txt
email: <email>
password: <password>
totp-secret: <TOTP secret>
recovery-codes: <code 1> <code 2> ... <code 10>
```

A TOTP code comes from an authenticator app. It can also come from `oathtool --totp -b <TOTP secret>`, if the tool is installed.

## Help desk data

1. Open `http://localhost:18081` and sign in as the help desk manager.
2. Open `/teams`. Make the teams `Tier 1` and `Tier 2`. Add the support agent to `Tier 1`.
3. Open the web form `http://localhost:18081/support`. Send two tickets with the email `customer@example.com`. This makes the customer. The form needs no account. See [Web form in the helpdesk](helpdesk.md#web-form-in-the-helpdesk).
4. Sign in as the support agent. Assign one ticket to `Tier 1` and to the agent. Send a reply. The reply goes to Mailpit.

## Pager data

The pager of this release has no schedule and no on-call rotation. The dev environment uses the parts that exist:

- The alert route is the provisioned Grafana policy. It sends all alerts to the pager.
- The on-call target is the email channel `dev-oncall-email`. `up` makes it. It sends alerts of the severity `warning` and higher to the address `oncall@example.com`. The variable `DEV_ONCALL_EMAIL` in `.dev/.env.dev` has the address.
- The on-call user is the identity user `oncall@example.com` with the role `pager:responder`. Make it in the section ["Test users"](#test-users).

To send a test notification, run `bash scripts/dev.sh pager-test`. The email is in Mailpit. To send a real alert, make an alert rule in Grafana with the label `severity` set to `warning` or `critical`. See [Pager](pager.md#email-channels) for the channels.

## Run beside the QA stack

The dev environment uses its own project name, volumes, and host ports. The default stack, the smoke test, and a QA stack can run at the same time.

Browser cookies do not use the port. The dev identity and another identity on `localhost` can replace the session cookies of each other. Use a separate browser profile for the dev environment.

## Windows notes

Use Git Bash. The script uses `cygpath` for the paths that go to Docker and to `openssl`. The file modes of the files in `.dev/` are not enforced on Windows. See [Windows notes](install.md#windows-notes) for more.

If Docker Desktop makes a folder where a file must be, for example `.dev/secrets/identity-clients.yaml`, run `bash scripts/dev.sh down --purge` and then `up`. The script makes the clients file before the first start to stop this.

## Troubleshooting

| Problem | Cause and fix |
| ------- | ------------- |
| `up` says that a port is in use | Another process uses the port. Stop it. You can also set a free port in `.dev/.env.dev`, or run `down --purge` and set the `DEV_*_PORT` variables. |
| `up` says that a client has one missing part | The key file or the entry was removed. Remove the part that remains, or run `down --purge`. |
| `provision-postgres` gives `password authentication failed` | `.dev/.env.dev` was removed, but the volumes stayed. Run `down` and then `up`. |
| `up` stops with `the dev environment is not ready` | The message names the service and shows the last 50 log lines. Fix the cause and run `up` again. |
| Mailpit has no old messages | The volume was removed. `down` removes the volume `mailpit-data`. `stop` keeps it. |
| `jq` is not installed | Install `jq`. `up` and `pager-test` need it. |
