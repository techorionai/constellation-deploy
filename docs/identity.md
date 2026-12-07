# Identity and users

This page tells how to set up the identity service and how to add users and agents. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Identity](#identity)
  - [Master key](#master-key)
  - [Issuer, port, and clients file](#issuer-port-and-clients-file)
  - [Upstream login](#upstream-login)
  - [Lock-out warning](#lock-out-warning)
  - [First admin](#first-admin)
- [Add users and agents](#add-users-and-agents)
  - [Before you start](#before-you-start)
  - [Invite a person](#invite-a-person)
  - [Roles](#roles)
  - [Give a role to an existing user](#give-a-role-to-an-existing-user)
  - [Agents](#agents)
  - [No email service](#no-email-service)
  - [Troubleshooting](#troubleshooting)

## Identity

The service `identity` is the identity provider of the platform. It uses the image `ghcr.io/techorionai/constellation-identity:0.15.0`. It uses the database `identity` and the Valkey user `identity` that the provisioning services make from the name `identity` in `CONSTELLATION_SERVICES`.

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
- Keep a copy of the key in a safe place. If the key is lost, all signing keys and secrets in the database are unreadable. This includes the client secrets of Google and Microsoft. Identity then stops at the start with a message. The operator runs the command `docker compose run --rm --no-deps identity rotate-signing-keys --force` to make new signing keys. It is the `rotate-signing-keys --force` command of identity.

### Issuer, port, and clients file

- `IDENTITY_ISSUER` is the public URL that browsers use. `.env.example` has the value `http://localhost:8080`. It must agree with `IDENTITY_BIND` and `IDENTITY_PORT`. Identity accepts an `http` issuer only for `localhost`, `127.0.0.1`, and `[::1]`.
- The public port is `${IDENTITY_BIND:-127.0.0.1}:${IDENTITY_PORT:-8080}`. The admin port `9090` is not published.
- A host other than `localhost` needs TLS. The session cookie has the flag `Secure`, and the issuer rule needs `https`. TLS is out of scope for this repository. Use a TLS reverse proxy.
- Keep `IDENTITY_BIND` on `127.0.0.1` unless a TLS reverse proxy runs on the same host. With `IDENTITY_BIND=0.0.0.0` and an `http://localhost` issuer, identity serves plain HTTP on all interfaces. Tokens and client assertions then go on the network in plain text. A port that Docker publishes also bypasses host firewalls such as `ufw`.
- With a reverse proxy, set `IDENTITY_TRUSTED_PROXIES` in `.env` to the CIDR of the proxy. Identity then uses `X-Forwarded-For` from the proxy. If you do not set it, identity sees the proxy address as the client address of all users. They then share one login lockout (50 failures in 15 minutes), and the audit log has the proxy address.
- The values of `IDENTITY_DB_PASSWORD_URLENCODED` and `IDENTITY_VALKEY_PASSWORD` are plain environment values of the container. A user of `docker inspect` can read them. Such a user has Docker access, which is almost root. The base services do the same for their admin passwords. Identity has no `_FILE` form for these values. This is a known limit.
- Identity limits the requests to its public endpoints with counters in Valkey. Valkey must be healthy. Most limits fail closed with status 503 when Valkey is down. The defaults need no setting. `IDENTITY_RATE_LIMIT__ENABLED`, `IDENTITY_RATE_LIMIT__<BUCKET>__LIMIT`, and `IDENTITY_RATE_LIMIT__<BUCKET>__WINDOW` are optional. Compose passes `IDENTITY_VALKEY_CALL_TIMEOUT` (the time limit of one Valkey call, default `5s`). See ["Configuration"](configuration.md). The bucket `idp` counts the start and the callback of the upstream login. It gives 30 requests in 1 minute for one IP. Compose does not pass `IDENTITY_IDP__HTTP_TIMEOUT` (one deadline for all outbound calls of one request to a provider, default `10s`, range `1s` to `25s`). To change it, add `IDENTITY_IDP__HTTP_TIMEOUT: ${IDENTITY_IDP_HTTP_TIMEOUT:-10s}` to the identity `environment` in `compose.yaml` and set `IDENTITY_IDP_HTTP_TIMEOUT` in `.env`. Add `IDENTITY_RATE_LIMIT__*` settings in the same way.
- The limits use the client IP. Behind a proxy without `IDENTITY_TRUSTED_PROXIES`, all clients share the limits of the proxy address, also the bucket `idp` and the bucket `token_denied`. The gate for denied audit entries stays on when `IDENTITY_RATE_LIMIT__ENABLED=false`. Each trusted proxy must append the address of its peer to `X-Forwarded-For`.
- To remove the login lock of one email, run `docker compose exec identity /identity unlock-login <email>`.
- An admin with no MFA must set up TOTP or register a passkey at the next login. This rule is on by default. The Compose file does not pass `IDENTITY_MFA__REQUIRE_FOR_ADMINS` to the container, so you cannot change the rule in `.env`. The service seals the TOTP secrets with the master key of identity. After the upgrade, each admin must set up TOTP or register a passkey at once. Until then, a person who knows the password of the admin can set up the second factor.
- To remove the TOTP factor, the recovery codes, and all passkeys of a user who lost the device and the recovery codes, or a user with passkeys only (such a user has no recovery codes), run `docker compose exec identity /identity reset-mfa <email>`. Before you run it, check the identity of the requester outside the service, for example in person or by a call. After the reset, the password alone gives a login and a new second factor. The user must set up TOTP or register a passkey at once.
- Users can register passkeys on the page `/account/passkeys`. The RP ID of a passkey is the host of `IDENTITY_ISSUER`. For a local use, set `IDENTITY_ISSUER` to `http://localhost:8080`, not `http://127.0.0.1:8080`. An issuer with an IP address as host turns passkeys off. Then the hosted passkey pages give 404, and a stored passkey does not count as a second factor. A change of the issuer host makes all stored passkeys useless. Warning: do not change the issuer host to an IP address after users registered passkeys. A user with passkeys only can then log in with the password alone. An admin with passkeys only can then set up TOTP after a login with the password alone. Before you change the issuer host, tell the users to register TOTP or a second passkey. See also "Lock-out warning". The setting `IDENTITY_WEBAUTHN__ENABLED` (default `true`) turns passkeys off. The Compose file does not pass it to the container, so you cannot change it in `.env`.
- The `invite` command of identity (see [Invite a person](#invite-a-person)) sends the invite email through the email service at `http://email:8080`. `compose.yaml` sets `IDENTITY_EMAIL__URL` and `IDENTITY_EMAIL__ALLOW_INSECURE_HTTP`, as for the other internal clients. `IDENTITY_EMAIL__FROM` comes from `IDENTITY_EMAIL_FROM` in `.env`. The default is `no-reply@example.com`. The domain `example.com` cannot send real mail, so set your own address. `IDENTITY_EMAIL__FROM_NAME` comes from `IDENTITY_EMAIL_FROM_NAME`. The default is `Constellation`. Only the command `invite` reads these values, and it checks them. The service `identity` does not check them at the start, and it does not depend on the email service. See ["Add users and agents"](#add-users-and-agents).
- `secrets/identity-clients.yaml` is the clients file. The script `scripts/new-service-client.sh` writes it (see ["Service clients"](clients.md#service-clients)). Identity reads it only at the start, so restart `identity` after each change.
- The `AllowInsecureHTTP` options of the services that call identity are for local Compose only (see ["Add a service"](clients.md#add-a-service)). Production uses `https` and keeps the options `false`.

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

   On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command (see the [Git Bash note](install.md#windows-notes)).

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
  - Last active admin, or no other admin can use the admin API: do the restore path first. Set the client ID again and store the secret again (see ["Upstream login"](#upstream-login)), or set the issuer host back to the old host so that passkeys work. Run `docker compose up -d identity`. The admin can then log in. The admin sets a password at `/account/password`, or links a second method, before you remove the provider again. Identity gives 409 `last_admin` when you disable the last active admin, and the command `setup-link` does not work when an admin exists. Thus the disable path below is not possible for this user.
  - Other users: first try the restore path above. If you cannot restore the method, another admin does this. Disable the user (`Users_update` with `disabled` `true`). Enable the user (`Users_update` with `disabled` `false`). Identity gives the status `invited` to an enabled user that has no login method. Then send an invite (`Invites_create`). The user accepts the invite and sets a password. The disable also revokes the sessions and the API tokens of the user. An enable does not restore the API tokens. The user must make new tokens.
  - A user who has a password and lost the second factor: the operator runs `docker compose exec identity /identity reset-mfa <email>`. The command `reset-mfa` does not use the rule "last login method". It writes the log event `identity.mfa.reset_last_login_method` if the user then has no login method.

### First admin

At the first start, identity writes one log record with the message `identity: first-admin setup link pending`. The record says that a setup link exists. The log never has the link, because a person who can read the log could take over the install. To get the link, run:

```sh
docker compose exec identity /identity setup-link
```

On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command (see the [Git Bash note](install.md#windows-notes)).

The command prints the link and deletes the earlier unused links. Run it again to get a new link. If an admin exists, it prints an error. Do not put the link in a log, a ticket, or a chat.

The admin must set up TOTP or a passkey on the setup page. The TOTP path ends on the recovery codes page. The passkey path ends on the passkeys page and gives no recovery codes, so the admin must register two passkeys. A passkey needs the host `localhost` or a domain name, not an IP address. On each of these pages, "Continue" opens the page "You are logged in". The page has a link to each app, for example "helpdesk UI", and a link to "Account security". Do step 8 after this setup.

The install procedure has these commands in [step 7](install.md#step-7-make-the-first-admin) and [step 8](install.md#step-8-give-the-admin-a-helpdesk-role). The first admin has the role `identity:admin` only. To use the helpdesk UI, give the admin a helpdesk role. Run the command after the service `helpdesk` is `healthy`, because the role must be in the manifest that the helpdesk published:

```sh
docker compose exec identity /identity assign-role <admin email> helpdesk:admin
```

On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command (see the [Git Bash note](install.md#windows-notes)).

The command prints `assigned`, or `already assigned` if the user has the role. It exits with 1 and prints the reason if the user or the role does not exist. The command `list-roles <email>` shows the roles of a user. On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command, because Git Bash changes an argument that starts with `/`.

## Add users and agents

An admin adds a person with the `invite` command of identity (see [Invite a person](#invite-a-person)). Identity makes the user and an invite, gives the role, and sends the invite email through the email service. The person opens the link in the email and sets a password. Run the commands on the host of the stack, in the folder of the Compose files.

### Before you start

- The stack runs, and the services `identity` and `email` are `healthy`.
- An email admin made a sender rule of the app `identity` for the address of `IDENTITY_EMAIL_FROM` ([step 9 of the install procedure](install.md#step-9-make-the-sender-rules) does it, and see ["Issuer, port, and clients file"](#issuer-port-and-clients-file)). The rule has the kind `address`:

  ```sh
  docker compose run --rm --no-deps -T email sender-rules create --app identity --kind address --value <IDENTITY_EMAIL_FROM>
  ```

- `IDENTITY_EMAIL_FROM` is a valid email address. `IDENTITY_EMAIL_FROM_NAME` has 100 characters at most and no control character. The command `invite` checks both values. A bad value gives exit 1 before the command makes the user, and stderr names the variable. The service `identity` does not check them at the start.
- For a local test, start the stack with the profile `mailpit`. Mailpit shows the invite email at `http://127.0.0.1:8025`.

### Invite a person

```sh
docker compose exec identity /identity invite <email> [<app>:<role>]
```

On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command (see the [Git Bash note](install.md#windows-notes)).

- `<email>` is the address of the person.
- `<app>:<role>` is a role from the table in ["Roles"](#roles). The argument is optional. Without it, the user has only the role `identity:user`. All users hold this role, and the command writes no role row for it.
- Put the options before the email. `--name <name>` sets the display name. The default is the text of the email before `@`. `--timeout <duration>` sets the time limit of the whole command. The default is `60s`. `--print-link` prints the link and sends no email (see ["No email service"](#no-email-service)).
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
| `helpdesk:admin` | Also change the SLA policies at `/settings/sla` (scope `helpdesk:sla_policy:write`) and the teams at `/teams` (scope `helpdesk:team:write`). |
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

On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command (see the [Git Bash note](install.md#windows-notes)).

Use `assign-role` for a user with the status `active`, because `invite` refuses such a user. `list-roles` shows the roles of the user. `revoke-role` removes one role.

### Agents

- A support agent is a person with a helpdesk role. Invite the agent as a user, for example with `helpdesk:support_agent`.
- An AI agent is an agent principal. It is not a user, and it gets no invite and no email. The admin makes it with the identity admin API (`Agents_create` and `AgentRoles_assign`). The agent acts only for a user, with token exchange. See [`docs/admin-api.md`](https://github.com/techorionai/constellation-identity/blob/v0.15.0/docs/admin-api.md) and [`docs/tokens.md`](https://github.com/techorionai/constellation-identity/blob/v0.15.0/docs/tokens.md) of `constellation-identity` at the tag `v0.15.0`.
- A script or a service that calls the API with no user is a service client (see ["Service clients"](clients.md#service-clients)).

### No email service

Use `--print-link` when the email service is not available:

```sh
docker compose exec identity /identity invite --print-link <email> [<app>:<role>]
```

On Git Bash for Windows, put `MSYS_NO_PATHCONV=1` before the command (see the [Git Bash note](install.md#windows-notes)).

The command prints the link and sends no email. The link is a credential. Give it to the person through a safe channel. Do not put it in a ticket, a chat, or a log.

### Troubleshooting

Each row is an error of the command `invite` with exit 1. For each send error, run the same command again after the action. The result is `invited again`.

| stderr text or cause | Cause | Action |
| -------------------- | ----- | ------ |
| The user is `active` | The person has an account. | Use `assign-role`. |
| The user is `disabled` | An admin disabled the user. | Enable the user first (`Users_update` with `disabled` `false`), or use another address. |
| Unknown role | The role is not in a published manifest. | Use a role of the table in ["Roles"](#roles). Start the service of the app first. |
| No active signing key | Identity has not made its first signing key. | Start the service `identity` one time, then run the command again. |
| Two runs at the same time | Another run made the user first. | Run the command again. The result is `invited again`. |
| A missing or bad `IDENTITY_EMAIL__*` value | The settings of the email client are wrong. | Change the variable that stderr names in `.env`. Run `docker compose up -d identity`. Run the command again. |
| `the email service does not allow the sender` (kind `sender_not_allowed`) | No sender rule of the app `identity` for the `from` address. | Make the sender rule (see ["Before you start"](#before-you-start)). Run the command again. |
| 401 just after a key rotation | The email service loads the new key late. | Wait some minutes. Run the command again. |
| 403 or another 4xx | The email service refuses the token of the app `identity`. | Examine the logs of the email service and the token. Run the command again. |
| 503 or no connection | The email service is not available. | Make sure that the email service is `healthy`. Run the command again. |
| `the address is on the suppression list of the email service` (kind `suppressed`) | The address had a bounce or a complaint. | Make sure with the person that the address has no error, or use another address. To delete the address from the suppression list, an operator with the role `email:admin` calls `Suppressions_delete` of the email API (see [`docs/api.md`](https://github.com/techorionai/constellation-email/blob/v0.7.0/docs/api.md) of `constellation-email` at the tag `v0.7.0`). |
