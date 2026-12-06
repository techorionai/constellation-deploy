#!/usr/bin/env bash
# Negative cases of scripts/check-compose.sh.
#
# Each case is a folder in tests/fixtures/check-compose/. The folder has the files that
# the check reads (compose.yaml, .env.example, .gitignore) with one defect, and a file
# expect.txt. The script copies the case to a temporary folder outside the repository and
# runs the check on the copy. The case passes if:
#   - the first line of expect.txt is "PASS", the exit code is 0, and the output has each other line of
#     expect.txt, or
#   - the exit code is 1 and the output has each line of expect.txt.
#
# The case "script-crlf" has no shell file in Git. The script writes one with CRLF line
# endings into the temporary copy. A CRLF shell file in Git would stop the shell lint.
set -u

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cases_dir="$repo_root/tests/fixtures/check-compose"
failed=0
tmp=""

cleanup() {
  if [ -n "$tmp" ]; then
    rm -rf "$tmp"
  fi
}
trap cleanup EXIT

for case_dir in "$cases_dir"/*/; do
  name="$(basename "$case_dir")"
  tmp="$(mktemp -d)"
  cp -R "$case_dir". "$tmp"/
  if [ "$name" = "script-crlf" ]; then
    printf '#!/bin/sh\r\necho ok\r\n' > "$tmp/script.sh"
  fi
  output="$(bash "$repo_root/scripts/check-compose.sh" "$tmp" 2>&1)"
  code=$?
  expect="$(head -n 1 "$case_dir/expect.txt")"
  if [ "$expect" = "PASS" ]; then
    tail -n +2 "$case_dir/expect.txt" > "$tmp/.expect-extra"
    if [ "$code" -eq 0 ] && { [ ! -s "$tmp/.expect-extra" ] || printf '%s
' "$output" | grep -qF -f "$tmp/.expect-extra"; }; then
      echo "ok: $name"
    else
      echo "FAIL: $name: expected exit code 0 and the text of expect.txt, got $code"
      echo "$output"
      failed=1
    fi
  else
    if [ "$code" -eq 1 ] && printf '%s\n' "$output" | grep -qF -f "$case_dir/expect.txt"; then
      echo "ok: $name"
    else
      echo "FAIL: $name: expected exit code 1 and the text of expect.txt, got $code"
      echo "$output"
      failed=1
    fi
  fi
  rm -rf "$tmp"
  tmp=""
done

# Git has no shell file with a CR character.
while IFS= read -r -d '' file; do
  content="$(cat "$repo_root/$file")"
  if [[ "$content" == *$'\r'* ]]; then
    echo "FAIL: tracked shell file has a CR character: $file"
    failed=1
  fi
done < <(cd "$repo_root" && git ls-files -z '*.sh')

# Helper for the email provider cases. It prints the output of docker compose config for an env file.
email_config() {
  (cd "$repo_root" && \
    HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k \
    EMAIL_CLIENT_KEY_FILE=./k PAGER_CLIENT_KEY_FILE=./k PAGER_GRAFANA_TOKEN_FILE=./k PAGER_SECRETS_MASTER_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k EVENTS_SECRETS_MASTER_KEY_FILE=./k \
    docker compose --env-file "$1" config 2>&1)
}

# Plan 017 D8: the cases also have no EMAIL_INBOUND_* variable.
# Plan 016 D3: the configuration selects the provider. An env file with no SMTP variable does not stop
# docker compose config when EMAIL_PROVIDER=ses. An env file with no SES variable does not stop it when
# EMAIL_PROVIDER=smtp.
tmp="$(mktemp -d)"
grep -vE '^(EMAIL_PROVIDER|EMAIL_SMTP_[A-Z_]*|EMAIL_INBOUND_[A-Z_]*)=' "$repo_root/tests/smoke.env" > "$tmp/ses.env"
printf 'EMAIL_PROVIDER=ses\nEMAIL_SES_REGION=eu-west-1\nEMAIL_SES_SNS_TOPIC_ARNS=arn:aws:sns:eu-west-1:111122223333:t\n' >> "$tmp/ses.env"
if out="$(email_config "$tmp/ses.env")" && printf '%s\n' "$out" | grep -qF 'EMAIL_PROVIDER: ses'; then
  echo "ok: 016-D3 provider ses: docker compose config works with no SMTP variable"
else
  echo "FAIL: 016-D3 provider ses: docker compose config fails with no SMTP variable"
  echo "$out"
  failed=1
fi
grep -vE '^(EMAIL_PROVIDER|EMAIL_SES_[A-Z_]*|EMAIL_INBOUND_[A-Z_]*)=' "$repo_root/tests/smoke.env" > "$tmp/smtp.env"
if out="$(email_config "$tmp/smtp.env")" && printf '%s\n' "$out" | grep -qF 'EMAIL_PROVIDER: smtp'; then
  echo "ok: 016-D3 provider smtp: docker compose config works with no SES variable"
else
  echo "FAIL: 016-D3 provider smtp: docker compose config fails with no SES variable"
  echo "$out"
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 016 U3: the 7 SES names of .env map to the config names of the email service. No emulator variable.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
{
  printf 'EMAIL_PROVIDER=ses\nEMAIL_SES_REGION=eu-west-1\nEMAIL_SES_CONFIGURATION_SET=cs1\n'
  printf 'EMAIL_SES_SNS_TOPIC_ARNS=arn:aws:sns:eu-west-1:111122223333:t\nEMAIL_SES_MAX_MESSAGE_BYTES=5242880\n'
  printf 'EMAIL_SES_SNS_MAX_AGE=2h\nEMAIL_PROVIDER_NOTIFICATIONS_RETENTION=96h\nEMAIL_SES_ACCESS_KEY_ID=AKIAEXAMPLE\n'
} >> "$tmp/env"
# The later line of an env file wins.
u3_output="$(email_config "$tmp/env")"
u3_ok=1
for pair in 'EMAIL_PROVIDER: ses' 'EMAIL_SES__REGION: eu-west-1' 'EMAIL_SES__CONFIGURATION_SET: cs1' \
  'EMAIL_SES__SNS__TOPIC_ARNS: arn:aws:sns:eu-west-1:111122223333:t' 'EMAIL_SES__MAX_MESSAGE_BYTES: "5242880"' \
  'EMAIL_SES__SNS__MAX_AGE: 2h' 'EMAIL_RETENTION__PROVIDER_NOTIFICATIONS__PERIOD: 96h' 'EMAIL_SES__ACCESS_KEY_ID: AKIAEXAMPLE'; do
  printf '%s\n' "$u3_output" | grep -qF "$pair" || { echo "FAIL: 016-U3: missing $pair"; u3_ok=0; }
done
if printf '%s\n' "$u3_output" | grep -qE 'EMAIL_SES__(ENDPOINT|ALLOW_INSECURE)'; then
  echo "FAIL: 016-U3: the email service has an emulator variable"
  u3_ok=0
fi
if [ "$u3_ok" -eq 1 ]; then
  echo "ok: 016-U3: SES variables map to config names"
else
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 017 U1: the inbound names of .env map to the config names of the email service.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
{
  printf 'EMAIL_PROVIDER=ses\nEMAIL_SES_REGION=eu-west-1\n'
  printf 'EMAIL_SES_SNS_TOPIC_ARNS=arn:aws:sns:eu-west-1:111122223333:t\n'
  printf 'EMAIL_INBOUND_ENABLED=true\nEMAIL_INBOUND_MAX_MESSAGE_BYTES=5242880\n'
  printf 'EMAIL_INBOUND_MESSAGES_RETENTION=96h\n'
  printf 'EMAIL_SES_INBOUND_S3_BUCKET=bucket1\nEMAIL_SES_INBOUND_S3_PREFIX=in/\n'
  printf 'EMAIL_SES_INBOUND_S3_REGION=eu-west-2\n'
} >> "$tmp/env"
u017_output="$(email_config "$tmp/env")"
u017_ok=1
u017_pairs=(
  'EMAIL_INBOUND__ENABLED: "true"'
  'EMAIL_INBOUND__MAX_MESSAGE_BYTES: "5242880"'
  'EMAIL_RETENTION__INBOUND_MESSAGES__PERIOD: 96h'
  'EMAIL_SES__INBOUND__S3_BUCKET: bucket1'
  'EMAIL_SES__INBOUND__S3_PREFIX: in/'
  'EMAIL_SES__INBOUND__S3_REGION: eu-west-2'
  'EMAIL_DATABASE__MAX_CONNS: "15"'
)
for pair in "${u017_pairs[@]}"; do
  printf '%s\n' "$u017_output" | grep -qF "$pair" || { echo "FAIL: 017-U1: missing $pair"; u017_ok=0; }
done
if printf '%s\n' "$u017_output" | grep -qE 'EMAIL_INBOUND__(CONCURRENCY|POLL_INTERVAL|MAX_ATTEMPTS|MAX_AGE|PROCESS_TIMEOUT|ATTACHMENT_CONCURRENCY)|EMAIL_SES__INBOUND__S3_(TIMEOUT|ENDPOINT)'; then
  echo "FAIL: 017-U1: Compose passes an inbound setting that the plan leaves to the image default"
  u017_ok=0
fi
if [ "$u017_ok" -eq 1 ]; then
  echo "ok: 017-U1: inbound variables map to config names"
else
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 017 U3 (hard requirement): inbound on with EMAIL_PROVIDER=smtp needs no S3, SES, or SNS variable.
tmp="$(mktemp -d)"
grep -vE '^(EMAIL_PROVIDER|EMAIL_SES_[A-Z_]*|EMAIL_INBOUND_[A-Z_]*)=' "$repo_root/tests/smoke.env" > "$tmp/env"
printf 'EMAIL_PROVIDER=smtp\nEMAIL_INBOUND_ENABLED=true\n' >> "$tmp/env"
u017_output="$(email_config "$tmp/env")"
if printf '%s\n' "$u017_output" | grep -qF 'EMAIL_INBOUND__ENABLED: "true"'; then
  echo "ok: 017-U3: inbound with the provider smtp needs no S3 variable"
else
  echo "FAIL: 017-U3: compose config failed with the provider smtp and inbound on"
  printf '%s\n' "$u017_output" | head -5
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 017 U2: each EMAIL_INBOUND_* and EMAIL_SES_INBOUND_* name of .env.example is in compose.yaml.
u017_ok=1
while read -r name; do
  grep -qF "\${$name:-}" "$repo_root/compose.yaml" || { echo "FAIL: 017-U2: $name is not in compose.yaml"; u017_ok=0; }
done < <(grep -oE '^#? ?EMAIL_(SES_)?INBOUND_[A-Z0-9_]+' "$repo_root/.env.example" | sed -E 's/^# ?//')
if [ "$u017_ok" -eq 1 ]; then
  echo "ok: 017-U2: each inbound name of .env.example is in compose.yaml"
else
  failed=1
fi

# Plan 025 C1: the helpdesk gets the email URL, the sender address, and the connection limit of D11.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
c1_output="$(email_config "$tmp/env")"
c1_ok=1
for pair in 'HELPDESK_EMAIL__URL: http://email:8080' 'HELPDESK_EMAIL__FROM: support@example.com' 'HELPDESK_DATABASE__MAX_CONNS: "13"'; do
  printf '%s
' "$c1_output" | grep -qF "$pair" || { echo "FAIL: 025-C1: missing $pair"; c1_ok=0; }
done
if [ "$c1_ok" -eq 1 ]; then
  echo "ok: 025-C1: the helpdesk has the email settings"
else
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 026 C3: compose.yaml passes the 2 SLA variables to the helpdesk, and the web form is off.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
printf 'HELPDESK_SLA_POLL_INTERVAL=45s
HELPDESK_SLA_BATCH_SIZE=500
' >> "$tmp/env"
c3_output="$(email_config "$tmp/env")"
c3_ok=1
for pair in 'HELPDESK_SLA__POLL_INTERVAL: 45s' 'HELPDESK_SLA__BATCH_SIZE: "500"'; do
  printf '%s
' "$c3_output" | grep -qF "$pair" || { echo "FAIL: 026-C3: missing $pair"; c3_ok=0; }
done
if printf '%s
' "$c3_output" | grep -qF 'HELPDESK_WEBFORM__ENABLED'; then
  echo "FAIL: 026-C3: compose.yaml sets HELPDESK_WEBFORM__ENABLED"
  c3_ok=0
fi
if [ "$c3_ok" -eq 1 ]; then
  echo "ok: 026-C3: the helpdesk has the SLA settings and the web form is off"
else
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 025 C6: the 2 inbound limits are in the helpdesk configuration. Set: the values. Not set: empty values.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
printf 'HELPDESK_INBOUND_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR=7
HELPDESK_INBOUND_MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR=70
' >> "$tmp/env"
c6_output="$(email_config "$tmp/env")"
c6_ok=1
for pair in 'HELPDESK_INBOUND__MAX_NEW_TICKETS_PER_SENDER_PER_HOUR: "7"' 'HELPDESK_INBOUND__MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR: "70"'; do
  printf '%s
' "$c6_output" | grep -qF "$pair" || { echo "FAIL: 025-C6: missing $pair with the limits set"; c6_ok=0; }
done
cp "$repo_root/tests/smoke.env" "$tmp/env"
c6_output="$(email_config "$tmp/env")"
for pair in 'HELPDESK_INBOUND__MAX_NEW_TICKETS_PER_SENDER_PER_HOUR: ""' 'HELPDESK_INBOUND__MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR: ""'; do
  printf '%s
' "$c6_output" | grep -qF "$pair" || { echo "FAIL: 025-C6: missing $pair with the limits not set"; c6_ok=0; }
done
if [ "$c6_ok" -eq 1 ]; then
  echo "ok: 025-C6: the inbound limits map to config names"
else
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 016 U4: EMAIL_TRUSTED_PROXIES maps to EMAIL_HTTP__TRUSTED_PROXIES.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
printf 'EMAIL_TRUSTED_PROXIES=172.16.0.0/12\n' >> "$tmp/env"
if email_config "$tmp/env" | grep -qF 'EMAIL_HTTP__TRUSTED_PROXIES: 172.16.0.0/12'; then
  echo "ok: 016-U4: trusted proxies map"
else
  echo "FAIL: 016-U4: EMAIL_HTTP__TRUSTED_PROXIES has no value"
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 016 D1: the base file publishes no email port. The override file compose.ses.yaml publishes it
# with the host IP 127.0.0.1 by default.
tmp="$(mktemp -d)"
grep -vE '^EMAIL_(BIND|PORT)=' "$repo_root/tests/smoke.env" > "$tmp/env"
# Print the lines of the service email in the output of docker compose config.
email_block() {
  awk '/^  email:/ {in_email = 1; print; next} /^  [a-z]/ {in_email = 0} in_email {print}'
}
email_ses_config() {
  (cd "$repo_root" && \
    HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k \
    EMAIL_CLIENT_KEY_FILE=./k PAGER_CLIENT_KEY_FILE=./k PAGER_GRAFANA_TOKEN_FILE=./k PAGER_SECRETS_MASTER_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k EVENTS_SECRETS_MASTER_KEY_FILE=./k \
    docker compose --env-file "$1" -f compose.yaml -f compose.ses.yaml config 2>&1)
}
if email_config "$tmp/env" | email_block | grep -q 'host_ip'; then
  echo "FAIL: 016-D1: compose.yaml publishes a port for the email service"
  failed=1
elif ! email_ses_config "$tmp/env" | email_block | grep -qF 'host_ip: 127.0.0.1'; then
  echo "FAIL: 016-D1: compose.ses.yaml does not publish the email port on 127.0.0.1"
  failed=1
else
  echo "ok: 016-D1: only compose.ses.yaml publishes the email port, on 127.0.0.1"
fi
rm -rf "$tmp"
tmp=""

# Helpdesk base URL: an env file with no HELPDESK_PUBLIC_BASE_URL stops docker compose config. The error names the variable.
tmp="$(mktemp -d)"
grep -v '^HELPDESK_PUBLIC_BASE_URL=' "$repo_root/tests/smoke.env" > "$tmp/env"
helpdesk_output="$(cd "$repo_root" && \
  HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k \
  EMAIL_CLIENT_KEY_FILE=./k PAGER_CLIENT_KEY_FILE=./k PAGER_GRAFANA_TOKEN_FILE=./k PAGER_SECRETS_MASTER_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k EVENTS_SECRETS_MASTER_KEY_FILE=./k \
  docker compose --env-file "$tmp/env" config 2>&1)"
helpdesk_code=$?
if [ "$helpdesk_code" -ne 0 ] && printf '%s\n' "$helpdesk_output" | grep -qF 'HELPDESK_PUBLIC_BASE_URL'; then
  echo "ok: helpdesk base URL: no HELPDESK_PUBLIC_BASE_URL stops docker compose config"
else
  echo "FAIL: helpdesk base URL: expected a failure that names HELPDESK_PUBLIC_BASE_URL, got exit code $helpdesk_code"
  echo "$helpdesk_output"
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Default max_connections: an env file with no POSTGRES_MAX_CONNECTIONS gives the default max_connections=350.
tmp="$(mktemp -d)"
grep -v '^POSTGRES_MAX_CONNECTIONS=' "$repo_root/tests/smoke.env" > "$tmp/env"
if (cd "$repo_root" && CONSTELLATION_ENV_FILE="$tmp/env" \
  HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k \
  EMAIL_CLIENT_KEY_FILE=./k PAGER_CLIENT_KEY_FILE=./k PAGER_GRAFANA_TOKEN_FILE=./k PAGER_SECRETS_MASTER_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k EVENTS_SECRETS_MASTER_KEY_FILE=./k \
  docker compose --env-file "$tmp/env" config 2>&1) | grep -qF 'max_connections=350'; then
  echo "ok: default max_connections"
else
  echo "FAIL: default max_connections: the default of POSTGRES_MAX_CONNECTIONS is not 350"
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 018 helper. It prints the output of docker compose config for an env file and extra arguments.
# $1 = env file. The other arguments go to docker compose before "config".
webhook_config() {
  local envfile="$1"
  shift
  (cd "$repo_root" && \
    HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k \
    EMAIL_CLIENT_KEY_FILE=./k PAGER_CLIENT_KEY_FILE=./k PAGER_GRAFANA_TOKEN_FILE=./k PAGER_SECRETS_MASTER_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k EVENTS_SECRETS_MASTER_KEY_FILE=./k \
    docker compose --env-file "$envfile" "$@" config 2>&1)
}
# Print the lines of one service in the output of docker compose config.
service_block() {
  awk -v name="$1" '$0 == "  " name ":" {on = 1; print; next} /^  [a-z]/ {on = 0} on {print}'
}

# Plan 018 U1: the events service has the image 0.3.2, the master key secret, and the pool size.
tmp="$(mktemp -d)"
grep -vE '^(EVENTS_WEBHOOKS_ALLOW_[A-Z_]*|COMPOSE_PROFILES)=' "$repo_root/tests/smoke.env" > "$tmp/env"
u1_out="$(webhook_config "$tmp/env" | service_block events)"
u1_ok=1
for text in 'constellation-events:0.3.2' 'source: events_secrets_master_key' 'EVENTS_DATABASE__MAX_CONNS: "18"' \
  'EVENTS_SECRETS__MASTER_KEY_FILE: /run/secrets/events_secrets_master_key'; do
  printf '%s\n' "$u1_out" | grep -qF "$text" || { echo "FAIL: 018-U1: the events service has no $text"; u1_ok=0; }
done
[ "$u1_ok" -eq 1 ] && echo "ok: 018-U1: events image 0.3.2, master key secret, pool size" || failed=1

# Plan 018 U2: a missing master key ID or a missing master key file stops docker compose config. The error names the variable.
for var in EVENTS_SECRETS_MASTER_KEY_ID EVENTS_SECRETS_MASTER_KEY_FILE; do
  grep -v "^${var}=" "$repo_root/tests/smoke.env" > "$tmp/env2"
  if [ "$var" = "EVENTS_SECRETS_MASTER_KEY_FILE" ]; then
    out="$(cd "$repo_root" && HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k \
      AUDIT_CLIENT_KEY_FILE=./k EMAIL_CLIENT_KEY_FILE=./k PAGER_CLIENT_KEY_FILE=./k PAGER_GRAFANA_TOKEN_FILE=./k PAGER_SECRETS_MASTER_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k \
      docker compose --env-file "$tmp/env2" config 2>&1)"
  else
    out="$(webhook_config "$tmp/env2")"
  fi
  code=$?
  if [ "$code" -ne 0 ] && printf '%s\n' "$out" | grep -qF "$var"; then
    echo "ok: 018-U2: no $var stops docker compose config"
  else
    echo "FAIL: 018-U2: expected a failure that names $var, got exit code $code"
    echo "$out"
    failed=1
  fi
done

# Plan 018 U3: the default address policy refuses private targets and HTTP, and has no CIDR.
grep -vE '^(EVENTS_WEBHOOKS_ALLOW_[A-Z_]*|EVENTS_WEBHOOKS_ALLOWED_[A-Z_]*)=' "$repo_root/tests/smoke.env" > "$tmp/env"
u3_out="$(webhook_config "$tmp/env" | service_block events)"
if printf '%s\n' "$u3_out" | grep -qF 'EVENTS_WEBHOOKS__ALLOW_PRIVATE_TARGETS: "false"' \
  && printf '%s\n' "$u3_out" | grep -qF 'EVENTS_WEBHOOKS__ALLOW_INSECURE_HTTP: "false"' \
  && printf '%s\n' "$u3_out" | grep -qE 'EVENTS_WEBHOOKS__ALLOWED_TARGET_CIDRS: ("")?$'; then
  echo "ok: 018-U3: default webhook address policy is safe"
else
  echo "FAIL: 018-U3: the default webhook address policy is not safe"
  printf '%s\n' "$u3_out" | grep WEBHOOKS
  failed=1
fi

# Plan 018 U4: the receiver starts only with the profile. It has no published port, a digest, and only the network webhooks.
grep -v '^COMPOSE_PROFILES=' "$repo_root/tests/smoke.env" > "$tmp/env"
if webhook_config "$tmp/env" | grep -qF 'webhook-receiver:'; then
  echo "FAIL: 018-U4: the receiver is in the default profiles"
  failed=1
else
  u4_out="$(webhook_config "$tmp/env" --profile webhook-receiver | service_block webhook-receiver)"
  if printf '%s\n' "$u4_out" | grep -qE 'image: .*@sha256:[0-9a-f]{64}' \
    && ! printf '%s\n' "$u4_out" | grep -qE 'published|ports:' \
    && [ "$(printf '%s\n' "$u4_out" | awk '/^    networks:/ {n = 1; next} n && /^      [a-z]/ {print $1} n && /^    [a-z]/ {n = 0}' | sort | tr '\n' ' ')" = "pager-webhooks: webhooks: " ]; then
    echo "ok: 018-U4: the receiver is profile only, has a digest, no port, and only the networks webhooks and pager-webhooks"
  else
    echo "FAIL: 018-U4: the receiver service is wrong"
    echo "$u4_out"
    failed=1
  fi
fi

# Plan 018 U7: the network webhooks is internal. Only events and the receiver are members.
full_out="$(webhook_config "$repo_root/tests/smoke.env")"
if printf '%s\n' "$full_out" | awk '/^networks:/ {on = 1; next} /^[a-z]/ {on = 0} on' | awk '/^  webhooks:/ {w = 1; next} /^  [a-z]/ {w = 0} w' | grep -qF 'internal: true'; then
  members="$(printf '%s\n' "$full_out" | awk '/^services:/ {on = 1; next} /^[a-z]/ {on = 0} on && /^  [a-z][a-z-]*:$/ {svc = $1} on && /^      webhooks:/ {print svc}' | tr -d ':' | sort | tr '\n' ' ')"
  if [ "$members" = "events webhook-receiver " ]; then
    echo "ok: 018-U7: the network webhooks is internal with only events and webhook-receiver"
  else
    echo "FAIL: 018-U7: members of the network webhooks: $members"
    failed=1
  fi
else
  echo "FAIL: 018-U7: the network webhooks is not internal"
  failed=1
fi

# Plan 022 D4: the network pager-webhooks is internal. Only pager and the receiver are members.
if printf '%s\n' "$full_out" | awk '/^networks:/ {on = 1; next} /^[a-z]/ {on = 0} on' | awk '/^  pager-webhooks:/ {w = 1; next} /^  [a-z]/ {w = 0} w' | grep -qF 'internal: true'; then
  pw_members="$(printf '%s\n' "$full_out" | awk '/^services:/ {on = 1; next} /^[a-z]/ {on = 0} on && /^  [a-z][a-z-]*:$/ {svc = $1} on && /^      pager-webhooks:/ {print svc}' | tr -d ':' | sort | tr '\n' ' ')"
  if [ "$pw_members" = "pager webhook-receiver " ]; then
    echo "ok: 022-D4: the network pager-webhooks is internal with only pager and webhook-receiver"
  else
    echo "FAIL: 022-D4: members of the network pager-webhooks: $pw_members"
    failed=1
  fi
else
  echo "FAIL: 022-D4: the network pager-webhooks is not internal"
  failed=1
fi

# Review R1: the rotation override gives the old master keys as a Compose secret and not as a plain variable.
# The base file has no previous keys. The override needs the file variable, and the plain variable is not set.
base_out="$(webhook_config "$repo_root/tests/smoke.env" | service_block events)"
rot_code=0
rot_none="$(webhook_config "$repo_root/tests/smoke.env" -f compose.yaml -f compose.events-rotation.yaml)" || rot_code=$?
rot_out="$(EVENTS_SECRETS_PREVIOUS_KEYS_FILE=./k webhook_config "$repo_root/tests/smoke.env" -f compose.yaml -f compose.events-rotation.yaml | service_block events)"
if ! printf '%s\n' "$base_out" | grep -qF 'PREVIOUS_KEYS' \
  && [ "$rot_code" -ne 0 ] && printf '%s\n' "$rot_none" | grep -qF 'EVENTS_SECRETS_PREVIOUS_KEYS_FILE' \
  && printf '%s\n' "$rot_out" | grep -qF 'EVENTS_SECRETS__PREVIOUS_KEYS_FILE: /run/secrets/events_secrets_previous_keys' \
  && printf '%s\n' "$rot_out" | grep -qF 'source: events_secrets_previous_keys' \
  && ! printf '%s\n' "$rot_out" | grep -qE 'EVENTS_SECRETS__PREVIOUS_KEYS:'; then
  echo "ok: R1: the rotation override uses the secret events_secrets_previous_keys"
else
  echo "FAIL: R1: the rotation override is wrong"
  echo "$rot_none"
  echo "$rot_out"
  failed=1
fi
rm -rf "$tmp"
tmp=""

# Plan 021 U7 to U9: the Grafana entrypoint reads the intake token of the pager from its secret file.
# GRAFANA_RUN_SCRIPT is a stub that prints the token. PAGER_GRAFANA_TOKEN_FILE_PATH is the token file.
tmp="$(mktemp -d)"
# shellcheck disable=SC2016
printf '#!/bin/sh\nprintf "%%s" "$PAGER_GRAFANA_TOKEN"\n' > "$tmp/run.sh"
chmod +x "$tmp/run.sh"
good_token="pgi_$(printf 'A%.0s' $(seq 1 43))"
run_entrypoint() {
  GF_SECURITY_ADMIN_PASSWORD=a-long-enough-test-value GF_SECURITY_SECRET_KEY=a-long-enough-test-value \
    GRAFANA_RUN_SCRIPT="$tmp/run.sh" PAGER_GRAFANA_TOKEN_FILE_PATH="$1" \
    sh "$repo_root/provision/grafana-entrypoint.sh" 2>&1
}

# U7: no token file stops the start. The message names the file.
u7_out="$(run_entrypoint "$tmp/missing")"
u7_code=$?
if [ "$u7_code" -ne 0 ] && printf '%s\n' "$u7_out" | grep -qF "$tmp/missing"; then
  echo "ok: 021-U7: no token file stops the Grafana entrypoint"
else
  echo "FAIL: 021-U7: expected a failure that names the token file, got exit code $u7_code"
  echo "$u7_out"
  failed=1
fi

# U8: a token file with LF or CRLF at the end gives the token with no CR and no LF.
u8_ok=1
printf '%s\n' "$good_token" > "$tmp/lf"
printf '%s\r\n' "$good_token" > "$tmp/crlf"
printf '%s' "$good_token" > "$tmp/none"
for name in lf crlf none; do
  u8_out="$(run_entrypoint "$tmp/$name")"
  if [ "$u8_out" != "$good_token" ]; then
    echo "FAIL: 021-U8: the token from the file $name is wrong"
    u8_ok=0
  fi
done
[ "$u8_ok" -eq 1 ] && echo "ok: 021-U8: the entrypoint deletes one LF or CRLF from the token" || failed=1

# U9: a token of the wrong form and an empty file stop the start. The message names the file and has no token.
printf '%s\n' "pgi_short-secret-value" > "$tmp/bad"
: > "$tmp/empty"
u9_ok=1
for name in bad empty; do
  u9_out="$(run_entrypoint "$tmp/$name")"
  u9_code=$?
  if [ "$u9_code" -eq 0 ] || ! printf '%s\n' "$u9_out" | grep -qF "$tmp/$name" || printf '%s\n' "$u9_out" | grep -qF 'short-secret-value'; then
    echo "FAIL: 021-U9: the token file $name did not stop the entrypoint as expected (exit code $u9_code)"
    echo "$u9_out"
    u9_ok=0
  fi
done
[ "$u9_ok" -eq 1 ] && echo "ok: 021-U9: a bad or empty token file stops the entrypoint" || failed=1
rm -rf "$tmp"
tmp=""

# Plan 023 U3: check 6 fails if a provisioning script accepts the name backup. The test removes the
# name from the reserved names of a copy of postgres.sh and runs the check with that folder.
tmp="$(mktemp -d)"
cp -R "$repo_root/provision/." "$tmp"/
sed -i 's/ | backup | / | /' "$tmp/postgres.sh"
u3_out="$(CHECK_COMPOSE_PROVISION_DIR="$tmp" bash "$repo_root/scripts/check-compose.sh" 2>&1)"
u3_code=$?
u3_ok=1
# The script valkey.sh also refuses the name for other reasons (the reader of the audit streams), so only postgres.sh is a test.
if ! printf '%s\n' "$u3_out" | grep -qF "ERROR: provision-names: postgres.sh accepts backup"; then
  echo "FAIL: 023-U3: check 6 does not fail for postgres.sh with no reserved name backup"
  u3_ok=0
fi
if [ "$u3_code" -ne 1 ]; then
  echo "FAIL: 023-U3: expected exit code 1, got $u3_code"
  u3_ok=0
fi
[ "$u3_ok" -eq 1 ] && echo "ok: 023-U3: a script that accepts the name backup fails check 6" || failed=1
rm -rf "$tmp"
tmp=""

# Plan 035 U1 and U2: .env.example and tests/smoke.env have LF in the working tree and in the index.
u035_ok=1
case_env="$(cd "$repo_root" && git ls-files 'tests/fixtures/check-compose/*/.env.example' | head -n 1)"
for file in .env.example tests/smoke.env ${case_env:+"$case_env"}; do
  attr="$(cd "$repo_root" && git check-attr eol -- "$file")"
  printf '%s\n' "$attr" | grep -q 'eol: lf' || { echo "FAIL: 035-U1: $file has no eol=lf attribute"; u035_ok=0; }
done
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U1: .env.example and tests/smoke.env have eol=lf" || failed=1
u035_ok=1
for file in .env.example tests/smoke.env; do
  eol="$(cd "$repo_root" && git ls-files --eol -- "$file" | tr -d '\r')"
  case "$eol" in
    i/lf*) ;;
    *) echo "FAIL: 035-U2: the index has no LF for $file: $eol"; u035_ok=0 ;;
  esac
done
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U2: the index has LF for .env.example and tests/smoke.env" || failed=1

# Plan 035 U3: the Grafana healthcheck has a start period of 15 minutes and no start_interval.
tmp="$(mktemp -d)"
grep -vE '^(EVENTS_WEBHOOKS_ALLOW_[A-Z_]*|COMPOSE_PROFILES)=' "$repo_root/tests/smoke.env" > "$tmp/env"
u035_out="$(webhook_config "$tmp/env" | service_block grafana | tr -d '\r')"
u035_ok=1
printf '%s\n' "$u035_out" | grep -qE 'start_period: 15m(0s)?$' || { echo "FAIL: 035-U3: grafana has no start_period 15m"; u035_ok=0; }
printf '%s\n' "$u035_out" | grep -q 'start_interval' && { echo "FAIL: 035-U3: grafana has start_interval"; u035_ok=0; }
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U3: grafana start_period is 15m" || failed=1
rm -rf "$tmp"
tmp=""

# Plan 035 U4: the I1 limit of the smoke test is SMOKE_UP_TIMEOUT with the default 1800.
u035_ok=1
# shellcheck disable=SC2016
grep -qF 'SECONDS + ${SMOKE_UP_TIMEOUT:-1800}' "$repo_root/scripts/smoke-test.sh" || { echo "FAIL: 035-U4: test_up has no SMOKE_UP_TIMEOUT default 1800"; u035_ok=0; }
awk '/^test_up\(\)/ {on = 1} on {print} on && /^}/ {exit}' "$repo_root/scripts/smoke-test.sh" | grep -q '900' && { echo "FAIL: 035-U4: test_up has the value 900"; u035_ok=0; }
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U4: I1 limit uses SMOKE_UP_TIMEOUT, default 1800" || failed=1

# Plan 035 U5: a bad SMOKE_UP_TIMEOUT stops the smoke test before any docker command.
tmp="$(mktemp -d)"
printf '#!/bin/sh\necho called >> "%s/docker-calls"\nexit 1\n' "$tmp" > "$tmp/docker"
chmod +x "$tmp/docker"
u035_ok=1
for value in abc 0 -5 09 ""; do
  u035_out="$(cd "$repo_root" && PATH="$tmp:$PATH" SMOKE_UP_TIMEOUT="$value" bash scripts/smoke-test.sh 2>&1)"
  u035_code=$?
  if [ "$u035_code" -eq 0 ] || ! printf '%s\n' "$u035_out" | grep -qF 'SMOKE_UP_TIMEOUT'; then
    echo "FAIL: 035-U5: value '$value' gave exit code $u035_code or no error text"
    u035_ok=0
  fi
done
[ -e "$tmp/docker-calls" ] && { echo "FAIL: 035-U5: the smoke test ran docker with a bad value"; u035_ok=0; }
# A valid value passes the check. The script then reaches the first docker call, which fails here.
u035_out="$(cd "$repo_root" && PATH="$tmp:$PATH" SMOKE_UP_TIMEOUT=5 bash scripts/smoke-test.sh 2>&1)"
printf '%s\n' "$u035_out" | grep -qF 'SMOKE_UP_TIMEOUT must be' && { echo "FAIL: 035-U5: the valid value 5 gave the limit error"; u035_ok=0; }
[ -e "$tmp/docker-calls" ] || { echo "FAIL: 035-U5: the valid value 5 did not reach docker"; u035_ok=0; }
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U5: a bad SMOKE_UP_TIMEOUT stops the smoke test with no docker call" || failed=1
rm -rf "$tmp"
tmp=""

# Plan 035 U6: the Git Bash blocks of README.md.
u035_ok=1
readme="$(tr -d '\r' < "$repo_root/README.md")"
# shellcheck disable=SC2016
for text in 'MSYS_NO_PATHCONV=1 docker compose exec identity /identity setup-link' \
  'MSYS_NO_PATHCONV=1 docker compose exec identity /identity assign-role ' \
  'MSYS_NO_PATHCONV=1 docker compose exec identity /identity invite ' \
  'MSYS_NO_PATHCONV=1 docker run --rm --user "$(id -u)" -v "$(cygpath -m "$PWD")/backup-keys:/out"'; do
  printf '%s\n' "$readme" | grep -qF "$text" || { echo "FAIL: 035-U6: README.md has no line with: $text"; u035_ok=0; }
  # The label is in the 4 lines before the command: label, empty line, fence, command.
  printf '%s\n' "$readme" | grep -B4 -F "$text" | grep -qF 'Git Bash on Windows' || { echo "FAIL: 035-U6: no Git Bash label before: $text"; u035_ok=0; }
done
# The secrets block has no keygen. The label follows the normal key pair block directly.
printf '%s\n' "$readme" | awk '/openssl rand -base64 48 > secrets\/helpdesk-webform-key/ {on = 1} on && /^   ```$/ {exit} on {print}' | grep -q 'keygen' \
  && { echo "FAIL: 035-U6: the secrets block has keygen"; u035_ok=0; }
printf '%s\n' "$readme" | grep -A3 'keygen --out /out/backup.agekey' | grep -qF 'Git Bash on Windows' \
  || { echo "FAIL: 035-U6: the label Git Bash on Windows does not follow the key pair block"; u035_ok=0; }
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U6: README.md has the Git Bash blocks" || failed=1

# Plan 035 U7: the notes in README.md.
u035_ok=1
printf '%s\n' "$readme" | grep -qi 'up to 15 minutes' || { echo "FAIL: 035-U7: step 6 has no Grafana note"; u035_ok=0; }
printf '%s\n' "$readme" | grep -qF 'docs/compose.md#troubleshooting-provision-postgres-gives-password-authentication-failed' || { echo "FAIL: 035-U7: step 6 has no troubleshooting link"; u035_ok=0; }
[ "$(printf '%s\n' "$readme" | grep -c 'SMOKE_UP_TIMEOUT')" -ge 2 ] || { echo "FAIL: 035-U7: README.md names SMOKE_UP_TIMEOUT fewer than 2 times"; u035_ok=0; }
# shellcheck disable=SC2016
printf '%s\n' "$readme" | grep -qF '`.gitattributes` sets LF' || { echo "FAIL: 035-U7: Windows notes have no LF rule"; u035_ok=0; }
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U7: README.md notes" || failed=1

# Plan 035 U8: docs/compose.md has the troubleshooting section and the Git Bash key pair form.
u035_ok=1
compose_doc="$(tr -d '\r' < "$repo_root/docs/compose.md")"
# shellcheck disable=SC2016
printf '%s\n' "$compose_doc" | grep -qF '### Troubleshooting: `provision-postgres` gives `password authentication failed`' || { echo "FAIL: 035-U8: no troubleshooting heading"; u035_ok=0; }
printf '%s\n' "$compose_doc" | awk '/^### Make the key pair/ {on = 1; next} /^### / {on = 0} on {print}' | grep -qF 'MSYS_NO_PATHCONV=1 docker run' || { echo "FAIL: 035-U8: Make the key pair has no Git Bash form"; u035_ok=0; }
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U8: docs/compose.md troubleshooting and key pair form" || failed=1

if [ "$failed" -ne 0 ]; then
  exit 1
fi
echo "check-compose-cases: all cases passed"
