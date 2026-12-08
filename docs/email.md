# Email

This page tells how to run the email service. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Email service](#email-service)
  - [SMTP variables](#smtp-variables)
  - [Select the email provider](#select-the-email-provider)
  - [SES provider](#ses-provider)
  - [Inbound email](#inbound-email)
  - [Master key and SMTP password](#master-key-and-smtp-password)
  - [Mailpit](#mailpit)
  - [Upgrade and smoke test](#upgrade-and-smoke-test)
  - [Troubleshooting: an email CLI command does not end](#troubleshooting-an-email-cli-command-does-not-end)

## Email service

The service `email` sends email for the platform. It uses the image `ghcr.io/techorionai/constellation-email:0.7.0`, the database `email`, and the Valkey user `email`. It publishes no host port. The override file `compose.ses.yaml` publishes `${EMAIL_BIND:-127.0.0.1}:${EMAIL_PORT:-8082}` for the SES notification endpoint (see ["SES provider"](#ses-provider)). Callers are in the network `services`. The service is also on the network `mail`, which it shares only with Mailpit. The admin port `9090` is not published.

The email domain has provider-independent ports. The variable `EMAIL_PROVIDER` selects the provider with config only. The default is `EMAIL_PROVIDER=smtp`. The providers are `smtp` and `ses`. A change of the provider is a change of config, not of code (see ["Select the email provider"](#select-the-email-provider)). `compose.yaml` requires no variable of one provider, so `docker compose config` works for both providers. The email service checks the variables of the selected provider at start and names a missing variable.

- The email service is a service client (see ["Service clients"](clients.md#service-clients)). Make its key with `bash scripts/new-service-client.sh email events:producer`. The role `events:producer` lets the service register its 7 event types.
- The audience of a token for the email service is `email`. A token of another audience gives 401. A token with too few scopes gives 403.
- The roles are `sender` (send a message, read the own messages, read templates), `viewer` (the read permissions, also `email:message:read_all`), and `admin` (all 10 permissions, also `email:inbound:read`). A principal with `email:message:read_all` reads the messages of all apps. Thus `viewer` and `admin` read the messages of all apps. Give a caller service the role `email:sender` only. The role `email:inbound_reader` is only for the helpdesk client. A principal with `email:inbound:read` reads all inbound email of the install, for all apps. The role `email:admin` has this permission. Give `email:admin` only to operators who can read all customer mail.
- Before a send, an admin must make a sender rule for the app of the caller and the domain of the `from` address, and the template if the send uses one. Without a sender rule, a send gives 422 `sender_not_allowed`.
- The email pool has 15 connections (`EMAIL_DATABASE__MAX_CONNS`): 10, 4 for the send workers, and 1 for the inbound concurrency. The rule is `10 + workers + inbound concurrency`. 15 is less than `SERVICE_DB_CONNECTION_LIMIT` (default 50), so `POSTGRES_MAX_CONNECTIONS` does not change. The image defaults apply to the workers (4) and to the age limit of a message (`12h`).
- The email service has a send queue in Valkey. The queue uses one Lua script, so the user `email` needs `EVAL` and `EVALSHA`. `provision/valkey.sh` gives `+eval +evalsha` only to the names in `VALKEY_SCRIPTING_SERVICES`. Valkey checks each command and each key of the script against the ACL of the user, so the script cannot touch a key of another service. `-function` and the other `@scripting` commands stay refused. Each name in the list must be in `CONSTELLATION_SERVICES`. Otherwise the provisioner stops with an error. If `email` is in `CONSTELLATION_SERVICES`, it must also be in `VALKEY_SCRIPTING_SERVICES`. Otherwise the provisioner stops with an error, because the send queue would fail with `NOPERM` while the service shows healthy.

### SMTP variables

| `.env` name | Config name | Use |
| ----------- | ----------- | --- |
| `EMAIL_PROVIDER` | `EMAIL_PROVIDER` | The provider. Use `smtp`. |
| `EMAIL_SMTP_HOST` | `EMAIL_SMTP__HOST` | Host of the SMTP server. The value `change-me` is a placeholder. |
| `EMAIL_SMTP_PORT` | `EMAIL_SMTP__PORT` | Port of the SMTP server. |
| `EMAIL_SMTP_TLS` | `EMAIL_SMTP__TLS` | `starttls`, `implicit`, or `none`. |
| `EMAIL_SMTP_ALLOW_INSECURE` | `EMAIL_SMTP__ALLOW_INSECURE` | `true` is necessary for `none`. |
| `EMAIL_SMTP_USERNAME` | `EMAIL_SMTP__USERNAME` | User name. An empty value sends with no auth. |
| `EMAIL_SMTP_HELO_NAME` | `EMAIL_SMTP__HELO_NAME` | HELO name. An empty value gives the image default. |
| `EMAIL_SMTP_TIMEOUT` | `EMAIL_SMTP__TIMEOUT` | Time limit. The default is `30s`. |
| None | `EMAIL_SMTP__PASSWORD_SECRET` | The image default `smtp/password` is the name of the password in the secrets store. |

For a real SMTP server, use `EMAIL_SMTP_TLS=starttls` and port `587`, or `EMAIL_SMTP_TLS=implicit` and port `465`. The adapter sends the password with `PLAIN` and only on TLS. The image has the public CA certificates. A private CA is not supported in this release.

If you keep `EMAIL_SMTP_HOST=change-me`, the service starts, but it cannot connect. The log shows the reason `connection_failed`. Each send retries for approximately 2 hours and then fails with `attempts_exhausted`. Set the host before the first send.

### Select the email provider

The variable `EMAIL_PROVIDER` selects the provider. `compose.yaml` does not require the variables of the other provider, so `docker compose config` works with `EMAIL_PROVIDER=smtp` and no SES variable, and with `EMAIL_PROVIDER=ses` and no SMTP variable. The static check 11 tests both cases.

From `smtp` to `ses`:

1. Do the steps 1 to 3 of ["AWS setup steps"](#aws-setup-steps).
2. In `.env`, set `EMAIL_PROVIDER=ses`, `EMAIL_SES_REGION`, `EMAIL_SES_SNS_TOPIC_ARNS`, and `EMAIL_SES_CONFIGURATION_SET` if you use event publishing. Keep `EMAIL_BIND` on `127.0.0.1`. You can keep the SMTP values. The email service does not use them with the provider `ses`, and a switch back needs no new values.
3. For a static key only: set `EMAIL_SES_ACCESS_KEY_ID` and put the secret (see ["SES provider"](#ses-provider)).
4. Run `docker compose -f compose.yaml -f compose.ses.yaml up -d email`. The override file publishes the email port. Make sure that the service is healthy. To use the override file in each other command, run `docker compose -f compose.yaml -f compose.ses.yaml <command>` and repeat the two `-f` options in each command.
5. Do the steps 5 to 7 of ["AWS setup steps"](#aws-setup-steps). Step 5 sets `EMAIL_TRUSTED_PROXIES` and restarts the email service.

From `ses` to `smtp`:

1. Set `EMAIL_PROVIDER=smtp`. Make sure that the SMTP values are correct.
2. Run `docker compose up -d email`. Do not use the override file. The email service then has no published port.
3. Remove the proxy route and the SNS subscription.

After a switch to `smtp`, the notification endpoint gives 403 `notification_refused` to SNS. SNS retries and then drops the late notifications for the messages that SES sent. Thus these messages get no `delivered`, `bounced`, or `complained` state, and a bad address gets no automatic suppression. If this is important, wait for the SNS retry period before you remove the subscription.

### SES provider

With `EMAIL_PROVIDER=ses`, the email service sends through Amazon SES and gets the delivery, bounce, and complaint notifications from SNS. The service reads the SES variables only for this provider. The SES lines in `.env.example` are comments.

| `.env` name | Config name | Use |
| ----------- | ----------- | --- |
| `EMAIL_SES_REGION` | `EMAIL_SES__REGION` | The AWS region. Necessary. |
| `EMAIL_SES_CONFIGURATION_SET` | `EMAIL_SES__CONFIGURATION_SET` | The configuration set, if you use event publishing. |
| `EMAIL_SES_SNS_TOPIC_ARNS` | `EMAIL_SES__SNS__TOPIC_ARNS` | The SNS topic ARNs that the endpoint accepts, 1 to 10. Necessary. |
| `EMAIL_SES_MAX_MESSAGE_BYTES` | `EMAIL_SES__MAX_MESSAGE_BYTES` | The message size limit. The range is 4 MiB to 28 MiB. |
| `EMAIL_SES_SNS_MAX_AGE` | `EMAIL_SES__SNS__MAX_AGE` | The age limit of a notification. The range is 5 minutes to 24 hours. |
| `EMAIL_PROVIDER_NOTIFICATIONS_RETENTION` | `EMAIL_RETENTION__PROVIDER_NOTIFICATIONS__PERIOD` | The retention of stored notifications. It must be more than the age limit. Otherwise the service does not start. |
| `EMAIL_SES_ACCESS_KEY_ID` | `EMAIL_SES__ACCESS_KEY_ID` | The ID of a static key. An empty value gives the default AWS credential chain. |
| `EMAIL_TRUSTED_PROXIES` | `EMAIL_HTTP__TRUSTED_PROXIES` | The CIDR list of the reverse proxies. |
| None | `EMAIL_SES__SECRET_ACCESS_KEY_SECRET` | The image default `ses/secret-access-key` is the name of the secret key in the secrets store. |

`compose.yaml` does not pass `EMAIL_SES__ENDPOINT` and `EMAIL_SES__ALLOW_INSECURE`. They are for emulators only.

AWS credentials. Do not write an AWS credential in `compose.yaml`, `compose.ses.yaml`, or `.env.example`. Static check 10 stops `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, and `AWS_PROFILE` in these 3 files. Prefer an IAM role. On EC2, the instance metadata needs IMDSv2 with a hop limit of 2, because the container is in a bridge network.

Warning about the hop limit. With the hop limit 2, each container on the host can get the credentials of the instance role, not only the email service. A container with a flaw or a bad image can then call the SES operations that the role allows. Reduce the risk: give the role only `ses:SendEmail` and `ses:SendRawEmail`, with a `ses:FromAddress` condition where possible. Or block the address `169.254.169.254` for the other containers with a firewall rule on the host. Or use a static key from the secrets store, as the next paragraph shows. Run only images that you trust on this host. For a static key, set `EMAIL_SES_ACCESS_KEY_ID` in `.env`. Put the secret in the secrets store. Start the stack with `docker compose up -d` before this step. The command reads it from standard input:

```sh
docker compose run --rm -T email secrets put ses/secret-access-key < ses-secret-access-key.txt
rm ses-secret-access-key.txt
docker compose restart email
```

The adapter reads the secret only at start, so restart the service after each change.

IAM permission. Give the role or the user `ses:SendEmail` and `ses:SendRawEmail` on the ARN of the sender identity and on the ARN of the configuration set. See `https://docs.aws.amazon.com/ses/latest/dg/control-user-access.html`.

The notification endpoint. SNS must reach `POST /v1/provider-notifications/ses` over HTTPS. The override file `compose.ses.yaml` publishes the email port on `127.0.0.1`. Keep `EMAIL_BIND` on `127.0.0.1`. A TLS reverse proxy on the same host connects to `127.0.0.1`. If you set `EMAIL_BIND=0.0.0.0`, the email API is open to the network on plain HTTP, and Docker published ports go around host firewalls such as ufw. For a proxy in a container, attach the container to the network `services` and do not use the override file. Use a TLS reverse proxy of your own. Forward only this method and this path from the internet. Give no route to other paths and methods, because the other operations are for callers in the network. Set the body limit of the proxy to 512 KiB. The endpoint has no token. The service checks the signature of each notification and the topic ARN.

Use an exact match for the path. A prefix match also forwards the other provider keys. This nginx example forwards only the one path and the one method:

```nginx
location = /v1/provider-notifications/ses {
    limit_except POST { deny all; }
    client_max_body_size 512k;
    proxy_pass http://127.0.0.1:8082;
    proxy_set_header X-Forwarded-For $remote_addr;
}
location / { return 404; }
```

The directive `proxy_set_header X-Forwarded-For $remote_addr` replaces a value that the client sends. With Caddy, use a `handle` block for the exact path with the matcher `method POST` and `request_body { max_size 512KB }`, and a `respond 404` for all other paths.

Trusted proxies. Set `EMAIL_TRUSTED_PROXIES` to the /32 address of the proxy as the email service sees it. For a proxy on the host with the bind `127.0.0.1`, this is the gateway address of the network that the port mapping uses. Do not use the CIDR of the whole network, because a subnet CIDR trusts all containers on the network. The email service is on 2 networks (`services` and `mail`), so use the gateway of the correct network. Find the gateways with this command, and use `<gateway>/32`:

```sh
docker inspect --format '{{range $name, $net := .NetworkSettings.Networks}}{{$name}}={{$net.Gateway}} {{end}}' "$(docker compose ps -q email)"
```

Set `EMAIL_TRUSTED_PROXIES` only with the bind `127.0.0.1`. With another bind, each client connects from the gateway address and is then a trusted proxy. A client can then send a false `X-Forwarded-For` and get a new client address for each request. For a proxy in a container, use the /32 address of that container. Each trusted proxy must append the address of its peer to `X-Forwarded-For`. If you do not set it, the service sees the proxy address for all SNS requests. The service counts more than 5 refused requests in 10 seconds from one address and then gives 429. An attacker can then block all SNS deliveries.

#### AWS setup steps

1. Add the sender domain as an SES identity. Add the DKIM records. A new SES account is in the sandbox. It sends only to verified addresses until AWS gives production access. Ask for production access.
2. Make an SNS topic. Set its attribute `SignatureVersion` to `2`. Give the topic a policy that lets SES publish to it (`sns:Publish` for the service principal `ses.amazonaws.com` with the source account).
3. Give the IAM role or the IAM user the permission above.
4. Do the steps 2 to 4 of "From `smtp` to `ses`".
5. Add the proxy route. Find the gateway address (see ["Trusted proxies"](#ses-provider)). Set `EMAIL_TRUSTED_PROXIES` in `.env`. The service reads the value only at start, so run `docker compose -f compose.yaml -f compose.ses.yaml up -d email` again. Make sure that the service is healthy before step 6.
6. Make an HTTPS subscription to `https://<public host>/v1/provider-notifications/ses`. The email service sends the subscription confirmation. Make sure that the subscription status is not `PendingConfirmation`. Set an SNS delivery retry policy for the subscription.
7. Select one notification form. Use a configuration set with an SNS event destination for `Delivery`, `Bounce`, and `Complaint`, or the identity notifications to the topic. Do not use the 2 forms.

The smoke test uses SMTP with Mailpit. It does not use AWS. It does not test SES receiving, because that needs a real AWS account (see ["Inbound email"](#inbound-email)). It checks that the base install publishes no email port, that the override file `compose.ses.yaml` publishes the port on `127.0.0.1`, and that the notification endpoint gives 403 `notification_refused` when the provider is `smtp`.

### Inbound email

The email service can receive email through Amazon SES. It stores each raw message in PostgreSQL and publishes the event `email.inbound.received`. The service has no SMTP receiving adapter, so inbound email needs all of these:

- `EMAIL_PROVIDER=ses`.
- `EMAIL_INBOUND_ENABLED=true`.
- The override file `compose.ses.yaml` and the TLS reverse proxy of ["SES provider"](#ses-provider).

Inbound email is off by default. An SMTP install needs no inbound variable and no SES variable. No inbound variable is required with `:?`. The inbound lines in `.env.example` are comments. If you set `EMAIL_INBOUND_ENABLED=true` with `EMAIL_PROVIDER=smtp`, the service starts and needs no S3 variable. It receives no message, because the provider `smtp` has no receiving path.

The inbound notices from SNS use the same path as the delivery notices: `POST /v1/provider-notifications/ses`. The proxy rule does not change. The read API (`/v1/inbound-messages`) stays on the network `services`. Do not forward it from the internet. The helpdesk reads the messages on the internal network.

| `.env` name | Config name | Use |
| ----------- | ----------- | --- |
| `EMAIL_INBOUND_ENABLED` | `EMAIL_INBOUND__ENABLED` | `true` turns inbound email on. An empty value gives the image default `false`. |
| `EMAIL_INBOUND_MAX_MESSAGE_BYTES` | `EMAIL_INBOUND__MAX_MESSAGE_BYTES` | The size limit of an inbound message. The range is 1 MiB to 40 MiB. An empty value gives 40 MiB. |
| `EMAIL_INBOUND_MESSAGES_RETENTION` | `EMAIL_RETENTION__INBOUND_MESSAGES__PERIOD` | The retention of inbound messages. The image default is `72h`. It must be more than `24h`. |
| `EMAIL_SES_INBOUND_S3_BUCKET` | `EMAIL_SES__INBOUND__S3_BUCKET` | The S3 bucket for the messages that SES stores. Necessary when inbound is on. |
| `EMAIL_SES_INBOUND_S3_PREFIX` | `EMAIL_SES__INBOUND__S3_PREFIX` | The key prefix in the bucket. It must agree with the S3 action of the receipt rule. |
| `EMAIL_SES_INBOUND_S3_REGION` | `EMAIL_SES__INBOUND__S3_REGION` | The region of the bucket. An empty value gives `EMAIL_SES__REGION`. |
| None | `EMAIL_INBOUND__CONCURRENCY` | The image default is 1 (range 1 to 8). |
| None | `EMAIL_INBOUND__POLL_INTERVAL` | The image default is `5s`. |
| None | `EMAIL_INBOUND__MAX_ATTEMPTS` | The image default is 10. |
| None | `EMAIL_INBOUND__MAX_AGE` | The image default is `24h` (range 1 h to 48 h). |
| None | `EMAIL_INBOUND__PROCESS_TIMEOUT` | The image default is `5m` (range 30 s to 15 min). |
| None | `EMAIL_INBOUND__ATTACHMENT_CONCURRENCY` | The image default is 4 (range 1 to 16). |
| None | `EMAIL_SES__INBOUND__S3_TIMEOUT` | The image default is `60s` (range 5 s to 300 s). It must be less than the process timeout. |
| None | `EMAIL_SES__INBOUND__S3_ENDPOINT` | For an emulator only. With no value, the S3 client uses the AWS S3 endpoint of the region. |

Compose does not pass the settings with the `.env` name "None". The image defaults apply. If you change `EMAIL_INBOUND__CONCURRENCY`, also change `EMAIL_DATABASE__MAX_CONNS` in `compose.yaml` to `10 + workers + inbound concurrency`. The service does not start with a smaller pool when inbound is on. The service also does not start if `EMAIL_INBOUND__MAX_AGE` (`24h`) is not less than the retention. Use `72h` for the retention (the image default).

Storage estimate. The database keeps each raw inbound message for the retention period. The estimate is the mail volume for 3 days times the average message size, plus the parsed parts. A message can have up to 40 MiB. The service has no limit on the total volume. For example, 100 messages of 39 MiB use about 3.8 GB for 3 days. Limit the volume at SES: use the recipient condition of the receipt rule (step 8), monitor the free disk space of the PostgreSQL volume, and set an alert. If the disk is small, lower `EMAIL_INBOUND_MAX_MESSAGE_BYTES` or the retention.

AWS setup steps for receiving. Do them in this order. The SNS subscription must exist before SES sends a notice. The bucket policy must exist before you save the receipt rule.

1. Make an S3 bucket for inbound mail only. Do not share it with other data. Turn on S3 Block Public Access and default encryption (SSE-S3 or SSE-KMS). Add a lifecycle rule that deletes objects after 3 days or more. Add a bucket policy statement that denies all requests with `aws:SecureTransport` `false`.
2. Add a bucket policy that permits `s3:PutObject` for the service principal `ses.amazonaws.com`, with the conditions `AWS:SourceAccount` and `AWS:SourceArn`. The resource is `arn:aws:s3:::<bucket>/<prefix>*`. The prefix must not be empty (for example `inbound/`).
3. Make an SNS topic with `SignatureVersion` `2`. Use a topic for inbound mail only. Give it a policy that permits `sns:Publish` for `ses.amazonaws.com` with the conditions `AWS:SourceAccount` and `AWS:SourceArn` (the ARN of the SES receipt rule set). Add no other `sns:Publish` permission. Then no other principal of the account can publish a forged notice. Each topic ARN must be in `EMAIL_SES_SNS_TOPIC_ARNS` (a maximum of 10).
4. Make the HTTPS subscription to `https://<public host>/v1/provider-notifications/ses`.
5. Set the topic ARN in `EMAIL_SES_SNS_TOPIC_ARNS`. Set `EMAIL_SES_INBOUND_S3_BUCKET`, `EMAIL_SES_INBOUND_S3_PREFIX`, and `EMAIL_INBOUND_ENABLED=true` in `.env`. Run `docker compose -f compose.yaml -f compose.ses.yaml up -d email`.
6. Give the IAM role of the service one statement: `s3:GetObject` on the resource `arn:aws:s3:::<bucket>/<prefix>*` only. Name the role of the service as the principal. Give no other S3 permission. The service reads any key that a notice names, so the grant limits what the service can read.
7. Verify the receiving domain in SES. Add the MX record of the SES receiving endpoint for the region.
8. Make the receipt rule. Set `ScanEnabled` to `true` (spam and virus scan). Set a recipient condition with the support addresses only. Add an S3 action (the bucket and the prefix) and the SNS topic. Do not set a KMS key on the S3 action. Without the scan, the service stores a message with the virus verdict `none` and publishes it. The service stops a message only for the verdict `fail`.

SES receiving is available only in some AWS regions. See `https://docs.aws.amazon.com/ses/latest/dg/regions.html` for the list. The bucket can be in another region (`EMAIL_SES_INBOUND_S3_REGION`).

Manual check with a real account: send a message to an address of the receiving domain. Make sure that the log of the email service shows no warning, the event `email.inbound.received` is in the event stream, and the message is in the read API. The smoke test does not do this check.

### Master key and SMTP password

The secrets store of the email service has the SMTP password. It is a Compose file secret `email_secrets_master_key` that reads the file `EMAIL_SECRETS_MASTER_KEY_FILE`. Set `EMAIL_SECRETS_MASTER_KEY_ID` to the ID of the key. Make the key and set the mode like the master key of identity (see ["Master key"](identity.md#master-key)):

```sh
openssl rand -base64 32 > secrets/email-master-key
sudo chown 65532:65532 secrets/email-master-key && chmod 0400 secrets/email-master-key
```

On Docker Desktop, use `chmod 0444` on the file and keep the mode `0700` on the folder `secrets/`. Keep a copy of the file. The stored secrets are unreadable without it. Never put the key in `.env`.

If the SMTP server needs a login, set `EMAIL_SMTP_USERNAME` in `.env`. Then start the stack with `docker compose up -d`. Then put the password in the secrets store. The command reads the password from standard input, so it is not in the shell history or in the list of processes. `-T` gives the standard input to the command:

```sh
docker compose run --rm -T email secrets put smtp/password < smtp-password.txt
docker compose restart email
rm smtp-password.txt
```

The service reads the secret only at start, so restart it after each change. Remove the password file after the command. If `EMAIL_SMTP_USERNAME` is set and the secret does not exist, the service does not start.

The smoke test does not test an authenticated SMTP send. Mailpit in this install has no TLS, and the adapter sends the password only on TLS. Test this flow by hand with your SMTP server.

### Mailpit

Mailpit is an SMTP test server. It starts only with the profile `mailpit`. [Step 3 of the install procedure](install.md#step-3-make-the-env-file) sets these values for a local install. A production install sends through a real SMTP server and does not start Mailpit. To use Mailpit, set these values in `.env` and start the profile:

```txt
COMPOSE_PROFILES=mailpit
EMAIL_SMTP_HOST=mailpit
EMAIL_SMTP_PORT=1025
EMAIL_SMTP_TLS=none
EMAIL_SMTP_ALLOW_INSECURE=true
EMAIL_SMTP_USERNAME=
```

Open the UI at `http://127.0.0.1:8025` to see each email that the service sent. In the dev environment ([Dev environment](dev.md)), Mailpit keeps its messages in the volume `mailpit-data`, so the messages stay after a stop. The UI and the API have no login, so keep `MAILPIT_BIND` on `127.0.0.1`. Mailpit is on the network `mail` only, so only the email service and the host port reach it. Mailpit does not check for a new version, so it makes no outbound request. In the default stack, Mailpit keeps its messages in memory. Mailpit accepts mail for each recipient. Do not use it as a real mail server.

### Upgrade and smoke test

See ["Upgrade from v0.10.0 to v0.11.0"](upgrades.md#upgrade-from-v0100-to-v0110). The smoke test makes the clients `smoke_email` (role `email:sender`) and `smoke_email_admin` (role `email:admin`). The admin makes a sender rule and a template. The sender sends the template to Mailpit, and the test reads the message from the Mailpit API. Then it examines the audit entry, the 7 event types, the denied cases, the refusal of the inbound read API, the secrets store, and the logs (checks E1 to E16).

The checks 027-S1 to 027-S7 run the commands `assign-role` and `list-roles` of identity and `sender-rules create` and `sender-rules list` of the email service. They examine the output, the repeat of a command, the unknown role, and the invalid value. The check 027-S7 runs `sender-rules create --app pager` two times. Each email CLI call of the smoke test has the flag `--timeout 60s` and an outer limit of 120 seconds. The checks 068-S1 to 068-S8 run the `invite` command of identity and examine the sender rule, the new invite, the email, the role, the second invite, the active user, the option `--print-link`, and the logs for the invite token. The email image of this release is `0.7.0` and the identity image is `0.15.0`.

### Troubleshooting: an email CLI command does not end

The commands `sender-rules` and `secrets` of the email service normally end in about 10 seconds on Docker Desktop. They run no migration and take no migration lock. They read the version of each migration set, and then they run the command. Each command has the flag `--timeout`. The default is `60s`. Put the flag after the subcommand and before the other flags and arguments, for example `sender-rules create --timeout 60s --app pager --kind address --value <address>`. The Go flag parser stops at the first argument that is not a flag. The command ends in the value of `--timeout` plus 2 seconds at most. A second Ctrl+C stops the process at once.

The command can give one of these errors:

1. `<subcommand>: time limit <d> passed while <step>.` The step is `connect`, `migration check: <set name>`, or `command`. A session of the database holds a lock, or the database does not answer. Do these steps:
   1. Run `docker compose ps email postgres`. Both services must be healthy.
   2. Look for a session that holds a lock on the table `sender_rules`. Run these queries:

      ```sh
      docker compose exec -T postgres psql -U postgres -d email -c "SELECT pid, state, wait_event_type, left(query, 80) AS query FROM pg_stat_activity WHERE datname = 'email'"
      docker compose exec -T postgres psql -U postgres -d email -c "SELECT l.pid, l.mode, l.granted, c.relname FROM pg_locks l JOIN pg_class c ON c.oid = l.relation WHERE c.relname = 'sender_rules'"
      ```
   3. End the session that holds the lock. Then run the command again.
2. `migration set <set> is not current. Start the email service first`: the email service did not run the migrations of this version. Run `docker compose up -d email` and wait until it is healthy. Then run the command again. This error is normal on a new database before the first start of the email service.
3. `migration set <set> has a dirty version <v>`: a migration stopped in the middle. Read `docker compose logs email` of the last start. See "A migration set has a dirty version" in [docs/operations.md of constellation-email at the tag v0.7.0](https://github.com/techorionai/constellation-email/blob/v0.7.0/docs/operations.md). The section "A CLI command does not end" in the same file gives more data.

If a command still does not end after the steps above, the cause can be outside the email binary, for example a stalled `docker compose run` on Docker Desktop. Restart Docker Desktop, or use the email API as the second way (see ["Email replies"](helpdesk.md#email-replies)).
