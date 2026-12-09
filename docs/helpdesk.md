# Helpdesk

This page tells how to run the helpdesk service. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Helpdesk service](#helpdesk-service)
  - [Email replies](#email-replies)
  - [Inbound email in the helpdesk](#inbound-email-in-the-helpdesk)
  - [Helpdesk UI](#helpdesk-ui)
  - [Web form in the helpdesk](#web-form-in-the-helpdesk)

## Helpdesk service

The service `helpdesk` keeps customers and tickets. To install it, follow the [install procedure](install.md). To see how customers reach it, see [How customers reach you](customers.md). It uses the image `ghcr.io/techorionai/constellation-helpdesk:0.19.0`, the database `helpdesk`, and the Valkey user `helpdesk`. It publishes its API port `8080` as `${HELPDESK_BIND:-127.0.0.1}:${HELPDESK_PORT:-8081}`. The admin port `9090` is not published.

- The helpdesk is a service client, as the events service is (see ["Service clients"](clients.md#service-clients)). Make its key with `bash scripts/new-service-client.sh helpdesk events:producer email:sender email:inbound_reader`. The role `events:producer` lets the helpdesk register its event types. The role `email:sender` lets it send replies. The role `email:inbound_reader` lets it read inbound mail. The role `email:inbound_reader` reads all inbound mail of the install, so give it to the helpdesk client only. The helpdesk reads the private key as the Compose secret `helpdesk_client_key` from the file `HELPDESK_CLIENT_KEY_FILE`.
- It starts after identity and events are healthy. It is ready only after it publishes its event types and its manifest to the events service. If `readyz` does not give 200, examine `HELPDESK_CLIENT_KEY_ID` and the clients file first.
- The helpdesk checks a token with the keys of identity. For an opaque token, it calls the introspection endpoint at `http://identity:8080/oauth/introspect`. `compose.yaml` sets this URL, because the default URL comes from the issuer, which is not the address in the Compose network.
- The manifest of the helpdesk has 3 roles: `support_agent` (the five scopes for customers and tickets, with `helpdesk:ticket:reply`), `viewer` (the two read scopes), and `admin`. The role `viewer` cannot send a reply. The role `admin` has `helpdesk:sla_policy:write` and `helpdesk:team:write`. It is for the users who change the SLA policies on the page `/settings/sla` and the teams on the page `/teams` of the UI. The role `support_agent` cannot change an SLA policy or a team. Identity makes the roles `helpdesk:support_agent`, `helpdesk:viewer`, and `helpdesk:admin`. Give a role to a person or to a service with the operation `UserRoles_assign` of identity, or in the clients file for a service client.
- The audience of a token for the helpdesk is `helpdesk`. A token of another audience gives 401. A token with too few scopes gives 403.
- `HELPDESK_TRUSTED_PROXIES` is the CIDR list of the reverse proxies in front of the helpdesk. If you use a proxy and do not set it, the helpdesk sees the address of the proxy as the client address of all callers, and the audit entries have the proxy address. Each trusted proxy must append the address of its peer to `X-Forwarded-For`.
- Keep `HELPDESK_BIND` on `127.0.0.1` unless a TLS reverse proxy runs on the same host. With `HELPDESK_BIND=0.0.0.0`, the helpdesk serves plain HTTP on all interfaces, and tokens go on the network in plain text. A port that Docker publishes also bypasses host firewalls such as `ufw`.
- The helpdesk pool has 13 connections (`HELPDESK_DATABASE__MAX_CONNS`). The rule of the current image is in [`docs/configuration.md`](https://github.com/techorionai/constellation-helpdesk/blob/v0.19.0/docs/configuration.md) of `constellation-helpdesk` at the tag `v0.19.0`. The image `0.8.0` needed 8 or more. The reply worker, the stream consumer, the key cleanup, the retention job `inbound_log`, and the SLA worker each need a connection, so the value is 13. The SLA worker is the new user of one connection. The web form transaction uses a connection of the API, so it needs no extra connection. 13 is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change. A change of this value must not go below 13 or the rule in `docs/configuration.md` of the helpdesk image. Check 18 of `scripts/check-compose.sh` fails for a value less than 13.
- The SLA worker claims the due SLA targets. Two variables set it. They are empty by default, so the image default applies: `HELPDESK_SLA_POLL_INTERVAL` maps to `HELPDESK_SLA__POLL_INTERVAL` (default `30s`, range `5s` to `5m`) and `HELPDESK_SLA_BATCH_SIZE` maps to `HELPDESK_SLA__BATCH_SIZE` (default `100`, range `1` to `1000`). Set a value in `.env` with no change to `compose.yaml`. The helpdesk stops at the start if a value is out of range. Check 17 examines the values of `.env.example`.
- The image `0.12.0` has the page `/settings/sla` in the UI and 2 more MCP tools: `list_sla_policies` (scope `helpdesk:ticket:read`) and `update_sla_policy` (scope `helpdesk:sla_policy:write`). A ticket has the field `sla`. The API has the operations `SlaPolicies_list` and `SlaPolicies_update`.
- The image `0.17.0` has teams and ticket assignment. The UI has the page `/teams`. The helpdesk has 9 more MCP tools. Three tools need the scope `helpdesk:ticket:read`: `list_teams`, `get_team`, and `list_team_members`. The tool `assign_ticket` needs `helpdesk:ticket:write`. Five tools need the scope `helpdesk:team:write`: `create_team`, `update_team`, `delete_team`, `add_team_member`, and `remove_team_member`. Only the role `admin` has `helpdesk:team:write`.
- The helpdesk has an MCP server. The endpoint is `POST /mcp` on the helpdesk port. The metadata of the protected resource is at `GET /.well-known/oauth-protected-resource/mcp`. A client asks identity for a token with the parameter `audience=helpdesk`. Identity does not support the RFC 8707 parameter `resource`. The tools check the scopes of the token. A token with too few scopes gives 403 with the code `insufficient_scope`.
- `HELPDESK_PUBLIC_BASE_URL` is required. An install that is not local must use an `https://` address with no path and no `/` at the end. The helpdesk does not start with a value that breaks this rule.
- `HELPDESK_MCP_ALLOWED_ORIGINS` is empty by default. A request with no `Origin` header is always accepted. Server clients send no `Origin` header.
- Bifrost settings (roadmap item R20): set the connection type to Streamable HTTP and the URL to `<HELPDESK_PUBLIC_BASE_URL>/mcp`. Set `auth_type` to `none` and `allowed_extra_headers` to `["authorization"]`. Bifrost then sends the `Authorization` header of the caller to the helpdesk. Callers must authenticate to Bifrost with its own header, for example `x-bf-vk`. Never put a Bifrost key in `Authorization`, because the key goes to the helpdesk. Only a helpdesk token with the audience `helpdesk` goes in `Authorization: Bearer <token>`.
- The smoke test makes the client `smoke_helpdesk` with the roles `helpdesk:support_agent` and `events:reader`. It gets a token with a `private_key_jwt` assertion and creates a customer and a ticket with the REST API and with the MCP endpoint (checks M1 to M10, with 22 tools in M6). It also makes the sender rule of the helpdesk, sends a reply, and examines the email in Mailpit (check 049-S2). Then it examines the audit entry in the audit database and the event types in the event catalog. The check 026-S3 lists the 4 SLA policies. The check 026-S5 asks for the scope `helpdesk:sla_policy:write` with the client `smoke_helpdesk` (role `support_agent`). It passes if identity refuses the scope with `invalid_scope`, or if the token has no such scope. The checks 026-S1, 026-S2, and 026-S4 examine the web form (see ["Web form in the helpdesk"](#web-form-in-the-helpdesk)).

### Email replies

The helpdesk sends the reply of an agent to the customer by email, through the email service at `http://email:8080`. `compose.yaml` sets `HELPDESK_EMAIL__URL` and `HELPDESK_EMAIL__ALLOW_INSECURE_HTTP`, as for the other internal clients. The helpdesk does not start without `HELPDESK_EMAIL__URL` and `HELPDESK_EMAIL__FROM`. `HELPDESK_EMAIL__FROM` comes from `HELPDESK_EMAIL_FROM` in `.env`. The default is `support@example.com`. The domain `example.com` cannot send real mail, so set your own address. `HELPDESK_EMAIL__FROM_NAME` comes from `HELPDESK_EMAIL_FROM_NAME`. The default is `Support`.

The permission `helpdesk:ticket:reply` lets a principal send a reply. The role `support_agent` has it. The role `viewer` does not have it. The helpdesk client needs the role `email:sender` in `secrets/identity-clients.yaml`. Without it, each reply fails with a token error, and the helpdesk tries again until `HELPDESK_REPLIES__MAX_AGE` (2 hours).

The Compose files make no sender rule. An email admin makes it, and [step 9 of the install procedure](install.md#step-9-make-the-sender-rules) does it for a new install. Without the rule, each reply fails with the kind `sender_not_allowed`. Make the rule for the app `helpdesk` and the address `HELPDESK_EMAIL_FROM`. The helpdesk sends from one address only, so the rule has the kind `address`. Do not use the kind `domain` for the helpdesk. With a `domain` rule, a helpdesk token can send email from all addresses of the domain. The example uses the address `support@example.com`:

```sh
docker compose run --rm --no-deps -T email sender-rules create --app helpdesk --kind address --value support@example.com
```

The command prints `created <id>`, or `exists <id>` if the rule exists. Use `--no-deps` so that Compose does not check the dependencies again on a stack that runs. The command `sender-rules list --app helpdesk` shows the rules, and `sender-rules delete --id <id>` deletes one. If a command does not end, see ["Troubleshooting: an email CLI command does not end"](email.md#troubleshooting-an-email-cli-command-does-not-end). The second way is the email API with a token that has the scope `email:sender:write`:

```sh
curl -fsS -X POST http://<email host>:8080/v1/sender-rules \
  -H "Authorization: Bearer $EMAIL_ADMIN_TOKEN" -H "Content-Type: application/json" \
  -d '{"app":"helpdesk","kind":"address","value":"support@example.com"}'
```

The email service has no published port in the default install. For the API call, use a port forward, or run the call from a container in the network `services`.

The subject of a reply is `Re: <ticket subject> [#<number>]`. The token `[#<number>]` lets the inbound path find the ticket when a mail client drops the headers.

### Inbound email in the helpdesk

The helpdesk makes a ticket from an inbound email. The email service publishes the event `email.inbound.received`. The helpdesk consumes it from `events.stream:email` with the group `helpdesk`, reads the message with its own token (role `email:inbound_reader`), and makes a ticket or adds a message to a ticket. The inbound path is off when `HELPDESK_INBOUND_ADDRESSES` is empty. To turn it on, set `HELPDESK_INBOUND_ADDRESSES` in `.env` to the SES receiving addresses (see ["Inbound email"](email.md#inbound-email)), with a comma between the items. The email service must also have `EMAIL_INBOUND_ENABLED=true`. `scripts/check-compose.sh` shows a warning if only the helpdesk part is set. The helpdesk treats a sender as verified only when the DMARC verdict is `pass`.

The table gives each setting. The names that the image reads for the `.env` variables are also in the table of [Names](configuration.md#names). A `.env` name of "None" means that Compose does not pass the setting, and the image default applies.

| `.env` name | Config name | Default | Rule |
| ----------- | ----------- | ------- | ---- |
| `HELPDESK_INBOUND_ADDRESSES` | `HELPDESK_INBOUND__ADDRESSES` | empty | A comma list of email addresses. An empty list turns the path off. |
| `HELPDESK_INBOUND_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `HELPDESK_INBOUND__MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | 20 | 1 to 1000. Lower it during a flood, then restart the helpdesk. |
| `HELPDESK_INBOUND_MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR` | `HELPDESK_INBOUND__MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR` | 200 | 1 to 100000. Lower it during a flood, then restart the helpdesk. |
| None | `HELPDESK_INBOUND__READ_TIMEOUT` | `60s` | `5s` to `5m`. |
| None | `HELPDESK_INBOUND__CLAIM_IDLE` | `10m` | 2 times `HELPDESK_INBOUND__READ_TIMEOUT` or more. |
| None | `HELPDESK_RETENTION__INBOUND_LOG__PERIOD` | `168h` | `72h` or more. |
| None | `HELPDESK_EMAIL__TIMEOUT` | `10s` | `1s` to `60s`. |
| None | `HELPDESK_REPLIES__POLL_INTERVAL` | `2s` | `100ms` to `1m`. |
| None | `HELPDESK_REPLIES__MAX_AGE` | `2h` | `10m` to `24h`. |
| None | `HELPDESK_REPLIES__LEASE` | `60s` | Larger than `HELPDESK_EMAIL__TIMEOUT`. |
| None | `HELPDESK_REPLIES__BATCH_SIZE` | 10 | 1 to 100. |

`scripts/check-compose.sh` (check 16) examines the 3 `.env` names of the first rows in `.env.example`.

The smoke test cannot receive real email, because it has no SES. It adds an `email.inbound.received` event with an unknown message ID to `events.stream:email`. It proves the stream ACL, the group, the role, and the token of the read path: the helpdesk reads the event, gets 404, and records the outcome `expired`. The audit entry of the email service has the result `invalid`.

### Helpdesk UI

The helpdesk image serves a web UI for support agents and viewers. The UI is at `<HELPDESK_PUBLIC_BASE_URL>/`. It logs in users through identity, with a public client and PKCE.

- Set `HELPDESK_PUBLIC_BASE_URL` in `.env`. Then make the public client with the value of that variable: `bash scripts/new-public-client.sh helpdesk-ui helpdesk <HELPDESK_PUBLIC_BASE_URL>` (see ["Public clients"](clients.md#public-clients)). `compose.yaml` sets `HELPDESK_UI__CLIENT_ID` to `helpdesk-ui`. The client ID in the clients file must be the same. Do not use another ID in the command, because the UI and identity then do not match and the login fails. If you must use another ID, change `HELPDESK_UI__CLIENT_ID` in `compose.yaml` to the same value.
- The redirect URI must be equal to `<HELPDESK_PUBLIC_BASE_URL>/auth/callback`. If you change `HELPDESK_PUBLIC_BASE_URL`, change the entry in the clients file and restart identity. Identity reads the clients file at the start only. The script refuses to add a client that exists. Delete the old `helpdesk-ui` entry from the clients file by hand and then run the script again. A loopback entry (`http://localhost:8081/auth/callback`) that stays in the clients file of a public install lets a local process on the machine of a user get a login code. Replace it, and then restart identity.
- `IDENTITY_ISSUER` must be a URL that the browser can open. The Content Security Policy of the UI allows `connect-src` to the helpdesk origin and the origin of the issuer.
- Give the role `helpdesk:support_agent`, `helpdesk:viewer`, or `helpdesk:admin` to a user with the command `docker compose exec identity /identity assign-role <email> helpdesk:<role>`. Run it after the service `helpdesk` is `healthy`. The second way is the operation `UserRoles_assign` of identity, with the token of an admin. The user must log in again after the change, because a token that was issued before the change does not have the new scopes. A user with no helpdesk role sees the page "No help desk role" after the login. The page says "You have no help desk role. Ask an admin to give you one." After the role is given, select "Try again" (see [step 8 of the install procedure](install.md#step-8-give-the-admin-a-helpdesk-role)). After an upgrade to the image `0.12.0`, no user has the role `helpdesk:admin`. Give it to the users who change the SLA policies.
- Open `<HELPDESK_PUBLIC_BASE_URL>/` in a browser to use the UI.
- Routes of the helpdesk port: the API is on `/v1/` and `/v1`. The MCP endpoint is `/mcp`. The MCP metadata is at `/.well-known/oauth-protected-resource/mcp`. The UI is on `/` and on all other paths. Other paths under `/.well-known/` give 404.
- A TLS reverse proxy must forward all paths of the `HELPDESK_PUBLIC_BASE_URL` origin to the helpdesk. If it forwards only `/v1/` and `/mcp`, the UI and `/auth/callback` do not work.
- The smoke test examines that the helpdesk serves the UI (checks UI1 to UI3), that identity gives the CORS header to the origin of the helpdesk (UI4), that identity accepts the authorization request of the UI with 7 helpdesk scopes, with `helpdesk:sla_policy:write` and `helpdesk:team:write` (UI5), and that the API and the well-known paths keep their behavior (UI6 to UI8). It does not run a browser. The browser tests of the helpdesk repository run the login.

### Web form in the helpdesk

The helpdesk image has a public web form. A person with no account sends a request, and the helpdesk makes a ticket with the channel `web`. The web form is off in `compose.yaml`. The override file `compose.webform.yaml` turns it on.

1. Make the challenge key. It must have 32 bytes or more. The helpdesk reads it with the user `65532`:

   ```sh
   openssl rand -base64 48 > secrets/helpdesk-webform-key
   sudo chown 65532:65532 secrets/helpdesk-webform-key
   chmod 0400 secrets/helpdesk-webform-key
   ```

   On Docker Desktop, use the mode `0444` for the file and the mode `0700` for the folder `secrets`.
2. Set `HELPDESK_WEBFORM_KEY_FILE=./secrets/helpdesk-webform-key` in `.env`. The key is a Compose secret `helpdesk_webform_key`. It is never an environment variable value, because `docker inspect` shows a value. All helpdesk instances must use the same key.
3. Start the helpdesk with the override file: `docker compose -f compose.yaml -f compose.webform.yaml up -d`. Use the same two `-f` options for each later `docker compose` command that changes the helpdesk. If you start with `compose.yaml` alone, the helpdesk starts again with the web form off.

The override file sets `HELPDESK_WEBFORM__ENABLED` to `true` and `HELPDESK_WEBFORM__CHALLENGE_KEY_FILE` to `/run/secrets/helpdesk_webform_key`. It maps 7 optional variables of `.env`. The names that the image reads are in the table of [Names](configuration.md#names). Each variable is empty by default, so the default of the image applies:

| Variable of `.env` | Default | Range |
| ------------------ | ------- | ----- |
| `HELPDESK_WEBFORM_ALLOWED_ORIGINS` | empty | A comma list of origins |
| `HELPDESK_WEBFORM_CHALLENGE_MAX_NUMBER` | `100000` | `1000` to `10000000` |
| `HELPDESK_WEBFORM_CHALLENGE_TTL` | `10m` | `1m` to `1h` |
| `HELPDESK_WEBFORM_CHALLENGE_IP_LIMIT_PER_MINUTE` | `30` | `1` to `10000` |
| `HELPDESK_WEBFORM_SUBMIT_IP_LIMIT_PER_HOUR` | `10` | `1` to `10000` |
| `HELPDESK_WEBFORM_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `5` | `1` to `1000` |
| `HELPDESK_WEBFORM_MAX_NEW_TICKETS_PER_HOUR` | `200` | `1` to `100000` |

- `HELPDESK_WEBFORM_ORG_NAME` is the organization name that the page `/support` shows above the title. It has 1 to 100 characters and no control character. It is in `compose.yaml`, not in the override file. If it is empty, the page shows the value of `HELPDESK_EMAIL_FROM_NAME`, and the default of that value is "Support". Set it to your organization name.
- The hosted form is at `<HELPDESK_PUBLIC_BASE_URL>/support`. The 2 public operations are `POST /v1/public/web-form/challenges` and `POST /v1/public/web-form/submissions`. They need no token. With the web form off, they give 404.
- The page `/support` needs a secure context, because it uses `crypto.subtle`. `HELPDESK_PUBLIC_BASE_URL` must start with `https://`, or it must be a loopback address for a local install. On plain HTTP to another host, the page shows the text of 503.
- The TLS reverse proxy must set `X-Forwarded-For`. Set `HELPDESK_TRUSTED_PROXIES` to the addresses of the proxies. Without it, all visitors share the IP limits of the proxy address, and the global limit still applies.
- `HELPDESK_WEBFORM_ALLOWED_ORIGINS` is only for a form on another website. The hosted page is on the same origin and needs no CORS.
- The address of a request is not verified. A person can type any address. An agent must check a web request before a reply. The helpdesk sends no email after a request.
- To stop abuse, lower the limits, or start the helpdesk with `compose.yaml` alone. The 2 operations then give 404.
- The checks 17 and 18 of `scripts/check-compose.sh` examine the variables, the override file, and the base file. The smoke test starts the helpdesk with the override file (checks 026-S1 to 026-S4). It sets `HELPDESK_WEBFORM_CHALLENGE_MAX_NUMBER=1000` in `tests/smoke.env`, so the solve of the challenge in the shell is short.
