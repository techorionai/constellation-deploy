# Audit

This page tells how to run the audit service, the audit stream retention, and the audit stream ACL. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Audit service](#audit-service)
- [Audit stream retention](#audit-stream-retention)
- [Audit stream ACL](#audit-stream-acl)

## Audit service

The service `audit` is the audit service of the platform. It uses the image `ghcr.io/techorionai/constellation-audit:0.2.2`, the database `audit`, and the Valkey user `audit`. It has no published port. Only services on the network `services` call it. Its API port `8080` and its admin port `9090` are not published.

- It is a service client with no role. It reads the private key as the Compose secret `audit_client_key` from the file `AUDIT_CLIENT_KEY_FILE`. It is ready only after it publishes its manifest to identity. If `readyz` does not give 200, examine `AUDIT_CLIENT_KEY_ID` and the clients file first.
- The manifest of the audit service has the role `reader`. Identity makes the role `audit:reader`, which gives the permission `audit:log:read`. Give this role to the person or the service that searches and exports audit entries.
- Pool rule: the service needs `AUDIT_DATABASE__MAX_CONNS` of at least `4 + 2 x AUDIT_EXPORT__CONCURRENCY`. The default concurrency is 2, so the minimum is 8. `compose.yaml` sets `AUDIT_DATABASE__MAX_CONNS` to 8. If you set a higher `AUDIT_EXPORT__CONCURRENCY`, also set a higher `AUDIT_DATABASE__MAX_CONNS`. Else the service stops with a configuration error. The value must stay lower than `SERVICE_DB_CONNECTION_LIMIT`.
- `AUDIT_HTTP__TRUSTED_PROXIES` stays empty in `compose.yaml`, because the service has no proxy. If a caller that is not a proxy could send forwarded headers, the caller could write a false IP address into its own export entry. If you add a reverse proxy in front of the audit service, set `AUDIT_HTTP__TRUSTED_PROXIES` to the CIDR of the proxy.
- The images of identity `0.9.1` and events `0.2.1` write audit entries to the Valkey streams `audit.stream:identity` and `audit.stream:events`. See ["Audit stream retention"](#audit-stream-retention).

## Audit stream retention

Identity, events, the helpdesk, the email service, and the pager trim their audit stream by age. `compose.yaml` sets `IDENTITY_RETENTION__AUDIT_STREAM__PERIOD`, `EVENTS_RETENTION__AUDIT_STREAM__PERIOD`, `HELPDESK_RETENTION__AUDIT_STREAM__PERIOD`, `EMAIL_RETENTION__AUDIT_STREAM__PERIOD`, and `PAGER_RETENTION__AUDIT_STREAM__PERIOD` to `AUDIT_STREAM_RETENTION`. The default is `24h`. The image default is `168h`.

- The trim also deletes entries that the audit service did not read. If the audit service stops for longer than the period, the platform loses audit entries without a sign. Set `AUDIT_STREAM_RETENTION` to a value that is longer than the longest stop of the audit service. After a stop, examine the audit service and make it read the streams before the period ends.
- A short period keeps the streams small. Identity writes a `denied` audit entry for each failed request to `/oauth/token`. An unauthenticated caller can make these entries. Identity `0.9.0` and later limit them with four buckets. A request of an unauthenticated caller goes through `token_denied` (30 in 1 minute for each IP), `token_denied_daily` (1000 in 24 hours for each IP), and `token_denied_global` (100000 in 24 hours). A request of a client that authenticated goes through `token_denied` and `token_denied_client` (600 in 1 hour for each client ID). The counter `identity.audit.denied_dropped` counts the dropped entries, with the `reason` values `rate_limit_token_denied`, `rate_limit_token_denied_daily`, `rate_limit_token_denied_global`, `rate_limit_token_denied_client`, `rate_limit_admin_denied`, `rate_limit_admin_denied_daily`, and `fallback_limit`. Watch it in Grafana. An attacker can use up the global bucket and stop the denied token entries of unauthenticated callers for 24 hours. The denied token entries of authenticated clients still pass. Behind a proxy without `IDENTITY_TRUSTED_PROXIES`, all clients share one `token_denied` bucket. See ["Valkey"](operations.md#valkey) for the sizing rules.
- The outbox tables of identity and events keep their image default of `168h`. A row that is not published stays.

## Audit stream ACL

The text of the selectors is from [`constellation-platform-go` `v0.9.0`](https://github.com/techorionai/constellation-platform-go/tree/v0.9.0) and decision D12 of [`constellation-platform-go#29`](https://github.com/techorionai/constellation-platform-go/issues/29). The trusted set `audit.apps` lists the audit apps. Only `provision-valkey` writes it, as the admin user. It registers each name of `CONSTELLATION_SERVICES` and deletes the other names. A producer cannot write `audit.apps`. The reader lists it with `SSCAN` and has no write command. No selector has `+srem`.

`provision-valkey` gives each Valkey user one selector to write audit entries. `(~audit.stream:<svc> +xadd +xtrim)` lets a service write and trim only its own audit stream. It is the same as `AuditProducerSelectors(app)`. No selector gives access to the old set `audit.streams`.

Only the user that `AUDIT_STREAM_READER` names also gets two reader selectors. The default is `audit`.

- `(~audit.stream:* +xreadgroup +xack +xautoclaim +xpending +xinfo|groups +xinfo|stream +xinfo|consumers +xgroup|create +xgroup|createconsumer +xgroup|delconsumer +xrange)` lets the reader read and acknowledge entries on each audit stream.
- `(~audit.apps +sscan)` lets the reader list the trusted set with `SSCAN`. The ACL does not allow `SMEMBERS`.

`AUDIT_STREAM_READER` must be in `CONSTELLATION_SERVICES` and must follow the name rule. `provision/valkey.sh` checks this before it changes anything. A service that is not the reader cannot read an audit stream or list the set.

Limits: a producer cannot add a name to `audit.apps`. No producer can write `audit.streams`, so a producer cannot use Valkey memory through that set. An older set `audit.streams` can stay in Valkey after the upgrade to `v0.6.0`. See ["Upgrade from v0.5.0 to v0.6.0"](upgrades.md#upgrade-from-v050-to-v060) for the optional delete. The ACL cannot isolate consumer groups on the audit streams, as on the event streams.

An existing install gets the selectors after `docker compose run --rm provision-valkey`.
