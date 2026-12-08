# Operations

This page tells how to run Valkey, how to change an admin password, and how to back up and restore the platform. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Valkey](#valkey)
  - [Troubleshooting: identity gives 503 with `identity.rate_limit.unavailable`](#troubleshooting-identity-gives-503-with-identityrate_limitunavailable)
- [Change an admin password](#change-an-admin-password)
- [Backup and restore](#backup-and-restore)
  - [Troubleshooting: `provision-postgres` gives `password authentication failed`](#troubleshooting-provision-postgres-gives-password-authentication-failed)
  - [Make the key pair](#make-the-key-pair)
  - [Run and examine](#run-and-examine)
  - [Rule for the stop time](#rule-for-the-stop-time)
  - [Copy of the volume](#copy-of-the-volume)
  - [Backup to S3](#backup-to-s3)
  - [Restore](#restore)
  - [Restore from S3](#restore-from-s3)
  - [Restore to a new host](#restore-to-a-new-host)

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

Identity gives each Valkey call a limit. The default is 5 seconds. The variable `IDENTITY_VALKEY_CALL_TIMEOUT` sets it, from `500ms` to `8s`. The bucket `oauth_public` fails closed. If the main thread of Valkey stops for longer than the limit, `GET /oauth/authorize` gives 503 "Service not available". The identity log has `identity.rate_limit.unavailable` and `count request: context deadline exceeded`. The usual cause is a busy disk. The AOF `write()` blocks the main thread of Valkey. Do these steps:

1. Read the latency events. Use the admin password:

   ```sh
   docker compose exec -e REDISCLI_AUTH="$VALKEY_ADMIN_PASSWORD" valkey valkey-cli LATENCY LATEST
   docker compose exec -e REDISCLI_AUTH="$VALKEY_ADMIN_PASSWORD" valkey valkey-cli LATENCY DOCTOR
   ```

   An event `aof-write` or `aof-fsync-always` of 5000 ms or more (or more than the value of `IDENTITY_VALKEY_CALL_TIMEOUT`) is the cause.
2. Look for the text "Asynchronous AOF fsync is taking too long" in `docker compose logs valkey`. The text shows that the disk is busy.
3. If the disk is slow or busy, move the Docker data directory to a faster disk. Do not run other jobs with heavy disk writes on the same disk.
4. If the disk cannot change and the stalls are rare, increase `IDENTITY_VALKEY_CALL_TIMEOUT` in `.env` to a maximum of `8s`. Then run `docker compose up -d identity`. A longer limit keeps the page waiting during a Valkey outage. One request can make more than one sequential Valkey call, so a request can wait for a multiple of the limit. A value of `4s` or less keeps each public route of identity below the write limit of 30 seconds. The default `5s` is not below this limit. `POST /login` can make up to 6 sequential Valkey calls, so during a Valkey stall one request can wait 30 seconds. Then the client can get a cut connection in place of a 503, and the request holds a connection slot 2.5 times longer than with identity `0.14.0`. If you use the default or a longer value, set the read timeout of your reverse proxy above 30 seconds, and limit the concurrent connections to identity in the proxy. See the [security docs of identity](https://github.com/techorionai/constellation-identity/blob/v0.15.0/docs/security.md#troubleshooting-503-with-identityrate_limitunavailable) for the number of calls and the routes. If identity does not become healthy after the change, read `docker compose logs identity` for the range error.

Known limit on a slow or busy disk: the Valkey settings of this repository reduce the stalls, but they do not stop all of them. On a slow or busy disk, for example Docker Desktop on Windows, a Valkey write can stall for longer than the Valkey call limit of identity. Then a rare 503 at `/oauth/authorize` is possible. On a Linux host with a normal disk, the 503 does not occur. Use a faster disk, or a separate disk, for the `valkey-data` volume.

Sizing rules for `VALKEY_MAXMEMORY`:

- Valkey holds the event streams, the audit streams, the login counters, the authorization codes, and the rate limit keys. When the memory is full, all writes of all services fail.
- Audit streams: plan for the audit entries of `AUDIT_STREAM_RETENTION` (see ["Audit stream retention"](audit.md#audit-stream-retention)). A denied token entry is approximately 1 KB. Identity `0.9.1` limits them. Denied token entries: approximately `(R / 24 + 1) x TOKEN_DENIED_GLOBAL limit x 1 KB`. `R` is the longer of `AUDIT_STREAM_RETENTION` and the longest stop of the audit service, in hours. With the default limit 100000 and `R` = 24, this is approximately 200 MB. Add approximately `(R / 24 + 1) x 14400 x 1 KB` (approximately 14 MB for `R` = 24) for each registered client, for the bucket `token_denied_client`. Add approximately 4800 denied login entries (approximately 5 MB) for each IP that you expect in 24 hours. Add approximately 2 MB of rate limit keys for each IPv6 /48 prefix. When the rate limits are off, the denied token bound is for each replica. Add a rate limit in the reverse proxy. When the memory is full, `provision-valkey` cannot register a new service.
- Use the longer of `AUDIT_STREAM_RETENTION` and the longest stop of the audit service. Do not make it shorter to save memory.
- Add the memory of the event streams and the other keys. Then add at least 25 percent of free memory. The AOF rewrite also needs memory.
- Watch `used_memory` and `maxmemory` in the metrics. Raise `VALKEY_MAXMEMORY` before `used_memory` is at 80 percent of it.

`valkey-server` does not run as root. A first start with an empty `valkey-data` volume writes the ACL file with the `default` user and the SHA-256 hash of `VALKEY_ADMIN_PASSWORD`. A later start does not change the file. `provision-valkey` always runs `ACL SAVE`, also with no service, so an old ACL file with a plain text password changes to a hash.

## Change an admin password

PostgreSQL, Valkey, and Grafana read the admin password at the first start of an empty volume only. A change of the value in `.env` alone has no effect. Use these steps, and then change the value in `.env`.

- PostgreSQL: `docker compose exec postgres psql -U postgres -c "ALTER ROLE postgres PASSWORD '<new>'"`.
- Valkey: `docker compose exec -e REDISCLI_AUTH=<old> valkey valkey-cli ACL SETUSER default '><new>'`. Then run `ACL SAVE` the same way. Then remove the old password with `ACL SETUSER default '<old'`, where `old` is the old password.
- Grafana: set the new value in `.env`, run `docker compose up -d grafana`, and run `docker compose exec grafana sh -c 'grafana cli admin reset-admin-password "$GF_SECURITY_ADMIN_PASSWORD"'`. This keeps the password out of the shell history.

To change the password of a service, change the two values in `.env` and run both provisioning services again (see ["Add a service"](clients.md#add-a-service), step 6). Then restart the service.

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

1. Make the key pair in a folder of your own (a new install does this in [step 4 of the install procedure](install.md#step-4-make-the-secrets)). The image runs as the user `65532`, so `--user "$(id -u)"` makes the identity file belong to you:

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

The volume `backup-data` is on the same host as PostgreSQL. A loss of the host loses the backups. Use the S3 target (see ["Backup to S3"](#backup-to-s3)), or copy the volume to another place:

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
