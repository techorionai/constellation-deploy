# Tests of the Compose files

This page tells how to run the tests of the Compose files. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Tests](#tests)
  - [Test U11: clone on Windows with `autocrlf`](#test-u11-clone-on-windows-with-autocrlf)

## Tests

Run the tests from the repository root. They need Docker.

```sh
bash scripts/check-compose.sh        # Static checks. No container runs.
bash tests/check-compose-cases.sh    # Negative cases of the static checks.
bash tests/new-service-client-cases.sh  # Tests of scripts/new-service-client.sh. Needs openssl, no Docker.
bash tests/new-public-client-cases.sh   # Tests of scripts/new-public-client.sh. No Docker.
bash tests/dev-cases.sh              # Unit cases of scripts/dev.sh. Needs Docker. No stack starts.
bash tests/dev-env-test.sh           # Live containers of the dev environment. Up to about 30 minutes on a slow host.
bash scripts/smoke-test.sh           # Live containers. Up to about 30 minutes on a slow host.
```

Check 16 examines the helpdesk inbound variables of `.env.example`. Check 17 examines the web form variables and the 2 SLA variables of `.env.example`: an integer must be empty or in its range, and `HELPDESK_WEBFORM_CHALLENGE_TTL` and `HELPDESK_SLA_POLL_INTERVAL` must be empty or a duration such as `30s`, `10m`, or `1h`. Check 18 fails if `compose.yaml` sets `HELPDESK_WEBFORM__ENABLED`, if `compose.webform.yaml` sets the challenge key as a value, or if `HELPDESK_DATABASE__MAX_CONNS` is less than 13. Check 1 also runs `docker compose config` with `compose.webform.yaml`. Check 3 reads the published ports of `compose.yaml` alone and of `compose.yaml` with `compose.ses.yaml`. Check 10 stops an AWS credential variable in each `compose*.yaml` file, in `.env.example`, and in `config/backup-s3.yaml`. Check 11 runs `docker compose config` for the provider `smtp` with no SES variable, and for the provider `ses` with no SMTP variable. Check 12 makes sure that the network `alerts` has `grafana` and `pager` only, and that Grafana is not on the network `services`. Check 13 makes sure that the network `pager-webhooks` is `internal: true` and has `pager` and `webhook-receiver` only.

The cases `U1` to `U15` of `tests/dev-cases.sh` examine `scripts/dev.sh` and `compose.dev.yaml` (plan 042). They run the file generation (`bash scripts/dev.sh init`) in temporary copies of the repository. A `docker` stub on `PATH` handles only `docker run ... keygen`, so the cases do not pull the backup image. All other calls go to the real `docker`. Check 21 of `scripts/check-compose.sh` examines `compose.dev.yaml`. The test `tests/dev-env-test.sh` starts the dev environment in a temporary copy of the repository with the project name `constellation-dev-test` and four free ports. It does not touch the folder `.dev/` of the user. It checks the start, the sender rules, the pager channel, the data after a stop, the project labels, the published ports, and the removal. See [Dev environment](dev.md).

Check 20 examines `IDENTITY_VALKEY_CALL_TIMEOUT` in `.env.example`. The value must be empty or a duration from `500ms` to `8s`, for example `500ms` or `5s`. A commented line counts as not set. The error category is `identity-valkey`. The cases `identity-valkey-call-timeout-*` of `tests/check-compose-cases.sh` use the values `5x`, `9s`, `400ms`, `500ms`, and `8s`. The cases 041-U1 and 041-U2 examine the rendered config: the default is `5s`, and a value in the env file gives that value. In the smoke test, the check I62 fails on a Valkey latency event of 5000 ms or more, which is the default `IDENTITY_VALKEY_CALL_TIMEOUT`. The check I63 reads the environment of the running identity container and expects `IDENTITY_VALKEY_CALL_TIMEOUT=5s`.

The checks 037-U1 to 037-U10 of `tests/check-compose-cases.sh` examine the docs. They check that [step 0 of the install procedure](install.md#step-0-get-the-files-of-a-release) clones the repository and checks out a tag, that each step has one `You should see:` line, and that the troubleshooting table has a row for each key. They also check that the `README.md` table of services has a row for each service, that the table of [Names](configuration.md#names) has each mapped variable, and that the docs use one command form.

The checks 038-U1 to 038-U6 of `tests/check-compose-cases.sh` examine the first use path. They check that [step 7 of the install procedure](install.md#step-7-make-the-first-admin) and the "First admin" section of [Identity](identity.md#first-admin) say that TOTP or a passkey is necessary, that step 8 comes after step 7, that the troubleshooting table has a row for "No help desk role", and that [Helpdesk](helpdesk.md) describes the page "No help desk role". They also check that the identity and helpdesk image tags in `README.md` and in all pages of `docs/` except `docs/upgrades.md` are the versions in `compose.yaml`. Each check has a negative case with a fixture.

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
