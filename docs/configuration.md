# Configuration, ports, and networks

This page tells how to configure the Compose base, and gives its ports, networks, and telemetry. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Configuration](#configuration)
- [Names](#names)
- [Ports](#ports)
- [Networks](#networks)
- [Telemetry](#telemetry)

## Configuration

All settings are in `.env`. Compose reads `.env` in the project folder. The variable `CONSTELLATION_ENV_FILE` gives the same path to the two provisioning services. Keep it as `.env`.

| Variable | Default | Use |
| -------- | ------- | --- |
| `CONSTELLATION_SERVICES` | empty | Names of the platform services. Comma-separated. |
| `VALKEY_SCRIPTING_SERVICES` | empty | Names of the services that can run `EVAL` and `EVALSHA` on their own Valkey keys. Each name must be in `CONSTELLATION_SERVICES`. The email service needs it. See ["Email service"](email.md#email-service). |
| `EVENT_STREAM_CONSUMERS` | `events:*,pager:events,helpdesk:email` | The services that consume event streams. Each item is `<svc>:<app>`. A comma separates the items. `<app>` can be `*`. See ["Event stream ACL"](events.md#event-stream-acl). |
| `EVENT_STREAM_READERS` | `helpdesk:identity,email:identity,pager:identity` | The services that read an event stream with `XRANGE` and `XINFO STREAM` only. Each item is `<svc>:<app>`. See ["Event stream ACL"](events.md#event-stream-acl). |
| `POSTGRES_USER`, `POSTGRES_PASSWORD` | `postgres`, none | PostgreSQL admin. |
| `POSTGRES_MAX_CONNECTIONS` | `350` | `max_connections` of PostgreSQL. |
| `VALKEY_ADMIN_PASSWORD` | none | Password of the Valkey `default` (admin) user. |
| `VALKEY_MAXMEMORY` | `256mb` | Memory limit of Valkey. See ["Valkey"](operations.md#valkey) for the sizing rules. |
| `AUDIT_STREAM_RETENTION` | `24h` | Age limit of the audit streams of identity, events, the helpdesk, the email service, and the pager. See ["Audit stream retention"](audit.md#audit-stream-retention). |
| `GRAFANA_ADMIN_USER`, `GRAFANA_ADMIN_PASSWORD` | `admin`, none | Grafana admin. |
| `GRAFANA_SECRET_KEY` | none | Key that Grafana uses to encrypt the secrets in its database. A change later makes the stored data source secrets unreadable. |
| `SERVICE_DB_CONNECTION_LIMIT` | `50` | Maximum number of connections for each service role in PostgreSQL. Keep the number of services times this value lower than `POSTGRES_MAX_CONNECTIONS`. |
| `GRAFANA_BIND`, `GRAFANA_PORT` | `127.0.0.1`, `3000` | Host IP and host port of Grafana. |
| `IDENTITY_DB_PASSWORD`, `IDENTITY_DB_PASSWORD_URLENCODED`, `IDENTITY_VALKEY_PASSWORD` | none | Database and Valkey passwords of identity. The second value is the URL-encoded form of the first. |
| `IDENTITY_ISSUER` | none | Public URL of identity, as browsers use it. It must agree with `IDENTITY_BIND` and `IDENTITY_PORT`. |
| `IDENTITY_MASTER_KEY_FILE` | none | Path of the master key file on the host. |
| `IDENTITY_MASTER_KEY_ID` | none | ID of the master key. It is not a secret. |
| `IDENTITY_CLIENTS_PATH` | `./secrets/identity-clients.yaml` | Path of the identity clients file on the host (see ["Service clients"](clients.md#service-clients)). |
| `EVENTS_DB_PASSWORD`, `EVENTS_DB_PASSWORD_URLENCODED`, `EVENTS_VALKEY_PASSWORD` | none | Database and Valkey passwords of the events service. The second value is the URL-encoded form of the first. |
| `EVENTS_CLIENT_KEY_FILE` | none | Path of the client key file of the events service on the host. |
| `EVENTS_CLIENT_KEY_ID` | none | ID of the client key. It is not a secret. |
| `EVENTS_SECRETS_MASTER_KEY_FILE`, `EVENTS_SECRETS_MASTER_KEY_ID` | none | Path of the master key file of the events service on the host, and the ID of the key. The ID is not a secret. See ["Webhook endpoints"](events.md#webhook-endpoints). |
| `EVENTS_WEBHOOKS_ALLOW_PRIVATE_TARGETS` | `false` | Lets a webhook endpoint point to a private address. For a local install only. See ["Webhook address policy"](events.md#webhook-address-policy). |
| `EVENTS_WEBHOOKS_ALLOW_INSECURE_HTTP` | `false` | Lets a webhook endpoint have an `http` URL. For a local install and tests only. |
| `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS` | empty | CIDR list of private prefixes that endpoints can reach. See ["Webhook address policy"](events.md#webhook-address-policy). |
| `AUDIT_DB_PASSWORD`, `AUDIT_DB_PASSWORD_URLENCODED`, `AUDIT_VALKEY_PASSWORD` | none | Database and Valkey passwords of the audit service. The second value is the URL-encoded form of the first. |
| `AUDIT_CLIENT_KEY_FILE` | none | Path of the client key file of the audit service on the host. |
| `AUDIT_CLIENT_KEY_ID` | none | ID of the client key. It is not a secret. |
| `HELPDESK_DB_PASSWORD`, `HELPDESK_DB_PASSWORD_URLENCODED`, `HELPDESK_VALKEY_PASSWORD` | none | Database and Valkey passwords of the helpdesk. The second value is the URL-encoded form of the first. |
| `HELPDESK_CLIENT_KEY_FILE`, `HELPDESK_CLIENT_KEY_ID` | none | Path of the client key file of the helpdesk on the host, and the ID of the key. The ID is not a secret. |
| `HELPDESK_BIND`, `HELPDESK_PORT` | `127.0.0.1`, `8081` | Host IP and host port of the helpdesk. Keep the bind on loopback unless a TLS reverse proxy runs on the same host. |
| `HELPDESK_EMAIL_FROM`, `HELPDESK_EMAIL_FROM_NAME` | `support@example.com`, `Support` | The sender address and the display name of the helpdesk replies. An email admin must make a sender rule for the address. See ["Email replies"](helpdesk.md#email-replies). |
| `HELPDESK_WEBFORM_ORG_NAME` | empty | The organization name that the web form page shows above the title. An empty value gives the value of `HELPDESK_EMAIL_FROM_NAME`. The range is 1 to 100 characters. See ["Web form in the helpdesk"](helpdesk.md#web-form-in-the-helpdesk). |
| `HELPDESK_INBOUND_ADDRESSES` | empty | The support addresses for inbound email, a comma list. An empty value turns the inbound path off. See ["Inbound email in the helpdesk"](helpdesk.md#inbound-email-in-the-helpdesk). |
| `HELPDESK_INBOUND_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR`, `HELPDESK_INBOUND_MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR` | empty | Limits of new tickets from inbound email. An empty value gives the image default (20 and 200). The ranges are 1 to 1000 and 1 to 100000. |
| `HELPDESK_TRUSTED_PROXIES` | empty | CIDR list of the reverse proxies in front of the helpdesk. Set it when you use a proxy (see ["Helpdesk service"](helpdesk.md#helpdesk-service)). |
| `EMAIL_DB_PASSWORD`, `EMAIL_DB_PASSWORD_URLENCODED`, `EMAIL_VALKEY_PASSWORD` | none | Database and Valkey passwords of the email service. The second value is the URL-encoded form of the first. |
| `EMAIL_CLIENT_KEY_FILE`, `EMAIL_CLIENT_KEY_ID` | none | Path of the client key file of the email service on the host, and the ID of the key. The ID is not a secret. |
| `EMAIL_SECRETS_MASTER_KEY_FILE`, `EMAIL_SECRETS_MASTER_KEY_ID` | none | Path of the master key file of the email service on the host, and the ID of the key. The ID is not a secret. |
| `PAGER_DB_PASSWORD`, `PAGER_DB_PASSWORD_URLENCODED`, `PAGER_VALKEY_PASSWORD` | none | Database and Valkey passwords of the pager. The second value is the URL-encoded form of the first. |
| `PAGER_CLIENT_KEY_FILE`, `PAGER_CLIENT_KEY_ID` | none | Path of the client key file of the pager on the host, and the ID of the key. The ID is not a secret. |
| `PAGER_SECRETS_MASTER_KEY_FILE`, `PAGER_SECRETS_MASTER_KEY_ID` | none | Path of the master key file of the pager on the host, and the ID of the key. The ID is not a secret. See ["Master key and channels"](pager.md#master-key-and-channels). |
| `IDENTITY_EMAIL_FROM`, `IDENTITY_EMAIL_FROM_NAME` | `no-reply@example.com`, `Constellation` | The sender address and the display name of the invite emails. An email admin must make a sender rule of the app `identity` for the address. See ["Add users and agents"](identity.md#add-users-and-agents). |
| `PAGER_EMAIL_FROM` | `pager@example.com` | The sender address of the pager emails. An email admin must make a sender rule for it. See ["Email channels"](pager.md#email-channels). |
| `PAGER_WEBHOOKS_ALLOW_PRIVATE_TARGETS`, `PAGER_WEBHOOKS_ALLOW_INSECURE_HTTP` | `false`, `false` | Let a webhook channel point to a private address or to an `http` URL. For a local install and for tests only. See ["Webhook channels"](pager.md#webhook-channels). |
| `PAGER_WEBHOOKS_ALLOWED_CIDRS`, `PAGER_WEBHOOKS_TIMEOUT` | empty, `10s` | CIDR list of private prefixes that channels can reach, and the time limit of one send to a webhook. Do not put the Compose subnets in the list. See ["Webhook channels"](pager.md#webhook-channels). |
| `PAGER_GRAFANA_TOKEN_FILE` | none | Path of the file with the intake token of Grafana on the host. See ["Pager service"](pager.md#pager-service). |
| `EMAIL_PROVIDER` | `smtp` | The provider of the email service: `smtp` or `ses`. See ["Select the email provider"](email.md#select-the-email-provider). |
| `EMAIL_SMTP_HOST`, `EMAIL_SMTP_PORT`, `EMAIL_SMTP_TLS` | empty, `587`, `starttls` | Host, port, and TLS mode of the SMTP server. The TLS mode is `starttls`, `implicit`, or `none`. Only the provider `smtp` uses them. The host is necessary for this provider. |
| `EMAIL_SES_REGION`, `EMAIL_SES_SNS_TOPIC_ARNS`, `EMAIL_SES_CONFIGURATION_SET` | empty | The SES region, the SNS topic ARNs (1 to 10), and the optional configuration set. Only the provider `ses` uses them. The region and the topic ARNs are necessary for this provider. |
| `EMAIL_SES_MAX_MESSAGE_BYTES`, `EMAIL_SES_SNS_MAX_AGE`, `EMAIL_PROVIDER_NOTIFICATIONS_RETENTION` | empty | The size limit of a message (image default 10 MiB), the age limit of a notification (image default `1h`), and the retention of the stored notifications (image default `72h`, more than the age limit). |
| `EMAIL_SES_ACCESS_KEY_ID` | empty | The ID of a static AWS key. An empty value gives the default AWS credential chain. See ["SES provider"](email.md#ses-provider). |
| `EMAIL_BIND`, `EMAIL_PORT` | `127.0.0.1`, `8082` | Host IP and host port of the email service for the SES notification endpoint. Only the override file `compose.ses.yaml` publishes them (see ["SES provider"](email.md#ses-provider)). Keep `EMAIL_BIND` on `127.0.0.1`. A TLS reverse proxy on the same host connects to `127.0.0.1`. |
| `EMAIL_TRUSTED_PROXIES` | empty | CIDR list of the reverse proxies in front of the email service. |
| `EMAIL_SMTP_ALLOW_INSECURE` | `false` | The value `true` allows `EMAIL_SMTP_TLS=none`. Use it only for Mailpit. |
| `EMAIL_SMTP_USERNAME` | empty | User name for the SMTP server. An empty value sends with no auth. |
| `EMAIL_SMTP_HELO_NAME`, `EMAIL_SMTP_TIMEOUT` | empty, `30s` | HELO name and time limit of the SMTP adapter. An empty HELO name gives the image default. |
| `MAILPIT_BIND`, `MAILPIT_PORT` | `127.0.0.1`, `8025` | Host IP and host port of the Mailpit UI and API. Mailpit starts only with the profile `mailpit`. |
| `HELPDESK_PUBLIC_BASE_URL` | none | Public URL of the helpdesk, for example `http://localhost:8081`. It has no path and no `/` at the end. A host other than `localhost` needs `https://`. The MCP resource URL and the link templates use it. |
| `HELPDESK_MCP_ALLOWED_ORIGINS` | empty | Origins that the MCP endpoint accepts, with a comma between them. Server clients send no `Origin` header, so the empty value is correct for them. |
| `AUDIT_STREAM_READER` | `audit` | The one service user that reads the audit streams (see ["Audit stream ACL"](audit.md#audit-stream-acl)). It must be in `CONSTELLATION_SERVICES`. |
| `IDENTITY_BIND`, `IDENTITY_PORT` | `127.0.0.1`, `8080` | Host IP and host port of identity. Keep the bind on loopback unless a TLS reverse proxy runs on the same host. |
| `IDENTITY_VALKEY_CALL_TIMEOUT` | `5s` | The time limit of one Valkey call of identity. From `500ms` to `8s`. A value out of this range stops the start of identity with the error `IDENTITY_VALKEY_CALL_TIMEOUT must be from 500ms to 8s`. A longer limit stops the 503 at `/oauth/authorize` on a slow disk. A value above `4s`, and so the default, lets `POST /login` wait up to the write limit of 30 seconds during a Valkey stall. Set the read timeout of your reverse proxy above 30 seconds, and limit the concurrent connections to identity. See ["Troubleshooting: identity gives 503"](operations.md#troubleshooting-identity-gives-503-with-identityrate_limitunavailable) and the [security docs of identity](https://github.com/techorionai/constellation-identity/blob/v0.15.0/docs/security.md#troubleshooting-503-with-identityrate_limitunavailable). |
| `IDENTITY_TRUSTED_PROXIES` | empty | CIDR list of the reverse proxies in front of identity. Set it when you use a proxy (see ["Identity"](identity.md#identity)). |
| `IDENTITY_GOOGLE_CLIENT_ID` | empty (off) | Client ID of the Google OAuth client. Setting it turns on the login with Google. Store the client secret first (see ["Upstream login"](identity.md#upstream-login)). |
| `IDENTITY_GOOGLE_ALLOWED_DOMAINS` | empty (all accounts) | Comma list of Google hosted domains that can log in. |
| `IDENTITY_MICROSOFT_CLIENT_ID` | empty (off) | Application (client) ID of the Microsoft app registration. Setting it turns on the login with Microsoft work accounts. Store the client secret first. |
| `IDENTITY_MICROSOFT_TENANT` | `organizations` | A tenant GUID (recommended) or `organizations`. The values `common` and `consumers` stop the start. |
| `IDENTITY_WEBAUTHN_RP_NAME` | `Constellation` | The name that the browser shows when a user registers a passkey. |
| `PROMETHEUS_RETENTION` | `15d` | Retention of metrics. |
| `LOKI_RETENTION` | `168h` | Retention of logs. |
| `TEMPO_RETENTION` | `72h` | Retention of traces. |

Each image has an exact version tag in `compose.yaml`. No image uses `latest`.

Each container has `no-new-privileges` and `cap_drop: [ALL]`. `postgres` and `valkey` add only the capabilities that their image entrypoints need to change the owner of the data folder and to start the server as a non-root user. No container has a resource limit. Set one for your host if you need it.

Grafana does not send requests to third parties. The news feed, Gravatar, the plugin admin page, and the feedback links are off.

## Names

The deploy docs use the name of the variable in `.env`. A service reads a different name for some variables. `compose.yaml` and the override files `compose.*.yaml` map the `.env` name to the name in the service. The table gives each mapped variable. Set the `.env` name. Do not set the name in the service in `.env`.

A variable can be a part of a longer value. For a `_URLENCODED` password, the row gives the key of the database URL. The password is the password part of that URL. Each service docs page names the variables of its service with the `.env` name. The service docs of other repositories use the name in the service.

`IDENTITY_CLIENTS_PATH` and `IDENTITY_CLIENTS_FILE` are two different variables. `IDENTITY_CLIENTS_PATH` is the path of the clients file on the host. It is a `.env` variable. `IDENTITY_CLIENTS_FILE` is the fixed path `/etc/identity/clients.yaml` in the container. `compose.yaml` sets it. Do not set it in `.env`.

| `.env` name | Name in the service | Service |
| ----------- | ------------------- | ------- |
| `AUDIT_CLIENT_KEY_ID` | `AUDIT_CLIENT__KEY_ID` | `audit` |
| `AUDIT_DB_PASSWORD_URLENCODED` | `AUDIT_DATABASE__URL` (password part) | `audit` |
| `AUDIT_VALKEY_PASSWORD` | `AUDIT_VALKEY__PASSWORD` | `audit` |
| `IDENTITY_ISSUER` | `AUDIT_AUTH__ISSUER` | `audit` |
| `IDENTITY_ISSUER` | `AUDIT_CLIENT__ISSUER` | `audit` |
| `POSTGRES_PASSWORD` | `BACKUP_DB_PASSWORD` | `backup-restore` |
| `POSTGRES_USER` | `BACKUP_DB_USER` | `backup-restore` |
| `AUDIT_STREAM_RETENTION` | `EMAIL_RETENTION__AUDIT_STREAM__PERIOD` | `email` |
| `EMAIL_CLIENT_KEY_ID` | `EMAIL_CLIENT__KEY_ID` | `email` |
| `EMAIL_DB_PASSWORD_URLENCODED` | `EMAIL_DATABASE__URL` (password part) | `email` |
| `EMAIL_INBOUND_ENABLED` | `EMAIL_INBOUND__ENABLED` | `email` |
| `EMAIL_INBOUND_MAX_MESSAGE_BYTES` | `EMAIL_INBOUND__MAX_MESSAGE_BYTES` | `email` |
| `EMAIL_INBOUND_MESSAGES_RETENTION` | `EMAIL_RETENTION__INBOUND_MESSAGES__PERIOD` | `email` |
| `EMAIL_PROVIDER_NOTIFICATIONS_RETENTION` | `EMAIL_RETENTION__PROVIDER_NOTIFICATIONS__PERIOD` | `email` |
| `EMAIL_SECRETS_MASTER_KEY_ID` | `EMAIL_SECRETS__MASTER_KEY_ID` | `email` |
| `EMAIL_SES_ACCESS_KEY_ID` | `EMAIL_SES__ACCESS_KEY_ID` | `email` |
| `EMAIL_SES_CONFIGURATION_SET` | `EMAIL_SES__CONFIGURATION_SET` | `email` |
| `EMAIL_SES_INBOUND_S3_BUCKET` | `EMAIL_SES__INBOUND__S3_BUCKET` | `email` |
| `EMAIL_SES_INBOUND_S3_PREFIX` | `EMAIL_SES__INBOUND__S3_PREFIX` | `email` |
| `EMAIL_SES_INBOUND_S3_REGION` | `EMAIL_SES__INBOUND__S3_REGION` | `email` |
| `EMAIL_SES_MAX_MESSAGE_BYTES` | `EMAIL_SES__MAX_MESSAGE_BYTES` | `email` |
| `EMAIL_SES_REGION` | `EMAIL_SES__REGION` | `email` |
| `EMAIL_SES_SNS_MAX_AGE` | `EMAIL_SES__SNS__MAX_AGE` | `email` |
| `EMAIL_SES_SNS_TOPIC_ARNS` | `EMAIL_SES__SNS__TOPIC_ARNS` | `email` |
| `EMAIL_SMTP_ALLOW_INSECURE` | `EMAIL_SMTP__ALLOW_INSECURE` | `email` |
| `EMAIL_SMTP_HELO_NAME` | `EMAIL_SMTP__HELO_NAME` | `email` |
| `EMAIL_SMTP_HOST` | `EMAIL_SMTP__HOST` | `email` |
| `EMAIL_SMTP_PORT` | `EMAIL_SMTP__PORT` | `email` |
| `EMAIL_SMTP_TIMEOUT` | `EMAIL_SMTP__TIMEOUT` | `email` |
| `EMAIL_SMTP_TLS` | `EMAIL_SMTP__TLS` | `email` |
| `EMAIL_SMTP_USERNAME` | `EMAIL_SMTP__USERNAME` | `email` |
| `EMAIL_TRUSTED_PROXIES` | `EMAIL_HTTP__TRUSTED_PROXIES` | `email` |
| `EMAIL_VALKEY_PASSWORD` | `EMAIL_VALKEY__PASSWORD` | `email` |
| `IDENTITY_ISSUER` | `EMAIL_AUTH__INTROSPECT__ISSUER` | `email` |
| `IDENTITY_ISSUER` | `EMAIL_AUTH__ISSUER` | `email` |
| `IDENTITY_ISSUER` | `EMAIL_CLIENT__ISSUER` | `email` |
| `AUDIT_STREAM_RETENTION` | `EVENTS_RETENTION__AUDIT_STREAM__PERIOD` | `events` |
| `EVENTS_CLIENT_KEY_ID` | `EVENTS_CLIENT__KEY_ID` | `events` |
| `EVENTS_DB_PASSWORD_URLENCODED` | `EVENTS_DATABASE__URL` (password part) | `events` |
| `EVENTS_SECRETS_MASTER_KEY_ID` | `EVENTS_SECRETS__MASTER_KEY_ID` | `events` |
| `EVENTS_VALKEY_PASSWORD` | `EVENTS_VALKEY__PASSWORD` | `events` |
| `EVENTS_WEBHOOKS_ALLOWED_TARGET_CIDRS` | `EVENTS_WEBHOOKS__ALLOWED_TARGET_CIDRS` | `events` |
| `EVENTS_WEBHOOKS_ALLOW_INSECURE_HTTP` | `EVENTS_WEBHOOKS__ALLOW_INSECURE_HTTP` | `events` |
| `EVENTS_WEBHOOKS_ALLOW_PRIVATE_TARGETS` | `EVENTS_WEBHOOKS__ALLOW_PRIVATE_TARGETS` | `events` |
| `IDENTITY_ISSUER` | `EVENTS_AUTH__ISSUER` | `events` |
| `IDENTITY_ISSUER` | `EVENTS_CLIENT__ISSUER` | `events` |
| `GRAFANA_ADMIN_PASSWORD` | `GF_SECURITY_ADMIN_PASSWORD` | `grafana` |
| `GRAFANA_ADMIN_USER` | `GF_SECURITY_ADMIN_USER` | `grafana` |
| `GRAFANA_SECRET_KEY` | `GF_SECURITY_SECRET_KEY` | `grafana` |
| `AUDIT_STREAM_RETENTION` | `HELPDESK_RETENTION__AUDIT_STREAM__PERIOD` | `helpdesk` |
| `HELPDESK_CLIENT_KEY_ID` | `HELPDESK_CLIENT__KEY_ID` | `helpdesk` |
| `HELPDESK_DB_PASSWORD_URLENCODED` | `HELPDESK_DATABASE__URL` (password part) | `helpdesk` |
| `HELPDESK_EMAIL_FROM` | `HELPDESK_EMAIL__FROM` | `helpdesk` |
| `HELPDESK_EMAIL_FROM_NAME` | `HELPDESK_EMAIL__FROM_NAME` | `helpdesk` |
| `HELPDESK_INBOUND_ADDRESSES` | `HELPDESK_INBOUND__ADDRESSES` | `helpdesk` |
| `HELPDESK_INBOUND_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `HELPDESK_INBOUND__MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `helpdesk` |
| `HELPDESK_INBOUND_MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR` | `HELPDESK_INBOUND__MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR` | `helpdesk` |
| `HELPDESK_MCP_ALLOWED_ORIGINS` | `HELPDESK_MCP__ALLOWED_ORIGINS` | `helpdesk` |
| `HELPDESK_SLA_BATCH_SIZE` | `HELPDESK_SLA__BATCH_SIZE` | `helpdesk` |
| `HELPDESK_SLA_POLL_INTERVAL` | `HELPDESK_SLA__POLL_INTERVAL` | `helpdesk` |
| `HELPDESK_TRUSTED_PROXIES` | `HELPDESK_HTTP__TRUSTED_PROXIES` | `helpdesk` |
| `HELPDESK_VALKEY_PASSWORD` | `HELPDESK_VALKEY__PASSWORD` | `helpdesk` |
| `HELPDESK_WEBFORM_ALLOWED_ORIGINS` | `HELPDESK_WEBFORM__ALLOWED_ORIGINS` | `helpdesk` |
| `HELPDESK_WEBFORM_CHALLENGE_IP_LIMIT_PER_MINUTE` | `HELPDESK_WEBFORM__CHALLENGE_IP_LIMIT_PER_MINUTE` | `helpdesk` |
| `HELPDESK_WEBFORM_CHALLENGE_MAX_NUMBER` | `HELPDESK_WEBFORM__CHALLENGE_MAX_NUMBER` | `helpdesk` |
| `HELPDESK_WEBFORM_CHALLENGE_TTL` | `HELPDESK_WEBFORM__CHALLENGE_TTL` | `helpdesk` |
| `HELPDESK_WEBFORM_MAX_NEW_TICKETS_PER_HOUR` | `HELPDESK_WEBFORM__MAX_NEW_TICKETS_PER_HOUR` | `helpdesk` |
| `HELPDESK_WEBFORM_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `HELPDESK_WEBFORM__MAX_NEW_TICKETS_PER_SENDER_PER_HOUR` | `helpdesk` |
| `HELPDESK_WEBFORM_ORG_NAME` | `HELPDESK_WEBFORM__ORG_NAME` | `helpdesk` |
| `HELPDESK_WEBFORM_SUBMIT_IP_LIMIT_PER_HOUR` | `HELPDESK_WEBFORM__SUBMIT_IP_LIMIT_PER_HOUR` | `helpdesk` |
| `IDENTITY_ISSUER` | `HELPDESK_AUTH__INTROSPECT__ISSUER` | `helpdesk` |
| `IDENTITY_ISSUER` | `HELPDESK_AUTH__ISSUER` | `helpdesk` |
| `IDENTITY_ISSUER` | `HELPDESK_CLIENT__ISSUER` | `helpdesk` |
| `AUDIT_STREAM_RETENTION` | `IDENTITY_RETENTION__AUDIT_STREAM__PERIOD` | `identity` |
| `IDENTITY_DB_PASSWORD_URLENCODED` | `IDENTITY_DATABASE__URL` (password part) | `identity` |
| `IDENTITY_EMAIL_FROM` | `IDENTITY_EMAIL__FROM` | `identity` |
| `IDENTITY_EMAIL_FROM_NAME` | `IDENTITY_EMAIL__FROM_NAME` | `identity` |
| `IDENTITY_GOOGLE_ALLOWED_DOMAINS` | `IDENTITY_IDP__GOOGLE__ALLOWED_DOMAINS` | `identity` |
| `IDENTITY_GOOGLE_CLIENT_ID` | `IDENTITY_IDP__GOOGLE__CLIENT_ID` | `identity` |
| `IDENTITY_MASTER_KEY_ID` | `IDENTITY_SECRETS__MASTER_KEY_ID` | `identity` |
| `IDENTITY_MICROSOFT_CLIENT_ID` | `IDENTITY_IDP__MICROSOFT__CLIENT_ID` | `identity` |
| `IDENTITY_MICROSOFT_TENANT` | `IDENTITY_IDP__MICROSOFT__TENANT` | `identity` |
| `IDENTITY_TRUSTED_PROXIES` | `IDENTITY_HTTP__TRUSTED_PROXIES` | `identity` |
| `IDENTITY_VALKEY_PASSWORD` | `IDENTITY_VALKEY__PASSWORD` | `identity` |
| `IDENTITY_WEBAUTHN_RP_NAME` | `IDENTITY_WEBAUTHN__RP_NAME` | `identity` |
| `AUDIT_STREAM_RETENTION` | `PAGER_RETENTION__AUDIT_STREAM__PERIOD` | `pager` |
| `IDENTITY_ISSUER` | `PAGER_AUTH__INTROSPECT__ISSUER` | `pager` |
| `IDENTITY_ISSUER` | `PAGER_AUTH__ISSUER` | `pager` |
| `IDENTITY_ISSUER` | `PAGER_CLIENT__ISSUER` | `pager` |
| `PAGER_CLIENT_KEY_ID` | `PAGER_CLIENT__KEY_ID` | `pager` |
| `PAGER_DB_PASSWORD_URLENCODED` | `PAGER_DATABASE__URL` (password part) | `pager` |
| `PAGER_EMAIL_FROM` | `PAGER_EMAIL__FROM` | `pager` |
| `PAGER_SECRETS_MASTER_KEY_ID` | `PAGER_SECRETS__MASTER_KEY_ID` | `pager` |
| `PAGER_VALKEY_PASSWORD` | `PAGER_VALKEY__PASSWORD` | `pager` |
| `PAGER_WEBHOOKS_ALLOWED_CIDRS` | `PAGER_WEBHOOKS__ALLOWED_CIDRS` | `pager` |
| `PAGER_WEBHOOKS_ALLOW_INSECURE_HTTP` | `PAGER_WEBHOOKS__ALLOW_INSECURE_HTTP` | `pager` |
| `PAGER_WEBHOOKS_ALLOW_PRIVATE_TARGETS` | `PAGER_WEBHOOKS__ALLOW_PRIVATE_TARGETS` | `pager` |
| `PAGER_WEBHOOKS_TIMEOUT` | `PAGER_WEBHOOKS__TIMEOUT` | `pager` |

## Ports

Grafana, identity, the helpdesk, and Mailpit (profile `mailpit`) publish a host port. The email service publishes a host port only with the override file `compose.ses.yaml` (see ["SES provider"](email.md#ses-provider)). Grafana uses `${GRAFANA_BIND:-127.0.0.1}:${GRAFANA_PORT:-3000}`. Identity uses `${IDENTITY_BIND:-127.0.0.1}:${IDENTITY_PORT:-8080}` for its public port. The helpdesk uses `${HELPDESK_BIND:-127.0.0.1}:${HELPDESK_PORT:-8081}` for its public port. MCP clients and API clients of a person must reach the helpdesk. The override file `compose.ses.yaml` gives the email service `${EMAIL_BIND:-127.0.0.1}:${EMAIL_PORT:-8082}` for the SES notification endpoint only. The static check 3 reads both files, so the default of `EMAIL_BIND` must stay `127.0.0.1`. Mailpit uses `${MAILPIT_BIND:-127.0.0.1}:${MAILPIT_PORT:-8025}` for its UI and API. The UI has no login, so keep the bind on `127.0.0.1`. The SMTP port `1025` of Mailpit and the admin port `9090` of the email service are not published. To reach these services from other hosts, set the bind variable and put a TLS reverse proxy in front. Identity needs TLS for a host other than `localhost` (see ["Identity"](identity.md#identity)). TLS is out of scope for this repository.

Do not publish other ports. This includes the OTLP ports of the collector (4317 and 4318) and the admin port of each platform service (`:9090` with `/livez` and `/readyz`). A service in the `services` network reaches the collector at `http://otel-collector:4318`.

## Networks

The base has six networks.

- `services` has `postgres`, `valkey`, the two provisioning services, `otel-collector`, `identity`, `events`, `audit`, `helpdesk`, `email`, `pager`, `pager-import-grafana-source`, and each later platform service.
- `alerts` is an internal network (`internal: true`). It has `grafana` and `pager` only. Grafana sends its alerts to the pager on this network. Grafana is not on `services`, so it cannot reach PostgreSQL or Valkey. The static check 12 enforces this.
- `mail` has `email` and `mailpit` only. Mailpit has no login, so a platform service must not reach it.
- `observability` has `otel-collector`, `prometheus`, `loki`, `tempo`, and `grafana`.
- `pager-webhooks` is an internal network (`internal: true`). It has `pager` and `webhook-receiver` only. The smoke test sends the webhooks of the pager to the receiver on this network. The pager cannot reach the network `webhooks`, and the events service cannot reach `pager-webhooks`. The static check 13 enforces this.
- `webhooks` is an internal network (`internal: true`). It has `events` and `webhook-receiver` only. The receiver is the test receiver of the smoke test (profile `webhook-receiver`). It has no published port and no access to the stores, to the admin ports, or to the other services.

Only the collector is on both `services` and `observability`. A platform service cannot reach Loki, Tempo, or Prometheus, so it cannot read the telemetry of other services. The observability containers cannot reach PostgreSQL or Valkey.

Limit: Loki, Tempo, Prometheus, and the collector have no authentication. A platform service can still send false telemetry to the collector, also under the `service.name` of another service. Do not trust the `service.name` of a record as proof of its source.

## Telemetry

Services send traces, metrics, and logs with OTLP to the collector. The collector sends metrics to Prometheus, logs to Loki, and traces to Tempo. Services push metrics. Prometheus does not scrape. Grafana has the three data sources, with links between logs and traces. No container sends usage data.
