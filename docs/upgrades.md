# Upgrades

This page tells how to upgrade from each release. The newest release is first. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Upgrade](#upgrade)
- [Upgrade from v0.23.x to v0.24.0](#upgrade-from-v023x-to-v0240)
  - [Roll back to v0.23.x](#roll-back-to-v023x)
- [Upgrade from v0.22.x to v0.23.0](#upgrade-from-v022x-to-v0230)
  - [Roll back to v0.22.x](#roll-back-to-v022x)
- [Upgrade from v0.21.x to v0.22.0](#upgrade-from-v021x-to-v0220)
  - [Roll back to v0.21.2](#roll-back-to-v0212)
- [Upgrade from v0.20.x to v0.21.0](#upgrade-from-v020x-to-v0210)
  - [Roll back to v0.20.6](#roll-back-to-v0206)
- [Upgrade from v0.20.x to v0.20.6](#upgrade-from-v020x-to-v0206)
  - [Roll back to v0.20.5](#roll-back-to-v0205)
- [Upgrade from v0.20.x to v0.20.5](#upgrade-from-v020x-to-v0205)
  - [Roll back to v0.20.4](#roll-back-to-v0204)
- [Upgrade from v0.20.x to v0.20.4](#upgrade-from-v020x-to-v0204)
  - [Roll back to v0.20.3](#roll-back-to-v0203)
- [Upgrade from v0.20.x to v0.20.3](#upgrade-from-v020x-to-v0203)
  - [Roll back to v0.20.2](#roll-back-to-v0202)
- [Upgrade from v0.20.x to v0.20.2](#upgrade-from-v020x-to-v0202)
  - [Roll back to v0.20.1](#roll-back-to-v0201)
- [Upgrade from v0.20.x to v0.20.1](#upgrade-from-v020x-to-v0201)
  - [Roll back to v0.20.0](#roll-back-to-v0200)
- [Upgrade from v0.19.x to v0.20.0](#upgrade-from-v019x-to-v0200)
  - [Roll back to v0.19.x](#roll-back-to-v019x)
- [Upgrade from v0.18.x to v0.19.0](#upgrade-from-v018x-to-v0190)
  - [Roll back to v0.18.x](#roll-back-to-v018x)
- [Upgrade from v0.17.x to v0.18.0](#upgrade-from-v017x-to-v0180)
  - [Roll back to v0.17.x](#roll-back-to-v017x)
- [Upgrade to the helpdesk UI](#upgrade-to-the-helpdesk-ui)
  - [Roll back to the previous release](#roll-back-to-the-previous-release)
- [Upgrade from v0.15.x to v0.16.0](#upgrade-from-v015x-to-v0160)
  - [Roll back to v0.15.x](#roll-back-to-v015x)
- [Upgrade from v0.14.x to v0.15.0](#upgrade-from-v014x-to-v0150)
  - [Roll back to v0.14.x](#roll-back-to-v014x)
- [Upgrade from v0.13.1 to v0.14.0](#upgrade-from-v0131-to-v0140)
  - [Roll back to v0.13.1](#roll-back-to-v0131)
- [Upgrade from v0.13.0 to v0.13.1](#upgrade-from-v0130-to-v0131)
  - [Roll back to v0.13.0](#roll-back-to-v0130)
- [Upgrade from v0.12.0 to v0.13.0](#upgrade-from-v0120-to-v0130)
  - [Roll back to v0.12.0](#roll-back-to-v0120)
- [Upgrade from v0.11.0 to v0.12.0](#upgrade-from-v0110-to-v0120)
  - [Roll back to v0.11.0](#roll-back-to-v0110)
- [Upgrade from v0.10.0 to v0.11.0](#upgrade-from-v0100-to-v0110)
  - [Roll back to v0.10.0](#roll-back-to-v0100)
- [Upgrade from v0.9.0 to v0.10.0](#upgrade-from-v090-to-v0100)
  - [Roll back to v0.9.0](#roll-back-to-v090)
- [Upgrade from v0.8.0 to v0.9.0](#upgrade-from-v080-to-v090)
  - [Roll back to v0.8.0](#roll-back-to-v080)
- [Upgrade from v0.7.0 to v0.8.0](#upgrade-from-v070-to-v080)
  - [Roll back to v0.7.0](#roll-back-to-v070)
- [Upgrade from v0.6.0 to v0.7.0](#upgrade-from-v060-to-v070)
  - [Roll back to v0.6.0](#roll-back-to-v060)
- [Upgrade from v0.5.0 to v0.6.0](#upgrade-from-v050-to-v060)
  - [Roll back to v0.5.0](#roll-back-to-v050)
- [Upgrade from v0.4.x to v0.5.0](#upgrade-from-v04x-to-v050)
- [Upgrade from v0.3.0 to v0.4.0](#upgrade-from-v030-to-v040)
- [Upgrade from v0.2.0 to v0.3.0](#upgrade-from-v020-to-v030)

## Upgrade

Change an image tag in a release of this repository. Read the release notes of the image before you change a tag. Then run `docker compose pull` and `docker compose up -d`. Each release of this repository examines the tags.

Upgrade from identity `0.5.0` to `0.6.0`: the new version adds the database migrations `0014` and `0015`. The migrations only add objects. Read the [release notes](https://github.com/techorionai/constellation-identity/releases/tag/v0.6.0) of identity `v0.6.0` and make a backup of the database before you update. The new settings of the upstream login are optional. With no client ID, identity has no upstream login.

## Upgrade from v0.23.x to v0.24.0

The release `v0.24.0` changes the identity image from `0.14.0` to `0.15.0`. The new identity has the optional variable `IDENTITY_VALKEY_CALL_TIMEOUT`. It sets the time limit of one Valkey call of identity. The default is `5s`, and it was a fixed 2 seconds before. A longer limit stops the 503 at `/oauth/authorize` on a slow disk. The range is from `500ms` to `8s`.

1. Get the files of the release `v0.24.0`.
2. Optional: set `IDENTITY_VALKEY_CALL_TIMEOUT` in `.env`. See ["Configuration"](configuration.md).
3. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).
4. If identity does not become healthy, read `docker compose logs identity`. A value out of the range gives the error `IDENTITY_VALKEY_CALL_TIMEOUT must be from 500ms to 8s`.

### Roll back to v0.23.x

1. Get the files of the release `v0.23.x`. Run `docker compose pull` and `docker compose up -d`. The files set the identity image `0.14.0`.
2. The `compose.yaml` of `v0.23.x` does not pass `IDENTITY_VALKEY_CALL_TIMEOUT`, and identity `0.14.0` uses the fixed limit of 2 seconds. The variable can stay in `.env`. It has no effect. After the roll back, the 503 of a slow disk can occur again.

## Upgrade from v0.22.x to v0.23.0

The release `v0.23.0` changes the helpdesk image from `0.15.0` to `0.17.0`. The new helpdesk has teams and ticket assignment. It has 9 more MCP tools, the page `/teams` in the UI, and the scope `helpdesk:team:write`. The role `helpdesk:admin` has this scope. The role `support_agent` does not have it. The helpdesk runs the migration `0007_teams_assignment` at the start. The release adds no variable. Do these steps in this order:

1. Get the files of the release `v0.23.0`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).
3. Tell each user with the role `helpdesk:admin` to log in again. A token from before the update has no `helpdesk:team:write`. Until the user logs in again, the page `/teams` refuses the changes of teams.

### Roll back to v0.22.x

1. Get the files of the release `v0.22.x`. Run `docker compose pull` and `docker compose up -d`. The files set the helpdesk image `0.15.0`.
2. The new tables and columns of the migration `0007_teams_assignment` stay. The database is ahead of the image `0.15.0`, so read the release notes of the helpdesk before you roll back.

## Upgrade from v0.21.x to v0.22.0

The release `v0.22.0` changes the identity image from `0.13.0` to `0.14.0` and the helpdesk image from `0.14.1` to `0.15.0`. The new identity image ends the login and the setup on the page "You are logged in" with a link to each app. The recovery codes page and the passkeys page have the link "Continue". The new helpdesk image shows the page "No help desk role" to a user with no helpdesk role, in place of an `invalid_scope` error. The release adds no variable. The new images have the same API and the same database. Do these steps in this order:

1. Get the files of the release `v0.22.0`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).

### Roll back to v0.21.2

1. Get the files of the release `v0.21.2`. Run `docker compose pull` and `docker compose up -d`. The files set the identity image `0.13.0` and the helpdesk image `0.14.1`.

## Upgrade from v0.20.x to v0.21.0

The release `v0.21.0` changes the identity image from `0.12.1` to `0.13.0`. The new image has the `invite` command of identity (see [Invite a person](identity.md#invite-a-person)). The command sends the invite email through the email service. The release adds the variables `IDENTITY_EMAIL_FROM` and `IDENTITY_EMAIL_FROM_NAME`. The new image has the same API and the same database. Do these steps in this order:

1. Get the files of the release `v0.21.0`.
2. Set `IDENTITY_EMAIL_FROM` in `.env` if the default `no-reply@example.com` is wrong. The value must be a valid address. `IDENTITY_EMAIL_FROM_NAME` has 100 characters at most and no control character. The service `identity` does not check these values at the start. The command `invite` checks them.
3. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).
4. Make the sender rule of the app `identity` and the kind `address` for the value of `IDENTITY_EMAIL_FROM` (see ["Add users and agents"](identity.md#add-users-and-agents)).

### Roll back to v0.20.6

1. Get the files of the release `v0.20.6`. Run `docker compose up -d`. The files set the identity image `0.12.1`.
2. The sender rule can stay. The image `0.12.1` has no command `invite`.

## Upgrade from v0.20.x to v0.20.6

The release `v0.20.6` changes the identity image from `0.12.0` to `0.12.1`. The new image serves a favicon at `/favicon.ico` and permits it in the page CSP. The browser console no longer shows a CSP error for the icon on the pages of identity. The new image has the same API, the same database, and the same settings. It has no new migration. Do these steps in this order:

1. Get the files of the release `v0.20.6`.
2. Run `docker compose pull identity` and `docker compose up -d identity`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).

### Roll back to v0.20.5

1. Get the files of the release `v0.20.5`. Run `docker compose up -d`. The files set the identity image `0.12.0`.
2. The database does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.5

The release `v0.20.5` changes the email image from `0.6.0` to `0.7.0`. The new image has the flag `--timeout` for the commands `sender-rules` and `secrets`, and it sets a lock time limit and a statement time limit on the connection of each command. It adds no setting and no migration. One behavior change: the commands `sender-rules` and `secrets` no longer run the migrations. On a new database, start the email service one time before the first command. If you do not, the command stops with exit 1 and the error `migration set <set> is not current. Start the email service first`. The smoke test uses the flag `--timeout 60s` and an outer limit of 120 seconds for each email CLI call. Do these steps in this order:

1. Get the files of the release `v0.20.5`.
2. Run `docker compose pull email` and `docker compose up -d email`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).

See ["Troubleshooting: an email CLI command does not end"](email.md#troubleshooting-an-email-cli-command-does-not-end) for the errors of the new commands.

### Roll back to v0.20.4

1. Get the files of the release `v0.20.4`. Run `docker compose up -d`. The files set the email image `0.6.0`.
2. The database does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.4

The release `v0.20.4` changes the identity image from `0.11.0` to `0.12.0`. The new image logs the cause and the elapsed time of each rate limit store error. This helps to find the cause of a 503 response at `/oauth/authorize`. The new image has the same API, the same database, and the same settings. It has no new migration. Do these steps in this order:

1. Get the files of the release `v0.20.4`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).

### Roll back to v0.20.3

1. Get the files of the release `v0.20.3`. Run `docker compose up -d`. The files set the identity image `0.11.0`.
2. The database does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.3

The release `v0.20.3` changes the persistence settings of Valkey. It removes the RDB save points, stops the fsync during an AOF rewrite, and turns on the latency monitor. See ["Valkey"](operations.md#valkey) for the settings. The change stops the disk stalls of Valkey that can give 503 at `/oauth/authorize`. Do these steps in this order:

1. Get the files of the release `v0.20.3`.
2. Run `docker compose up -d`. Compose makes the `valkey` container again with the new arguments. The data in the volume `valkey-data` stays.
3. The old file `dump.rdb` in the volume `valkey-data` is not used, because Valkey loads the AOF. The file can stay.

### Roll back to v0.20.2

1. Get the files of the release `v0.20.2`. Run `docker compose up -d`. Compose makes the `valkey` container again with the old arguments.
2. The data in the volume `valkey-data` does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.2

The release `v0.20.2` changes the helpdesk image from `0.14.0` to `0.14.1`. The new image has the same API, the same database, and the same settings. Only the web UI changes. The UI uses [`constellation-ui-kit` `v0.4.2`](https://github.com/techorionai/constellation-ui-kit/tree/v0.4.2). The accessible name of the user menu button starts with the visible initials of the user, for example "TU User menu". The UI asks for the same 6 scopes, so the roles do not change. From `v0.20.0`, the helpdesk image changes from `0.12.0` to `0.14.1`. Read also "Upgrade from v0.20.x to v0.20.1" for the UI changes of `0.14.0`. The steps are the same. Do these steps in this order:

1. Get the files of the release `v0.20.2`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).
3. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. Reload the page so that the browser gets the new UI files.

### Roll back to v0.20.1

1. Get the files of the release `v0.20.1`. Run `docker compose up -d`. The files set the helpdesk image `0.14.0`.
2. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. Reload the page so that the browser gets the old UI files.
3. The database does not change, so no other step is necessary.

## Upgrade from v0.20.x to v0.20.1

The release `v0.20.1` changes the helpdesk image from `0.12.0` to `0.14.0`. The new image has the same API, the same database, and the same settings. Only the web UI changes. The UI uses [`constellation-ui-kit` `v0.4.1`](https://github.com/techorionai/constellation-ui-kit/tree/v0.4.1). It shows the actions of the scopes of the user only, and it has a search with `Ctrl K` (`Cmd K` on macOS). The UI asks for the same 6 scopes, so the roles do not change. Do these steps in this order:

1. Get the files of the release `v0.20.1`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).
3. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. Reload the page so that the browser gets the new UI files.

### Roll back to v0.20.0

1. Get the files of the release `v0.20.0`. Run `docker compose up -d`. The files set the helpdesk image `0.12.0`.
2. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. Reload the page so that the browser gets the old UI files.
3. The database does not change, so no other step is necessary.

## Upgrade from v0.19.x to v0.20.0

The release `v0.20.0` changes the identity image from `0.10.1` to `0.11.0` and the email image from `0.5.0` to `0.6.0`. The new identity image has the commands `assign-role`, `revoke-role`, and `list-roles`. The new email image has the command `sender-rules` with the actions `create`, `list`, and `delete`. The release adds no setting. It also adds the events master key to the install steps. A stack that runs already has this key. Do these steps in this order:

1. Get the files of the release `v0.20.0`.
2. Run `docker compose pull` and `docker compose up -d`. If you use the web form, use the same two `-f` options as before (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).
3. If you need a role or a sender rule, run `assign-role` (see ["First admin"](identity.md#first-admin)) and `sender-rules create` (see ["Email replies"](helpdesk.md#email-replies) and "Email channels"). Each command is safe to run again.

### Roll back to v0.19.x

1. Get the files of the release `v0.19.x`. Run `docker compose up -d`. The files set the identity image `0.10.1` and the email image `0.5.0`.
2. The roles and the sender rules that the commands made stay. The old images read the same tables.

## Upgrade from v0.18.x to v0.19.0

The release `v0.19.0` changes the helpdesk image from `0.8.0` to `0.12.0`. The new helpdesk has SLA timers, the role `admin`, a public web form, and a hosted request form. `HELPDESK_DATABASE__MAX_CONNS` changes from 12 to 13. The web form stays off until you turn it on. Do these steps in this order:

1. Get the files of the release `v0.19.0`.
2. Run `docker compose pull` and `docker compose up -d`. The helpdesk runs the migrations `0005_sla` and `0006_web_form`. The SLA variables `HELPDESK_SLA_POLL_INTERVAL` and `HELPDESK_SLA_BATCH_SIZE` are optional.
3. Give the role `helpdesk:admin` to the users who change the SLA policies. The first way is the command `docker compose exec identity /identity assign-role <email> helpdesk:admin` (identity `0.11.0` or later). The second way is the operation `UserRoles_assign` of identity. No user has the role after the upgrade. The UI asks for the scope `helpdesk:sla_policy:write`, so a user with no such role cannot open the page `/settings/sla`. From the helpdesk image `0.16.0`, the role `helpdesk:admin` also has the scope `helpdesk:team:write`. It is for the users who create, change, and delete teams and change their members. The role `support_agent` has no such scope.
4. To turn on the web form, make the key, set `HELPDESK_WEBFORM_KEY_FILE` and the optional variables, and run `docker compose -f compose.yaml -f compose.webform.yaml up -d` (see ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk)).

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
6. Make the sender rule of the app `helpdesk` and the kind `address` for the value of `HELPDESK_EMAIL_FROM` (not a `domain` rule) with a token of the email service (see ["Email replies"](helpdesk.md#email-replies)). Without the rule, each reply fails with `sender_not_allowed`.
7. The role `support_agent` has the permission `helpdesk:ticket:reply`. Give this role to the agents that send replies. The role `viewer` cannot reply.
8. For inbound email, set `HELPDESK_INBOUND_ADDRESSES` and the email variables of ["Inbound email"](email.md#inbound-email). Then run `docker compose up -d`.

### Roll back to v0.17.x

1. Get the files of the release `v0.17.x`. Run `docker compose up -d`.
2. The new tables of the helpdesk stay. The database is ahead of the image `0.5.0`, so read the release notes of the helpdesk before you roll back.
3. Keep the roles and the stream item for a later upgrade. The old image does not use them.

## Upgrade to the helpdesk UI

This release changes the helpdesk image from `0.3.1` to `0.5.0`. The new image serves a web UI. It adds the variable `HELPDESK_UI__CLIENT_ID`, which `compose.yaml` sets to `helpdesk-ui`. Do these steps in this order:

1. Get the files of the new release.
2. Make the public client of the UI with the value of `HELPDESK_PUBLIC_BASE_URL` from `.env`: `bash scripts/new-public-client.sh helpdesk-ui helpdesk <HELPDESK_PUBLIC_BASE_URL>`. If the clients file has an old `helpdesk-ui` entry with a different URL (for example a loopback URL), delete that entry first. The script prints a warning for a loopback URL.
3. Run `docker compose up -d`. Identity restarts and reads the new client. The helpdesk starts with the new image.
4. Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser. If you use a reverse proxy, make sure that it forwards all paths (see ["Helpdesk UI"](helpdesk.md#helpdesk-ui)).

### Roll back to the previous release

1. Get the files of the previous release. Run `docker compose up -d`. The helpdesk image `0.3.1` ignores the variable `HELPDESK_UI__CLIENT_ID`.
2. The public client stays in the clients file. Identity does not need it to start. Delete the entry by hand if you do not need it.

## Upgrade from v0.15.x to v0.16.0

The release `v0.16.0` adds the service `backup`, the role `backup`, the volume `backup-data`, and the override files `compose.backup-restore.yaml`, `compose.backup-s3.yaml`, and `compose.backup-restore-s3.yaml`. The service `backup` needs the image `ghcr.io/techorionai/constellation-backup:0.2.0`. If a service in `CONSTELLATION_SERVICES` has the name `backup`, rename it first, because the name is now reserved.

1. Make the age key pair and keep the identity file away from the host (see ["Make the key pair"](operations.md#make-the-key-pair)).
2. Add `BACKUP_DB_PASSWORD` and `BACKUP_AGE_RECIPIENT` from `.env.example` to `.env`. Set `BACKUP_DB_PASSWORD` to a new password with 12 or more characters. Set `BACKUP_AGE_RECIPIENT` to the public key. Without them, `docker compose config` stops with a message. `BACKUP_KEEP` and `BACKUP_CRON` are optional.
3. Get the files of the release `v0.16.0`. Run `docker compose up -d provision-postgres`. It makes the role `backup`.
4. Run `docker compose up -d`. The service `backup` starts and shows `healthy`.
5. Make a first backup and test a restore on a test host (see ["Run and examine"](operations.md#run-and-examine) and "Restore").

### Roll back to v0.15.x

1. Get the files of the release `v0.15.x`. Run `docker compose up -d --remove-orphans`. This deletes the service `backup`.
2. The role `backup` and the volume `backup-data` stay. Delete them by hand if you do not need them.

## Upgrade from v0.14.x to v0.15.0

The release `v0.15.0` changes the pager image from `0.1.0` to `0.2.0`. The new image sends the alert changes by email and by webhook. It needs a master key, the email client settings, and the role `email:sender`. `PAGER_DATABASE__MAX_CONNS` changes from 10 to 14. The release adds the network `pager-webhooks`. Do these steps in this order:

1. Make the master key file `secrets/pager-master-key` (see ["Master key and channels"](pager.md#master-key-and-channels)): `openssl rand -base64 32 > secrets/pager-master-key`. Set the owner and the mode (`sudo chown 65532:65532 secrets/pager-master-key && chmod 0400 secrets/pager-master-key`, or `chmod 0444` on Docker Desktop). Keep a copy.
2. Add `PAGER_SECRETS_MASTER_KEY_FILE` and `PAGER_SECRETS_MASTER_KEY_ID` from `.env.example` to `.env`. Without them, `docker compose config` stops with a message. Optional: set `PAGER_EMAIL_FROM` to your sender address. The default is `pager@example.com`.
3. Add `email:sender` to the `roles` of the entry `pager` in `secrets/identity-clients.yaml`. Do not run `scripts/new-service-client.sh` for the existing client, because the script stops if the client exists.
4. Get the files of the release `v0.15.0`. Restart identity so that it reads the new role: `docker compose up -d identity`. Identity reads the clients file only at the start.
5. Run `docker compose pull` and `docker compose up -d`. The pager runs its migration `0003`. It adds tables and 2 columns of `alert_activities`.
6. Make the sender rule of the app `pager` and the kind `address` for the value of `PAGER_EMAIL_FROM` (not a `domain` rule) with a token of the email service (see ["Email channels"](pager.md#email-channels)). Without the rule, each email send fails with `permanent_rejection`.
7. Make the notification channels with a token of the role `pager:admin` (see ["Webhook channels"](pager.md#webhook-channels)).

### Roll back to v0.14.x

1. Get the files of the release `v0.14.x`. Run `docker compose up -d`.
2. The new tables and the 2 new columns of `alert_activities` stay (the migration only adds objects). The migrate package reports the database as ahead of the image and applies no migration, so the image `0.1.0` starts. Read the [release notes](https://github.com/techorionai/constellation-pager/releases/tag/v0.2.0) of the pager `v0.2.0` for the new activity kinds.
3. The old image sends no notification. The channels stay stored and idle.
4. Keep the master key file and the role `email:sender` for a later upgrade. Without the key, the stored channel URLs and signing secrets are unreadable.

## Upgrade from v0.13.1 to v0.14.0

The release `v0.14.0` adds the pager service (`0.1.0`), the one-shot container `pager-import-grafana-source`, the network `alerts`, and the Grafana contact point `pager`. Do these steps in this order:

1. Get the files of the release `v0.14.0`.
2. Copy a custom root notification policy of Grafana into a provisioning file. The provisioned root policy replaces a policy that you made in the UI.
3. Add the pager variables from `.env.example` to `.env`: `PAGER_DB_PASSWORD`, `PAGER_DB_PASSWORD_URLENCODED`, `PAGER_VALKEY_PASSWORD`, `PAGER_CLIENT_KEY_FILE`, `PAGER_CLIENT_KEY_ID`, and `PAGER_GRAFANA_TOKEN_FILE`. Add `pager` to `CONSTELLATION_SERVICES`. Set `POSTGRES_MAX_CONNECTIONS` to 350 or more. A change of this value needs a restart of PostgreSQL.
4. If you set `EVENT_STREAM_CONSUMERS` or `EVENT_STREAM_READERS`, add `pager:events` to the first and `pager:identity` to the second.
5. Make the client key (`bash scripts/new-service-client.sh pager events:producer`) and the token file (see ["Install"](install.md#install)). Set the owner and the mode. Restart identity so that it reads the new client: `docker compose restart identity`.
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

The release `v0.13.1` changes the images of identity (`0.10.0` to `0.10.1`), events (`0.3.1` to `0.3.2`), audit (`0.2.1` to `0.2.2`), and helpdesk (`0.3.0` to `0.3.1`). The 4 images use [`constellation-platform-go` `v0.18.0`](https://github.com/techorionai/constellation-platform-go/tree/v0.18.0) and the contract files of `v0.16.0`. The email image stays at `0.4.0` and uses [`constellation-platform-go` `v0.17.0`](https://github.com/techorionai/constellation-platform-go/tree/v0.17.0). The new images add no setting and change no behavior on the wire. Do these steps in this order:

1. Get the files of the release `v0.13.1`.
2. Run `docker compose pull` and `docker compose up -d`.

No `provision-valkey` step is necessary. The per-service stream ACL of `v0.13.0` is enough for the new images.

### Roll back to v0.13.0

1. Check out the release `v0.13.0`. It has the images identity `0.10.0`, events `0.3.1`, audit `0.2.1`, and helpdesk `0.3.0`.
2. Run `docker compose up -d`.

## Upgrade from v0.12.0 to v0.13.0

The release `v0.13.0` changes the images of identity (`0.9.1` to `0.10.0`), events (`0.3.0` to `0.3.1`), audit (`0.2.0` to `0.2.1`), helpdesk (`0.2.0` to `0.3.0`), and email (`0.3.0` to `0.4.0`). The 5 images use [`constellation-platform-go` `v0.17.0`](https://github.com/techorionai/constellation-platform-go/tree/v0.17.0). Do these steps in this order:

1. Get the files of the release `v0.13.0`.
2. Run `docker compose run --rm provision-valkey` before the new images start. It replaces the shared stream selector with the per-service rule (see ["Event stream ACL"](events.md#event-stream-acl)). The old images also work with the per-service rule. If you have a custom consumer of event streams, add it to `EVENT_STREAM_CONSUMERS` first, and keep `events:*` in the value.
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
2. Make the master key file of the events service (see ["Webhook endpoints"](events.md#webhook-endpoints)). Keep a backup of the file.
3. In `.env`, add `EVENTS_SECRETS_MASTER_KEY_FILE` and `EVENTS_SECRETS_MASTER_KEY_ID`. The 3 `EVENTS_WEBHOOKS_*` variables are optional. Leave them out for the safe defaults.
4. Run `docker compose pull` and `docker compose up -d`. The events service applies its new migrations. They add tables only (the secrets, the outbox, the endpoints, and the deliveries).
5. Give the role `events:webhook_admin` to an admin client (see ["Service clients"](clients.md#service-clients)), if you use webhooks.

The pool of 18 connections is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change. The upgrade adds no port and no Valkey user. Do not change the key or the key ID later without the steps in ["Rotate the events master key"](events.md#rotate-the-events-master-key).

### Roll back to v0.11.0

1. Check out the release `v0.11.0`. It has the events image `0.2.1`. The image ignores the new variables.
2. Run `docker compose up -d`.
3. The new tables stay (expand only). The migrate package reports the database as ahead and applies no migration, so the image `0.2.1` starts. The old image sends no webhook, so the endpoints stay stored and idle.
4. Keep the master key file for a later upgrade. Without it, the stored signing secrets are unreadable.

## Upgrade from v0.10.0 to v0.11.0

The release `v0.11.0` changes the email image from `0.2.0` to `0.3.0`. The new image has inbound email through SES. It adds the variables `EMAIL_INBOUND_ENABLED`, `EMAIL_INBOUND_MAX_MESSAGE_BYTES`, `EMAIL_INBOUND_MESSAGES_RETENTION`, `EMAIL_SES_INBOUND_S3_BUCKET`, `EMAIL_SES_INBOUND_S3_PREFIX`, and `EMAIL_SES_INBOUND_S3_REGION`. All are optional. Inbound email stays off until you set `EMAIL_INBOUND_ENABLED=true`. Do these steps in this order:

1. Get the files of the release `v0.11.0`. The email image changes to `0.3.0`, and `EMAIL_DATABASE__MAX_CONNS` changes from 14 to 15.
2. Run `docker compose pull` and `docker compose up -d`. The email service applies the migration `0004_inbound_messages`. The migration adds a table only. The service registers the event type `email.inbound.received`.
3. Optional: turn on inbound email with the steps of ["Inbound email"](email.md#inbound-email).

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
3. Optional: switch to `ses` with the steps of ["Select the email provider"](email.md#select-the-email-provider).

The upgrade adds no client, no Valkey user, no `audit.apps` entry, and no pool change. `EMAIL_DATABASE__MAX_CONNS` stays 14 and `POSTGRES_MAX_CONNECTIONS` stays 300.

### Roll back to v0.9.0

1. If the provider is `ses`, do the steps of ["From `ses` to `smtp`"](email.md#select-the-email-provider).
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
6. Make the master key file of the email service with its mode (see ["Email service"](email.md#email-service)). Set `EMAIL_SECRETS_MASTER_KEY_FILE` and `EMAIL_SECRETS_MASTER_KEY_ID`.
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
3. In `.env`, add `HELPDESK_PUBLIC_BASE_URL`. See ["Helpdesk service"](helpdesk.md#helpdesk-service) for the rule. Until the variable exists, each Compose command stops with an error that names the variable. Optional: `HELPDESK_MCP_ALLOWED_ORIGINS`.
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

The release `v0.6.0` uses identity `0.9.1` and events `0.2.1`. Both images use [`constellation-platform-go` `v0.9.0`](https://github.com/techorionai/constellation-platform-go/tree/v0.9.0). They write only the streams `audit.stream:<app>`. The release deletes the two transition selectors for the set `audit.streams` from each Valkey user. A custom producer must use [`constellation-platform-go` `v0.9.0`](https://github.com/techorionai/constellation-platform-go/tree/v0.9.0) or later before you upgrade. An older producer logs a warning for each `SADD audit.streams`. Do these steps in this order:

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

The release `v0.6.0` deletes the transition selectors. See ["Upgrade from v0.5.0 to v0.6.0"](#upgrade-from-v050-to-v060).

Identity `0.9.0` limits the denied token entries. See ["Audit stream retention"](audit.md#audit-stream-retention) and "Valkey" for the buckets, the counter, and the new sizing rule.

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

## Upgrade from v0.2.0 to v0.3.0

The release `v0.3.0` adds the events service and the event stream ACL. It moves the clients file of identity. Do these steps in this order:

1. Make a backup of the databases and of the folder `secrets/`.
2. Before you get the new files, copy the old clients file: `install -m 0644 config/identity/clients.yaml secrets/identity-clients.yaml`.
3. Get the files of the release `v0.3.0`.
4. In `.env`, add `events` to `CONSTELLATION_SERVICES`. Add `EVENTS_DB_PASSWORD`, `EVENTS_DB_PASSWORD_URLENCODED`, `EVENTS_VALKEY_PASSWORD`, `EVENTS_CLIENT_KEY_FILE`, and `EVENTS_CLIENT_KEY_ID`. Until these values exist, each Compose command stops with an error that names the variable.
5. Run `bash scripts/new-service-client.sh events`. Set the owner of the key as the script says.
6. Run `docker compose pull`, `docker compose run --rm provision-postgres`, `docker compose run --rm provision-valkey`, then `docker compose up -d`.
7. Examine the states with `docker compose ps`.

Identity `0.6.0` to `0.7.1`: client credentials tokens get the `app` claim. Read the release notes of identity `v0.7.0` and `v0.7.1` ([v0.7.0](https://github.com/techorionai/constellation-identity/releases/tag/v0.7.0), [v0.7.1](https://github.com/techorionai/constellation-identity/releases/tag/v0.7.1)) before the update.
