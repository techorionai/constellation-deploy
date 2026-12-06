# Service clients and provisioning

This page tells how to make clients, how to provision the objects of a service, and how to add a service. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Service clients](#service-clients)
- [Public clients](#public-clients)
- [Provisioning](#provisioning)
- [Add a service](#add-a-service)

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
- The script uses the rules of the clients file of ["Service clients"](#service-clients) (`scripts/lib/clients-file.sh`): the 3 forms of the file, a refusal of an ID that exists, an atomic write, and the mode `0644`. The default clients file is `./secrets/identity-clients.yaml`.
- Identity uses the origins of the redirect URIs of the enabled public clients as the CORS origins of `/oauth/token`, `/oauth/revoke`, and `/oauth/userinfo`.
- Run the script before `docker compose up -d`, or restart identity after it.

## Provisioning

`CONSTELLATION_SERVICES` has the service names, for example `identity,audit`. A name matches `^[a-z][a-z0-9_]{0,31}$`. The names `default`, `public`, `postgres`, `template0`, `template1`, `backup`, and each name that starts with `pg_` are reserved. For each name `<svc>`, `.env` has `<SVC>_DB_PASSWORD` and `<SVC>_VALKEY_PASSWORD` (upper case).

Two one-shot services make the objects. They are idempotent. A second run gives the same result.

- `provision-postgres` makes the role `<svc>` and the database `<svc>` with the role as owner. It removes the `CONNECT` permission of `PUBLIC` and gives it to the role. A service cannot connect to the database of another service. The script also removes `CONNECT` and `TEMP` of `PUBLIC` on the databases `postgres` and `template1`, and it sets `CONNECTION LIMIT` of each role to `SERVICE_DB_CONNECTION_LIMIT`. It also makes the read-only role `backup` for the backup job (see ["Backup and restore"](operations.md#backup-and-restore)). It checks `BACKUP_DB_PASSWORD` like the other passwords, before it changes anything.
- `provision-valkey` makes the ACL user `<svc>`. The user can use the keys `<svc>:*` and the commands `+@all -@admin -@dangerous -@scripting -function -scan -randomkey -dbsize -memory`. A service in `VALKEY_SCRIPTING_SERVICES` also gets `+eval +evalsha` (see ["Email service"](email.md#email-service)). Valkey does not filter `SCAN`, `RANDOMKEY`, `DBSIZE`, and `MEMORY` by key pattern, so they would show the key names of other services. A script (`EVAL`) can block Valkey for all services, so only the services in `VALKEY_SCRIPTING_SERVICES` can run one. The risk is accepted for the email service: a script of the email user that loops for ever makes Valkey answer `BUSY` to all users after 5 seconds, and the user `email` cannot stop it. To recover, run `SCRIPT KILL` with the admin user. If the script wrote a key, `SCRIPT KILL` gives `UNKILLABLE`. Then run `SHUTDOWN NOSAVE` with the admin user and start Valkey again. Valkey loses the writes after the last save. An attacker needs the Valkey password of the email service or code execution in its container. Each user also has the selectors for the event streams (see ["Event stream ACL"](events.md#event-stream-acl)) and one selector for the audit streams (see ["Audit stream ACL"](audit.md#audit-stream-acl)). The reader user has two more. The script registers each service in the set `audit.apps` (see ["Audit stream ACL"](audit.md#audit-stream-acl)). The script saves the users to the ACL file in the `valkey-data` volume, so they stay after a restart. The ACL file has the SHA-256 hash of each password, not the password. When you delete a name from `CONSTELLATION_SERVICES`, `provision-valkey` deletes it from `audit.apps`. The ACL user of the name stays.

The scripts do not print passwords, and they do not put passwords on a command line. The scripts reject the placeholder `change-me`, a password with fewer than 12 characters, and a Valkey password with white space, before they change anything. Services connect to PostgreSQL directly. Do not put a pooler in transaction mode between them, because it breaks the advisory locks of the migrations.

## Add a service

1. Add the name to `CONSTELLATION_SERVICES` in `.env`.
2. Add `<SVC>_DB_PASSWORD` and `<SVC>_VALKEY_PASSWORD` to `.env`.
3. If the service gets tokens from identity, run `bash scripts/new-service-client.sh <svc> [role ...]` and follow the steps that it prints (see ["Service clients"](#service-clients)).
4. Add a service block to `compose.yaml` (the template below). The `events` block is an example of a service client.
5. A new service gets 3 selectors: two for event streams and one for audit streams. A custom producer must use [`constellation-platform-go` `v0.9.0`](https://github.com/techorionai/constellation-platform-go/tree/v0.9.0) or later. An older producer logs a warning for each `SADD audit.streams`, because no user can write that set. `provision-valkey` registers the new service in `audit.apps`. The audit service does not find a service that is not registered, so run `provision-valkey` before the service starts. Only the user that `AUDIT_STREAM_READER` names reads audit streams. Do not name a new service as the reader.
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

Give the private key of the client as a Compose secret. Never put the key in `.env` or in an `environment` value, because `docker inspect` shows it. Add this to the service block and to the top level of `compose.yaml`. Keep the key file in the folder `secrets/` with the owner `65532:65532` and the mode `0400` (see ["Service clients"](#service-clients)):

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

The internal network has no TLS. With `sslmode=disable`, [`constellation-platform-go`](https://github.com/techorionai/constellation-platform-go) writes a `warn` log record at each start. The warning is expected on the internal network.
