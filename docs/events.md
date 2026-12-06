# Events

This page tells how to run the events service and how to set the event stream ACL. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Events service](#events-service)
  - [Webhook endpoints](#webhook-endpoints)
- [Event stream ACL](#event-stream-acl)

## Events service

The service `events` is the events service of the platform. It uses the image `ghcr.io/techorionai/constellation-events:0.3.2`, the database `events`, and the Valkey user `events`. It has no published port. Only services on the network `services` call it. Its admin port `9090` is not published.

- The events service is the first service client in Compose. It gets tokens from identity with a client key (see ["Service clients"](clients.md#service-clients)). It reads the private key as the Compose secret `events_client_key` from the file `EVENTS_CLIENT_KEY_FILE`.
- It starts after identity is healthy. It is ready only after it publishes its manifest to identity with a client credentials token. If `readyz` does not give 200, examine `EVENTS_CLIENT_KEY_ID` and the clients file first.
- The events service has no role. The implicit role `identity:service` lets it publish its manifest.
- Compose sets the three `ALLOW_INSECURE_HTTP` options of the service to `true`, because the internal network has no TLS. The audience `events` is set in the code of the service.
- The Grafana alert rule for the consumer lag and the dashboards are out of scope. The service sends the lag metric.
- The image `0.3.0` adds outgoing webhooks. See ["Webhook endpoints"](#webhook-endpoints).
- The pool `EVENTS_DATABASE__MAX_CONNS` is 18: the image default 10 and 8 for the delivery workers (`EVENTS_WEBHOOKS__WORKERS`, default 8). The image needs 4 or more. The value is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change.

### Webhook endpoints

An admin makes webhook endpoints with the API of the events service. The service sends a signed request to the URL of an endpoint for each matching event. The role `events:webhook_admin` gives the permissions to manage endpoints and to read the delivery log. Give the role only to a trusted admin client with `scripts/new-service-client.sh <name> events:webhook_admin`. The read operations return the URL of each receiver, and the URL can hold a token.

The service stores the signing secret of each endpoint, wrapped with a master key. Set `EVENTS_SECRETS_MASTER_KEY_FILE` and `EVENTS_SECRETS_MASTER_KEY_ID` in `.env`. The key is the Compose secret `events_secrets_master_key`. The service does not start without it. Make the key and set the mode like the master key of the email service (see ["Master key and SMTP password"](email.md#master-key-and-smtp-password)):

```sh
openssl rand -base64 32 > secrets/events-master-key
sudo chown 65532:65532 secrets/events-master-key && chmod 0400 secrets/events-master-key
```

On Docker Desktop, use `chmod 0444` on the file and keep the mode `0700` on the folder `secrets/`. Keep a copy of the file in a safe place. A lost key makes all signing secrets unreadable. Never put the key in `.env` or in the repository. Do not change the key or the key ID without the steps in ["Rotate the events master key"](#rotate-the-events-master-key) below. The service never writes a signing secret or the key in a log. The response of a create shows the secret one time, so keep it in the receiver at once.

#### Rotate the events master key

The events service opens old records with the old master keys while you rotate. Give the old keys as a Compose secret file. Do not put an old key in `.env` or in a plain variable such as `EVENTS_SECRETS__PREVIOUS_KEYS`, because `docker inspect` and `docker compose config` show a plain variable. The override file `compose.events-rotation.yaml` sets `EVENTS_SECRETS__PREVIOUS_KEYS_FILE` to the secret `events_secrets_previous_keys`. Events `v0.3.0` supports this variable.

1. Make a new key file and a new key ID, for example `k2`: `openssl rand -base64 32 > secrets/events-master-key-2`. Set the file owner and mode as for the first key file.
2. Make the file `secrets/events-previous-keys` with one line `<old key ID>:<old key base64>`, for example `events-1:<base64 of the old key>`. Set the same owner and mode.
3. In `.env`, set `EVENTS_SECRETS_MASTER_KEY_FILE=./secrets/events-master-key-2`, `EVENTS_SECRETS_MASTER_KEY_ID=k2`, and `EVENTS_SECRETS_PREVIOUS_KEYS_FILE=./secrets/events-previous-keys`.
4. Start with the override file: `docker compose -f compose.yaml -f compose.events-rotation.yaml up -d events`. The service opens old records with the old key and writes new records with the new key.
5. Run `docker compose -f compose.yaml -f compose.events-rotation.yaml exec events /events rewrap-secrets`. Run it again if `conflicts` is more than 0. Do not go on until `failed` is 0.
6. Remove `EVENTS_SECRETS_PREVIOUS_KEYS_FILE` from `.env`. Start again with `docker compose up -d events`, with no override file. Delete the file `secrets/events-previous-keys` and keep a copy of the new key in a safe place.

The other webhook settings stay at the defaults of the image: `EVENTS_WEBHOOKS__MAX_ENDPOINTS`, `SECRET_GRACE`, `WORKERS`, `ATTEMPT_TIMEOUT`, the retry intervals, `MAX_AGE`, and `DISABLE_AFTER`. See [`docs/configuration.md`](https://github.com/techorionai/constellation-events/blob/v0.3.2/docs/configuration.md) and [`docs/webhooks.md`](https://github.com/techorionai/constellation-events/blob/v0.3.2/docs/webhooks.md) of `constellation-events` at the tag `v0.3.2`.

#### Webhook address policy

The service checks the address of each connection after the DNS resolution. The rules have 3 groups.

- Group 1 is always refused. It has the metadata addresses, multicast, reserved, and special ranges. **No setting allows a metadata address.**
- Group 2 is the private ranges (for example `10.0.0.0/8`, `172.16.0.0/12`, and `192.168.0.0/16`). It is refused by default. `EVENTS_WEBHOOKS_ALLOW_PRIVATE_TARGETS=true` allows it. An address in `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS` is also allowed.
- Group 3 is loopback and link-local. It is refused unless the address is in `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS`.

The defaults are `false`, `false`, and empty. A URL needs `https` unless `EVENTS_WEBHOOKS_ALLOW_INSECURE_HTTP=true`. Use `EVENTS_WEBHOOKS_ALLOW_PRIVATE_TARGETS=true` for a local install only. With it, an admin with the scope `events:webhook_endpoint:write` can make the events service send requests to all services and stores on the network `services`. If a receiver is on a private address, a narrow `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS` (for example the one `/32` of the receiver) is the safer setting. The service writes one `warn` log record at start when one of the 3 settings is not the default.

The network `services` has external access, so the events service can send to a receiver on the internet. Use a firewall rule on the host if you must limit the destinations.

## Event stream ACL

`provision-valkey` gives each Valkey user the selectors for the event streams. The rule is per service. The text is the same as `streams/valkey.ACLSelectors` of [`constellation-platform-go` `v0.17.0`](https://github.com/techorionai/constellation-platform-go/tree/v0.17.0). The order is producer, consumer, reader.

- Producer: `(~events.stream:<svc> +xadd +xtrim)`. Each service gets it. It lets a service write and trim only its own stream.
- Consumer: `(~events.stream:<app> +xreadgroup +xack +xautoclaim +xpending +xinfo|groups +xinfo|stream +xinfo|consumers +xgroup|create +xgroup|createconsumer +xgroup|delconsumer +xrange)`. A service gets it only for the streams that it consumes. The setting `EVENT_STREAM_CONSUMERS` gives them. The default is `events:*,pager:events,helpdesk:email`. The events service consumes all event streams. The pager consumes the stream of the events service (`events.stream:events`). The helpdesk consumes the stream of the email service (`events.stream:email`) with the group `helpdesk`, for inbound email.
- Reader: `(%R~events.stream:<app> +xrange +xinfo|stream)`. The key access is read only. The setting `EVENT_STREAM_READERS` gives them. The default is `helpdesk:identity,email:identity,pager:identity`. The revocation listener of the helpdesk, the email service, and the pager reads `events.stream:identity` with `XINFO STREAM` and `XRANGE` only. It uses no consumer group.

A selector has all the key patterns of its kind, sorted, with no duplicates. The pattern `events.stream:*` replaces the other consumer patterns. A reader app that a consumer pattern covers is not in the reader selector. A selector with no pattern is not in the rule.

The 2 settings have items of the form `<svc>:<app>`. A comma separates the items. Each name must match the name rule of a service. The app `*` is valid for a consumer only. An unset or empty value gives the default. The script skips each default item whose service is not in `CONSTELLATION_SERVICES`, so a partial install works. For a value that you set, each service must be in `CONSTELLATION_SERVICES`. If not, `provision-valkey` stops with an error that names the variable. A custom consumer of event streams needs an item in `EVENT_STREAM_CONSUMERS`. Keep `events:*`, `pager:events`, and `helpdesk:email` in the value of `EVENT_STREAM_CONSUMERS`, and keep `pager:identity` in the value of `EVENT_STREAM_READERS`, because a value that you set replaces the default. Without the pager items, the pager does not consume events and does not read the revocation events. Without `helpdesk:email`, the helpdesk gets `NOPERM` on its consumer group, and it does not read inbound email. `XINFO STREAM` also permits the `FULL` form. It shows group names, consumer names, and pending entry IDs. The ACL cannot limit this argument.

The stream key prefix is `events.stream:`. It has a dot. A service name cannot have a dot, so the pattern `<svc>:*` of the root rule never matches a stream key.

Limit: the ACL cannot limit the group name, because it is an argument and not a key. A service that has consumer group commands on a stream can touch each group on that stream. It can acknowledge or claim the messages of the group of another service, and delete a consumer of another group. Thus only the services that consume a stream get these commands on it. With the default settings, only the events service, the pager, and the helpdesk have them. The pager has them on the stream of the events service only. The helpdesk has them on the stream of the email service only. No service can write or trim the stream of another app, and no service can delete a stream.

An existing install gets the selectors after `docker compose run --rm provision-valkey`.
