#!/usr/bin/env bash
# Negative cases of scripts/check-compose.sh.
#
# Each case is a folder in tests/fixtures/check-compose/. The folder has the files that
# the check reads (compose.yaml, .env.example, .gitignore) with one defect, and a file
# expect.txt. The script copies the case to a temporary folder outside the repository and
# runs the check on the copy. The case passes if:
#   - the first line of expect.txt is "PASS", the exit code is 0, and the output has each other line of
#     expect.txt, or
#   - the exit code is 1 and the output has each line of expect.txt. A line of expect.txt that starts
#     with "NOT: " is different. The output must not have the text after "NOT: ".
#
# The case "script-crlf" has no shell file in Git. The script writes one with CRLF line
# endings into the temporary copy. A CRLF shell file in Git would stop the shell lint.
# The printf texts and the awk programs of the Markdown checks have backticks and dollar signs in single quotes.
# shellcheck disable=SC2016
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
    grep -v '^NOT: ' "$case_dir/expect.txt" > "$tmp/.expect-present" || true
    grep '^NOT: ' "$case_dir/expect.txt" | sed 's/^NOT: //' > "$tmp/.expect-absent" || true
    absent_ok=1
    if [ -s "$tmp/.expect-absent" ] && printf '%s\n' "$output" | grep -qF -f "$tmp/.expect-absent"; then
      absent_ok=0
    fi
    if [ "$code" -eq 1 ] && [ "$absent_ok" -eq 1 ] && printf '%s\n' "$output" | grep -qF -f "$tmp/.expect-present"; then
      echo "ok: $name"
    else
      echo "FAIL: $name: expected exit code 1, the text of expect.txt, and none of the NOT: text, got $code"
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

# Plan 041 U1 and U2: IDENTITY_VALKEY_CALL_TIMEOUT. Not set: the default 5s. Set: the value.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
u41_ok=1
printf '%s
' "$(email_config "$tmp/env")" | grep -qF 'IDENTITY_VALKEY_CALL_TIMEOUT: 5s' || { echo "FAIL: 041-U1: identity has no IDENTITY_VALKEY_CALL_TIMEOUT: 5s with the variable not set"; u41_ok=0; }
printf 'IDENTITY_VALKEY_CALL_TIMEOUT=7s
' >> "$tmp/env"
printf '%s
' "$(email_config "$tmp/env")" | grep -qF 'IDENTITY_VALKEY_CALL_TIMEOUT: 7s' || { echo "FAIL: 041-U2: identity has no IDENTITY_VALKEY_CALL_TIMEOUT: 7s with the variable set"; u41_ok=0; }
if [ "$u41_ok" -eq 1 ]; then
  echo "ok: 041-U1, 041-U2: the identity Valkey call limit has the default 5s and takes the value of the env file"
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

# Plan 035 U6: the Git Bash blocks of docs/install.md. Plan 037 decision 12 moved the text from README.md.
# The function takes the file to check. 037-U10 calls it for a fixture.
u035_u6() {
  local file="$1" text doc ok=1
  doc="$(tr -d '\r' < "$file")"
  # shellcheck disable=SC2016
  for text in 'MSYS_NO_PATHCONV=1 docker compose exec identity /identity setup-link' \
    'MSYS_NO_PATHCONV=1 docker compose exec identity /identity assign-role ' \
    'MSYS_NO_PATHCONV=1 docker compose exec identity /identity invite ' \
    'MSYS_NO_PATHCONV=1 docker run --rm --user "$(id -u)" -v "$(cygpath -m "$PWD")/backup-keys:/out"'; do
    printf '%s\n' "$doc" | grep -qF "$text" || { echo "FAIL: 035-U6: docs/install.md has no line with: $text"; ok=0; }
    # The label is in the 4 lines before the command: label, empty line, fence, command.
    printf '%s\n' "$doc" | grep -B4 -F "$text" | grep -qF 'Git Bash on Windows' || { echo "FAIL: 035-U6: no Git Bash label before: $text"; ok=0; }
  done
  # The secrets block has no keygen. The label follows the normal key pair block directly.
  printf '%s\n' "$doc" | awk '/openssl rand -base64 48 > secrets\/helpdesk-webform-key/ {on = 1} on && /^```$/ {exit} on {print}' | grep -q 'keygen' \
    && { echo "FAIL: 035-U6: the secrets block has keygen"; ok=0; }
  printf '%s\n' "$doc" | grep -A3 'keygen --out /out/backup.agekey' | grep -qF 'Git Bash on Windows' \
    || { echo "FAIL: 035-U6: the label Git Bash on Windows does not follow the key pair block"; ok=0; }
  [ "$ok" -eq 1 ]
}
u035_u6 "$repo_root/docs/install.md" && echo "ok: 035-U6: docs/install.md has the Git Bash blocks" || failed=1

# Plan 035 U7: the notes in docs/install.md and the SMOKE_UP_TIMEOUT count (plan 037 decision 12).
u035_ok=1
readme="$(tr -d '\r' < "$repo_root/docs/install.md")"
printf '%s\n' "$readme" | grep -qi 'up to 15 minutes' || { echo "FAIL: 035-U7: step 6 has no Grafana note"; u035_ok=0; }
printf '%s\n' "$readme" | grep -qF 'operations.md#troubleshooting-provision-postgres-gives-password-authentication-failed' || { echo "FAIL: 035-U7: step 6 has no troubleshooting link"; u035_ok=0; }
[ "$(printf '%s\n' "$readme" | grep -c 'SMOKE_UP_TIMEOUT')" -ge 1 ] || { echo "FAIL: 035-U7: docs/install.md names SMOKE_UP_TIMEOUT fewer than 1 time"; u035_ok=0; }
[ "$(tr -d '\r' < "$repo_root/README.md" | awk '/^## Tests/ {on = 1; next} /^## / {on = 0} on {print}' | grep -c 'SMOKE_UP_TIMEOUT')" -ge 1 ] || { echo "FAIL: 035-U7: the section Tests of README.md does not name SMOKE_UP_TIMEOUT"; u035_ok=0; }
# shellcheck disable=SC2016
printf '%s\n' "$readme" | grep -qF '`.gitattributes` sets LF' || { echo "FAIL: 035-U7: Windows notes have no LF rule"; u035_ok=0; }
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U7: docs/install.md notes" || failed=1

# Plan 035 U8: docs/operations.md has the troubleshooting section and the Git Bash key pair form.
u035_ok=1
compose_doc="$(tr -d '\r' < "$repo_root/docs/operations.md")"
# shellcheck disable=SC2016
printf '%s\n' "$compose_doc" | grep -qF '### Troubleshooting: `provision-postgres` gives `password authentication failed`' || { echo "FAIL: 035-U8: no troubleshooting heading"; u035_ok=0; }
printf '%s\n' "$compose_doc" | awk '/^### Make the key pair/ {on = 1; next} /^### / {on = 0} on {print}' | grep -qF 'MSYS_NO_PATHCONV=1 docker run' || { echo "FAIL: 035-U8: Make the key pair has no Git Bash form"; u035_ok=0; }
[ "$u035_ok" -eq 1 ] && echo "ok: 035-U8: docs/operations.md troubleshooting and key pair form" || failed=1

# Plan 036: checks of the Markdown pages.
# slug_awk is the GitHub rule for the anchor of a heading: lower case, delete each character that
# is not a letter, a digit, a space, a hyphen, or an underscore, and change each space to a hyphen.
# A second heading with the same slug gets -1, a third gets -2, and so on.
# The rule keeps non-ASCII letters, as GitHub does. It deletes only ASCII punctuation.
# It changes only ASCII capital letters to lower case, because tolower is not safe for UTF-8 bytes
# in each locale. A heading with a non-ASCII capital letter gets a wrong slug.
# Limits of the link parser: it reads only inline links, [text](target). It does not read
# reference-style links, <...> targets, or targets that contain a closing parenthesis.
# Markup in a heading, for example a link, is part of the slug text. A page that uses one of
# these forms is not checked.

# md_links <root> <toc>: 036-U1 and 036-U2. It examines README.md and docs/*.md in <root>.
# <toc> is 1 to also check the "## Contents" section of each page in docs/ except compose.md.
md_links() {
  (
    cd "$1" || exit 1
    files=()
    [ -f README.md ] && files+=(README.md)
    for f in docs/*.md; do [ -f "$f" ] && files+=("$f"); done
    awk -v toc="$2" '
      function slug(h,   t, k) {
        t = h
        for (k = 1; k <= 26; k++) gsub(substr("ABCDEFGHIJKLMNOPQRSTUVWXYZ", k, 1), substr("abcdefghijklmnopqrstuvwxyz", k, 1), t)
        gsub(/[]!"#$%&\047()*+,.\/:;<=>?@[\^`{|}~]/, "", t)
        gsub(/ /, "-", t)
        return t
      }
      function norm(p,   n, parts, i, out, k) {
        n = split(p, parts, "/")
        k = 0
        for (i = 1; i <= n; i++) {
          if (parts[i] == "." || parts[i] == "") continue
          if (parts[i] == "..") { k--; continue }
          out[++k] = parts[i]
        }
        p = ""
        for (i = 1; i <= k; i++) p = p (i > 1 ? "/" : "") out[i]
        return p
      }
      function exists(p) {
        if (!(p in seen)) seen[p] = (system("[ -e \"" p "\" ]") == 0)
        return seen[p]
      }
      { sub(/\r$/, "") }
      FNR == 1 { fence = 0; incontents = 0; nfile++; files[nfile] = FILENAME }
      /^[ \t]*```/ { fence = !fence; next }
      fence { next }
      /^#+[ \t]/ {
        h = $0
        match(h, /^#+/)
        lvl = RLENGTH
        sub(/^#+[ \t]+/, "", h)
        sub(/[ \t]+$/, "", h)
        s = slug(h)
        c = cnt[FILENAME SUBSEP s]++
        a = (c == 0) ? s : s "-" c
        anchor[FILENAME SUBSEP a] = 1
        incontents = (lvl == 2 && h == "Contents")
        if (lvl == 2) { nh2[FILENAME]++; if (nh2[FILENAME] == 1) first2[FILENAME] = h }
        if ((lvl == 2 || lvl == 3) && h != "Contents") { nhead[FILENAME]++; hs[FILENAME, nhead[FILENAME]] = a; ht[FILENAME, nhead[FILENAME]] = h }
        next
      }
      {
        line = $0
        gsub(/`[^`]*`/, "", line)
        while (match(line, /\]\([^)]*\)/)) {
          tgt = substr(line, RSTART + 2, RLENGTH - 3)
          line = substr(line, RSTART + RLENGTH)
          if (tgt ~ /^(https?:|mailto:)/) continue
          nl++
          lf[nl] = FILENAME; ll[nl] = FNR; lt[nl] = tgt
          if (incontents && tgt ~ /^#/) toclink[FILENAME SUBSEP substr(tgt, 2)] = 1
        }
      }
      END {
        bad = 0
        for (i = 1; i <= nl; i++) {
          tgt = lt[i]; p = tgt; an = ""
          k = index(tgt, "#")
          if (k > 0) { p = substr(tgt, 1, k - 1); an = substr(tgt, k + 1) }
          if (p == "") target = lf[i]
          else {
            d = lf[i]
            if (sub(/\/[^\/]*$/, "", d) == 0) d = ""
            target = norm((d == "" ? "" : d "/") p)
          }
          if (!exists(target)) { print "FAIL: 036-U1: " lf[i] ":" ll[i] ": the file does not exist: " tgt; bad = 1; continue }
          if (an != "" && target ~ /\.md$/) {
            if (!((target SUBSEP an) in anchor)) { print "FAIL: 036-U1: " lf[i] ":" ll[i] ": no heading has the anchor: " tgt; bad = 1 }
          }
        }
        if (toc == 1) {
          for (i = 1; i <= nfile; i++) {
            f = files[i]
            if (f !~ /^docs\// || f == "docs/compose.md") continue
            if (first2[f] != "Contents") { print "FAIL: 036-U2: " f ": the first ## heading is not Contents"; bad = 1 }
            for (j = 1; j <= nhead[f]; j++)
              if (!((f SUBSEP hs[f, j]) in toclink)) { print "FAIL: 036-U2: " f ": Contents has no link to: " ht[f, j]; bad = 1 }
          }
        }
        exit bad
      }
    ' "${files[@]}"
  )
}

# md_upgrade_order <file>: 036-U11.
md_upgrade_order() {
  tr -d '\r' < "$1" | awk '
    function ver(v,   a) { split(v, a, "."); return a[1] * 1000000 + a[2] * 1000 + a[3] }
    /^[ \t]*```/ { fence = !fence; next }
    fence { next }
    /^## / {
      h = substr($0, 4)
      if (prev == "Upgrade from v0.17.x to v0.18.0" && h != "Upgrade to the helpdesk UI") { print "FAIL: 036-U11: the helpdesk UI section is not after Upgrade from v0.17.x to v0.18.0"; bad = 1 }
      if (h == "Upgrade to the helpdesk UI") {
        if (prev != "Upgrade from v0.17.x to v0.18.0") { print "FAIL: 036-U11: the helpdesk UI section is not after Upgrade from v0.17.x to v0.18.0"; bad = 1 }
        t = ver("0.17.0")
      } else if (h ~ /^Upgrade from .* to v[0-9]+\.[0-9]+\.[0-9]+$/) {
        t = h; sub(/^.* to v/, "", t); t = ver(t)
      } else { prev = h; next }
      if (seen && t >= last) { print "FAIL: 036-U11: not in descending order at: " h; bad = 1 }
      seen = 1; last = t; prev = h
    }
    END { exit bad }
  '
}

# md_section_links <root>: 036-U12. A quoted name after see, See, in, of, or section that is a heading
# of a different page needs a link to that page on the same line.
md_section_links() {
  (
    cd "$1" || exit 1
    files=()
    for f in docs/*.md; do [ -f "$f" ] && files+=("$f"); done
    awk '
      { sub(/\r$/, "") }
      /^[ \t]*```/ { fence = !fence; next }
      fence { next }
      /^#+[ \t]/ { h = $0; sub(/^#+[ \t]+/, "", h); page[h] = FILENAME; next }
      { n++; lf[n] = FILENAME; ll[n] = FNR; tx[n] = $0 }
      END {
        bad = 0
        for (i = 1; i <= n; i++) {
          s = tx[i]
          while (match(s, /(^|[^A-Za-z])(see|See|in|of|section) "[^"]*"/)) {
            m = substr(s, RSTART, RLENGTH)
            s = substr(s, RSTART + RLENGTH)
            q = m; sub(/^[^"]*"/, "", q); sub(/"$/, "", q)
            if ((q in page) && page[q] != lf[i]) {
              pg = page[q]; sub(/^docs\//, "", pg)
              if (index(tx[i], "](" pg "#") == 0) { print "FAIL: 036-U12: " lf[i] ":" ll[i] ": no link to " pg " for the section: " q; bad = 1 }
            }
          }
        }
        exit bad
      }
    ' "${files[@]}"
  )
}

# Plan 036 U1: the links and the anchors are valid. Each error case makes the check fail.
u036_ok=1
md_links "$repo_root" 0 || u036_ok=0
fx="$(mktemp -d)"
tmp="$fx"
mkdir -p "$fx/ok/docs"
printf '# Title\n\nSee [a](docs/a.md#same-1), [b](docs/a.md#code-title), [c](docs/a.md#café), and [d](docs/).\n\n```sh\n# Hidden\n[x](missing.md)\n```\n' > "$fx/ok/README.md"
printf '# A\n\n## Same\n\n## Same\n\n## Code `title`\n\n## Café\n\n[back](../README.md#title)\n' > "$fx/ok/docs/a.md"
md_links "$fx/ok" 0 > /dev/null || { echo "FAIL: 036-U1: the valid fixture fails"; u036_ok=0; }
i=0
for bad_link in 'docs/missing.md' 'docs/a.md#nothing' 'docs/a.md#same-2' 'docs/a.md#hidden'; do
  i=$((i + 1))
  mkdir -p "$fx/bad$i/docs"
  printf '# Title\n\n[x](%s)\n' "$bad_link" > "$fx/bad$i/README.md"
  printf '# A\n\n## Same\n\n## Same\n\n```sh\n# Hidden\n```\n' > "$fx/bad$i/docs/a.md"
  out="$(md_links "$fx/bad$i" 0)" && { echo "FAIL: 036-U1: no failure for the link: $bad_link"; u036_ok=0; }
  printf '%s\n' "$out" | grep -q 'FAIL' || { echo "FAIL: 036-U1: no FAIL line for the link: $bad_link"; u036_ok=0; }
done
rm -rf "$fx"
tmp=""
[ "$u036_ok" -eq 1 ] && echo "ok: 036-U1: the links and the anchors are valid" || failed=1

# Plan 036 U2: each page has Contents with a link to each ## and ### heading. A fixture with a missing link fails.
u036_ok=1
md_links "$repo_root" 1 > /dev/null || { md_links "$repo_root" 1; u036_ok=0; }
fx="$(mktemp -d)"
tmp="$fx"
mkdir -p "$fx/docs"
printf '# A\n\n## Contents\n\n- [One](#one)\n\n## One\n\n## Two\n' > "$fx/docs/a.md"
out="$(md_links "$fx" 1)" && { echo "FAIL: 036-U2: no failure for a missing contents link"; u036_ok=0; }
printf '%s\n' "$out" | grep -q 'FAIL: 036-U2' || { echo "FAIL: 036-U2: no FAIL line for a missing contents link"; u036_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u036_ok" -eq 1 ] && echo "ok: 036-U2: each page has Contents with all links" || failed=1

# Plan 036 U3: no COMPOSE_FILE with a colon between two file names.
u036_ok=1
if grep -nE 'COMPOSE_FILE=[A-Za-z0-9_./-]+\.ya?ml:' "$repo_root/README.md" "$repo_root"/docs/*.md "$repo_root/.env.example" "$repo_root"/compose*.yaml; then
  echo "FAIL: 036-U3: COMPOSE_FILE has a colon between two file names"; u036_ok=0
fi
[ "$u036_ok" -eq 1 ] && echo "ok: 036-U3: no COMPOSE_FILE with a colon" || failed=1

# Plan 036 U4: each page that a comment names exists. No comment points into the index page.
u036_ok=1
while IFS= read -r page; do
  [ -f "$repo_root/$page" ] || { echo "FAIL: 036-U4: a comment names a page that does not exist: $page"; u036_ok=0; }
done < <(cd "$repo_root" && grep -rhoE 'docs/[A-Za-z0-9_-]+\.md' README.md .env.example compose*.yaml config scripts | sort -u)
if (cd "$repo_root" && grep -rn 'docs/compose\.md' .env.example compose*.yaml config scripts); then
  echo "FAIL: 036-U4: a comment names docs/compose.md"; u036_ok=0
fi
# readme_names_section <file>: succeeds if a line has docs/compose.md and a quoted name.
readme_names_section() {
  tr -d '\r' < "$1" | grep -nE 'docs/compose\.md.*"[^"]+"|"[^"]+".*docs/compose\.md'
}
if readme_names_section "$repo_root/README.md"; then
  echo "FAIL: 036-U4: README.md names docs/compose.md with a section name"; u036_ok=0
fi
fx="$(mktemp -d)"
tmp="$fx"
for bad_line in 'See the "Backup" section in docs/compose.md.' 'In docs/compose.md, see "upgrade steps".' 'The "Section" is in docs/compose.md.'; do
  printf '%s\n' "$bad_line" > "$fx/README.md"
  readme_names_section "$fx/README.md" > /dev/null || { echo "FAIL: 036-U4: no failure for the line: $bad_line"; u036_ok=0; }
done
printf 'See the [Docker Compose docs](docs/compose.md).\n' > "$fx/README.md"
readme_names_section "$fx/README.md" > /dev/null && { echo "FAIL: 036-U4: a line with no section name fails"; u036_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u036_ok" -eq 1 ] && echo "ok: 036-U4: the pages that comments name exist" || failed=1

# Plan 036 U5: the index page has a link to each other page.
u036_ok=1
for page in "$repo_root"/docs/*.md; do
  base="$(basename "$page")"
  [ "$base" = "compose.md" ] && continue
  tr -d '\r' < "$repo_root/docs/compose.md" | grep -qF "]($base" || { echo "FAIL: 036-U5: docs/compose.md has no link to $base"; u036_ok=0; }
done
[ "$u036_ok" -eq 1 ] && echo "ok: 036-U5: the index page links to each page" || failed=1

# Plan 036 U11: the upgrade sections are in order. A fixture with the wrong order fails.
u036_ok=1
md_upgrade_order "$repo_root/docs/upgrades.md" || u036_ok=0
fx="$(mktemp -d)"
tmp="$fx"
printf '## Upgrade\n\n## Upgrade from v0.9.0 to v0.10.0\n\n## Upgrade from v0.8.0 to v0.9.0\n\n## Upgrade from v0.10.0 to v0.11.0\n' > "$fx/up.md"
out="$(md_upgrade_order "$fx/up.md")" && { echo "FAIL: 036-U11: no failure for sections in the wrong order"; u036_ok=0; }
printf '%s\n' "$out" | grep -q 'FAIL: 036-U11' || { echo "FAIL: 036-U11: no FAIL line for the wrong order"; u036_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u036_ok" -eq 1 ] && echo "ok: 036-U11: the upgrade sections are in order" || failed=1

# Plan 036 U12: a section reference to a different page has a link.
u036_ok=1
md_section_links "$repo_root" || u036_ok=0
fx="$(mktemp -d)"
tmp="$fx"
mkdir -p "$fx/docs"
printf '# A\n\n## Contents\n\nSee "Beta" for more.\n' > "$fx/docs/a.md"
printf '# B\n\n## Beta\n' > "$fx/docs/b.md"
out="$(md_section_links "$fx")" && { echo "FAIL: 036-U12: no failure for a reference with no link"; u036_ok=0; }
printf '%s\n' "$out" | grep -q 'FAIL: 036-U12' || { echo "FAIL: 036-U12: no FAIL line for a reference with no link"; u036_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u036_ok" -eq 1 ] && echo "ok: 036-U12: each cross-page section reference has a link" || failed=1

# Plan 036 U13: the step reference, the links with a tag, and the names of other repositories.
u036_ok=1
# shellcheck disable=SC2016
if grep -nF '"Add a service", step 5' "$repo_root"/docs/*.md; then
  echo "FAIL: 036-U13: a page has the old step 5 reference"; u036_ok=0
fi
tr -d '\r' < "$repo_root/docs/operations.md" | grep -qF 'clients.md#add-a-service' || { echo "FAIL: 036-U13: operations.md has no link to clients.md#add-a-service"; u036_ok=0; }
tr -d '\r' < "$repo_root/docs/operations.md" | grep -qF 'step 6' || { echo "FAIL: 036-U13: operations.md has no text step 6"; u036_ok=0; }
if grep -nE 'github\.com/techorionai/[^/ )]+/(blob|tree)/main/' "$repo_root/README.md" "$repo_root"/docs/*.md; then
  echo "FAIL: 036-U13: a link points to the branch main"; u036_ok=0
fi
for f in "$repo_root/README.md" "$repo_root"/docs/*.md; do
  tr -d '\r' < "$f" | awk '
    /^[ \t]*```/ { fence = !fence; next }
    fence { next }
    {
      line = $0
      gsub(/\[[^]]*\]\([^)]*\)/, "", line)
      gsub(/ghcr\.io\/techorionai\/constellation-[a-z-]+/, "", line)
      if (line ~ /techorionai\/constellation-/) { print FILENAME ":" FNR ": " line; bad = 1 }
    }
    END { exit bad }
  ' || { echo "FAIL: 036-U13: $f names a repository with no link"; u036_ok=0; }
done
[ "$u036_ok" -eq 1 ] && echo "ok: 036-U13: step reference and repository links" || failed=1

# Plan 037: the one install procedure, its checks and troubleshooting, the names table, and one command form.
# install_steps <file>: 037-U2. Each "### Step" section has exactly one line that starts with "You should see:".
# A section ends at the next heading. Lines in fenced code blocks are not read.
install_steps() {
  tr -d '\r' < "$1" | awk '
    /^```/ { fence = !fence; next }
    fence { next }
    /^#+ / {
      if (inst) { if (cnt != 1) { print "FAIL: 037-U2: " name ": " cnt " lines that start with You should see:"; bad = 1 } }
      inst = ($0 ~ /^### Step /); name = $0; cnt = 0; if (inst) steps++
      next
    }
    inst && /^You should see:/ { cnt++ }
    END {
      if (inst && cnt != 1) { print "FAIL: 037-U2: " name ": " cnt " lines that start with You should see:"; bad = 1 }
      if (steps < 14) { print "FAIL: 037-U2: fewer than 14 Step headings"; bad = 1 }
      exit bad
    }'
}

# install_keys <file>: 037-U3. Each key is in a row of the table in the section Troubleshooting.
install_keys() {
  local key section
  section="$(tr -d '\r' < "$1" | awk '/^## Troubleshooting/ {on = 1; next} /^## / {on = 0} on && /^\|/ {print}')"
  for key in 'unhealthy' 'change-me' 'chown' 'redirect_uri' 'sender_not_allowed' 'identity-clients.yaml' 'port is already allocated' 'password authentication failed' 'Grafana' 'GRAFANA_ADMIN_PASSWORD' 'sender-rules' 'invite' 'No help desk role'; do
    printf '%s\n' "$section" | grep -qF "$key" || { echo "FAIL: 037-U3: no table row has the key: $key"; return 1; }
  done
}

# command_forms <root>: 037-U7. No code block line starts with a bare service command, and no inline code span
# is a bare service command with a command name.
command_forms() {
  local f bad=0
  for f in "$1/README.md" "$1"/docs/*.md; do
    tr -d '\r' < "$f" | awk -v F="$f" '
      /^[ \t]*```/ { fence = !fence; next }
      fence {
        line = $0; sub(/^[ \t]+/, "", line)
        if (line ~ /^\/?(identity|email|helpdesk|pager|events|audit) [a-z]/) { print "FAIL: 037-U7: " F ":" FNR ": " line; bad = 1 }
        next
      }
      {
        line = $0
        while (match(line, /`(identity|email|helpdesk|pager|events|audit) [a-z][a-z-]*[^`]*`/)) {
          print "FAIL: 037-U7: " F ":" FNR ": " substr(line, RSTART, RLENGTH); bad = 1
          line = substr(line, RSTART + RLENGTH)
        }
      }
      END { exit bad }' || bad=1
  done
  return "$bad"
}

# git_bash_forms <root>: 037-U8. A code block with docker compose exec <service> /<service> needs the
# MSYS_NO_PATHCONV=1 form or a link to the Git Bash note in the same section.
git_bash_forms() {
  local f bad=0
  for f in "$1/README.md" "$1"/docs/*.md; do
    tr -d '\r' < "$f" | awk -v F="$f" '
      function close_section() {
        if (need && !ok) { print "FAIL: 037-U8: " F ": the section of line " first " has no Git Bash form or link"; bad = 1 }
        need = 0; ok = 0
      }
      /^[ \t]*```/ { fence = !fence; next }
      fence && /docker compose (exec|run)[^`]* \/[a-z]+ / { if (!need) first = FNR; need = 1 }
      /MSYS_NO_PATHCONV=1/ || /install\.md#windows-notes/ { ok = 1 }
      !fence && /^#+ / { close_section() }
      END { close_section(); exit bad }' || bad=1
  done
  return "$bad"
}

# u037_services <override files or empty>: the services of docker compose config, one for each line.
u037_services() {
  (
    cd "$repo_root" || exit 1
    args=(--env-file .env.example -f compose.yaml)
    for file in $1; do args+=(-f "$file"); done
    CONSTELLATION_ENV_FILE=.env.example BACKUP_AGE_IDENTITY_FILE=./k HELPDESK_WEBFORM_KEY_FILE=./k \
      BACKUP_S3_BUCKET=bucket BACKUP_S3_ACCESS_KEY_ID_FILE=./k BACKUP_S3_SECRET_ACCESS_KEY_FILE=./k \
      EVENTS_SECRETS_PREVIOUS_KEYS_FILE=./k \
      docker compose "${args[@]}" --profile '*' config --services
  )
}

# 037-U1: step 0 clones the repository and checks out a tag. 037-U9: it names the checked-out tag.
u037_ok=1
install_doc="$(tr -d '\r' < "$repo_root/docs/install.md")"
step0="$(printf '%s\n' "$install_doc" | awk '/^### Step 0\./ {on = 1; next} /^#+ / {on = 0} on {print}')"
printf '%s\n' "$step0" | grep -qF 'git clone https://github.com/techorionai/constellation-deploy.git' || { echo "FAIL: 037-U1: step 0 has no git clone line"; u037_ok=0; }
printf '%s\n' "$step0" | grep -qF 'git checkout v' || { echo "FAIL: 037-U1: step 0 has no git checkout v line"; u037_ok=0; }
printf '%s\n' "$step0" | grep -qF 'checked-out tag' || { echo "FAIL: 037-U9: step 0 has no text checked-out tag"; u037_ok=0; }
[ "$u037_ok" -eq 1 ] && echo "ok: 037-U1, 037-U9: step 0 clones and checks out a tag" || failed=1

# 037-U2: one You should see line for each step. A fixture with 2 lines in one step fails.
u037_ok=1
install_steps "$repo_root/docs/install.md" || u037_ok=0
fx="$(mktemp -d)"
tmp="$fx"
{ for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13; do printf '### Step %s. A\n\nYou should see: x\n\n' "$i"; done; printf '### Step 14. B\n\nYou should see: x\n\nYou should see: y\n'; } > "$fx/a.md"
out="$(install_steps "$fx/a.md")" && { echo "FAIL: 037-U2: no failure for a step with 2 lines"; u037_ok=0; }
printf '%s\n' "$out" | grep -q 'FAIL: 037-U2' || { echo "FAIL: 037-U2: no FAIL line for a step with 2 lines"; u037_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u037_ok" -eq 1 ] && echo "ok: 037-U2: each step has one You should see line" || failed=1

# 037-U3: the troubleshooting table has a row for each key.
u037_ok=1
install_keys "$repo_root/docs/install.md" || u037_ok=0
fx="$(mktemp -d)"
tmp="$fx"
printf '## Troubleshooting\n\n| a | b | c |\n| - | - | - |\n| unhealthy | x | y |\n' > "$fx/a.md"
install_keys "$fx/a.md" > /dev/null && { echo "FAIL: 037-U3: no failure for a table with missing keys"; u037_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u037_ok" -eq 1 ] && echo "ok: 037-U3: the troubleshooting table has the keys" || failed=1

# 037-U4: the README links to the procedure and has no docker compose up line in a code block.
u037_ok=1
readme_text="$(tr -d '\r' < "$repo_root/README.md")"
printf '%s\n' "$readme_text" | grep -qF '](docs/install.md' || { echo "FAIL: 037-U4: README.md has no link to docs/install.md"; u037_ok=0; }
printf '%s\n' "$readme_text" | awk '/^[ \t]*```/ {fence = !fence; next} fence && /docker compose.* up/ {print}' | grep -q . \
  && { echo "FAIL: 037-U4: README.md has a docker compose up line in a code block"; u037_ok=0; }
[ "$u037_ok" -eq 1 ] && echo "ok: 037-U4: README.md has one procedure only" || failed=1

# 037-U5: each service has a row in the Services table of README.md. webhook-receiver has no row.
u037_ok=1
if command -v docker > /dev/null 2>&1; then
  rows="$(printf '%s\n' "$readme_text" | awk '/^## Services/ {on = 1; next} /^## / {on = 0} on && /^\| `/ {print}')"
  for override in "" compose.backup-restore.yaml "compose.backup-s3.yaml compose.backup-restore.yaml compose.backup-restore-s3.yaml" compose.backup-s3.yaml compose.events-rotation.yaml compose.ses.yaml compose.webform.yaml; do
    if ! services="$(u037_services "$override" 2>&1)"; then
      echo "FAIL: 037-U5: docker compose config failed for: ${override:-compose.yaml}: $services"; u037_ok=0; continue
    fi
    while IFS= read -r svc; do
      [ "$svc" = "webhook-receiver" ] && continue
      printf '%s\n' "$rows" | grep -qF "| \`$svc\` |" || { echo "FAIL: 037-U5: no row in the Services table for: $svc"; u037_ok=0; }
    done <<< "$services"
  done
  printf '%s\n' "$rows" | grep -qF '| `backup-restore` |' || { echo "FAIL: 037-U5: no row for backup-restore"; u037_ok=0; }
  printf '%s\n' "$rows" | grep -qF '| `webhook-receiver` |' && { echo "FAIL: 037-U5: a row for webhook-receiver"; u037_ok=0; }
  [ "$u037_ok" -eq 1 ] && echo "ok: 037-U5: each service has a row in the Services table" || failed=1
else
  echo "skip: 037-U5: docker is not available"
fi

# 037-U6: each mapped variable of the environment of a service has a row in the Names table.
u037_ok=1
names="$(tr -d '\r' < "$repo_root/docs/configuration.md" | awk '/^## Names/ {on = 1; next} /^## / {on = 0} on {print}')"
while IFS=$'\t' read -r var key; do
  [ -n "$var" ] || continue
  printf '%s\n' "$names" | grep -qF "| \`$var\` | \`$key\`" || { echo "FAIL: 037-U6: no row in the Names table for $var and $key"; u037_ok=0; }
done < <(cd "$repo_root" && for f in compose.yaml compose.*.yaml; do awk '
  /^services:/ { ins = 1; next }
  /^[a-z]/ { ins = 0 }
  ins && /^    environment:/ { env = 1; next }
  ins && /^    [a-z_]+:/ { env = 0 }
  ins && env && /^      [A-Z_0-9]+: / {
    key = $1; sub(/:$/, "", key); s = $0; sub(/^[^:]+: */, "", s)
    while (match(s, /\$\{[A-Z_0-9]+/)) { v = substr(s, RSTART + 2, RLENGTH - 2); s = substr(s, RSTART + RLENGTH); if (v != key) print v "\t" key }
  }' "$f"; done | sort -u)
printf '%s\n' "$names" | grep -F 'IDENTITY_CLIENTS_PATH' | grep -qF 'IDENTITY_CLIENTS_FILE' || { echo "FAIL: 037-U6: the Names section has no note with IDENTITY_CLIENTS_PATH and IDENTITY_CLIENTS_FILE"; u037_ok=0; }
[ "$u037_ok" -eq 1 ] && echo "ok: 037-U6: the Names table has each mapped variable" || failed=1

# 037-U7: one command form. A fixture with a bare form fails.
u037_ok=1
command_forms "$repo_root" || u037_ok=0
fx="$(mktemp -d)"
tmp="$fx"
mkdir -p "$fx/docs"
printf '# T\n\nRun `identity invite` now.\n' > "$fx/README.md"
: > "$fx/docs/a.md"
command_forms "$fx" > /dev/null && { echo "FAIL: 037-U7: no failure for an inline bare form"; u037_ok=0; }
printf '# T\n\n```sh\nidentity rotate-signing-keys --force\n```\n' > "$fx/README.md"
command_forms "$fx" > /dev/null && { echo "FAIL: 037-U7: no failure for a block with a bare form"; u037_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u037_ok" -eq 1 ] && echo "ok: 037-U7: one command form" || failed=1

# 037-U8: each exec block has the Git Bash form or a link. A fixture with no form fails.
u037_ok=1
git_bash_forms "$repo_root" || u037_ok=0
fx="$(mktemp -d)"
tmp="$fx"
mkdir -p "$fx/docs"
printf '# T\n\n```sh\ndocker compose exec identity /identity setup-link\n```\n' > "$fx/README.md"
: > "$fx/docs/a.md"
git_bash_forms "$fx" > /dev/null && { echo "FAIL: 037-U8: no failure for a block with no Git Bash form"; u037_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u037_ok" -eq 1 ] && echo "ok: 037-U8: the exec blocks have the Git Bash form or a link" || failed=1

# 037-U10: 035-U6 fails on a copy of docs/install.md with keygen in the secrets block.
u037_ok=1
fx="$(mktemp -d)"
tmp="$fx"
tr -d '\r' < "$repo_root/docs/install.md" | sed 's|^openssl rand -base64 48 > secrets/helpdesk-webform-key$|&\nkeygen|' > "$fx/install.md"
u035_u6 "$fx/install.md" > /dev/null && { echo "FAIL: 037-U10: 035-U6 passes on the keygen fixture"; u037_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u037_ok" -eq 1 ] && echo "ok: 037-U10: 035-U6 finds keygen in the secrets block" || failed=1


# Plan 038: the first use path (TOTP or a passkey, "No help desk role") and the image tags.
# u038_section <file> <heading prefix>: the text of a section that starts at the heading and ends at the next heading.
u038_section() {
  tr -d '\r' < "$1" | awk -v P="$2" '
    /^[ \t]*```/ { fence = !fence }
    !fence && /^#+ / { on = (index($0, P) > 0 && index($0, P) <= 6); next }
    on { print }'
}

# u038_has <label> <text> <phrase>...: each phrase is in the text.
u038_has() {
  local label="$1" text="$2" p
  shift 2
  for p in "$@"; do
    printf '%s\n' "$text" | grep -qF -- "$p" || { echo "FAIL: $label: no text: $p"; return 1; }
  done
}

# u038_step7 <install.md>: 038-U1 (install.md part).
u038_step7() {
  u038_has 038-U1 "$(u038_section "$1" '### Step 7.')" 'TOTP or a passkey' 'Continue' 'passkeys page' 'two passkeys'
}

# u038_step8 <install.md>: 038-U2.
u038_step8() {
  u038_has 038-U2 "$(u038_section "$1" '### Step 8.')" 'after the admin finished step 7'
}

# u038_tags <root>: 038-U5. Each image tag and tag link of identity and helpdesk in README.md and docs/*.md
# (not docs/upgrades.md) is the version in compose.yaml.
u038_tags() {
  local root="$1" app ver f m found bad=0
  for app in identity helpdesk; do
    ver="$(tr -d '\r' < "$root/compose.yaml" | sed -n "s#^[[:space:]]*image: ghcr\.io/techorionai/constellation-$app:\([0-9][0-9.]*\)\$#\1#p" | head -n 1)"
    [ -n "$ver" ] || { echo "FAIL: 038-U5: no $app image version in compose.yaml"; return 1; }
    for f in "$root/README.md" "$root"/docs/*.md; do
      [ "$(basename "$f")" = "upgrades.md" ] && continue
      found="$(tr -d '\r' < "$f" | grep -oE "constellation-$app(:[0-9][0-9.]*|/(blob|tree)/v[0-9][0-9.]*)|$app image (is |tag is |at )?\`[0-9][0-9.]*\`" || true)"
      [ -n "$found" ] || continue
      while IFS= read -r m; do
        case "$m" in
          *":$ver" | *"/v$ver" | *"\`$ver\`") ;;
          *) echo "FAIL: 038-U5: $f: $m is not the version $ver of compose.yaml"; bad=1 ;;
        esac
      done <<< "$found"
    done
  done
  return "$bad"
}

# 038-U1: step 7 and the First admin section name TOTP or a passkey. Two fixtures fail.
u038_ok=1
u038_step7 "$repo_root/docs/install.md" || u038_ok=0
u038_has 038-U1 "$(u038_section "$repo_root/docs/identity.md" '### First admin')" 'TOTP or a passkey' 'two passkeys' || u038_ok=0
fx="$(mktemp -d)"
tmp="$fx"
printf '### Step 7. Make the first admin\n\nSet up TOTP. Select Continue.\n\nYou should see: x\n' > "$fx/a.md"
u038_step7 "$fx/a.md" > /dev/null && { echo "FAIL: 038-U1: no failure for step 7 with TOTP only"; u038_ok=0; }
printf '### Step 7. Make the first admin\n\nSet up TOTP or a passkey. Register two passkeys. Select Continue.\n\nYou should see: x\n' > "$fx/b.md"
u038_step7 "$fx/b.md" > /dev/null && { echo "FAIL: 038-U1: no failure for step 7 with no passkeys page"; u038_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u038_ok" -eq 1 ] && echo "ok: 038-U1: step 7 and First admin name TOTP or a passkey" || failed=1

# 038-U2: step 8 comes after the setup of step 7. A fixture with the old condition fails.
u038_ok=1
u038_step8 "$repo_root/docs/install.md" || u038_ok=0
fx="$(mktemp -d)"
tmp="$fx"
printf '### Step 8. Give the admin a helpdesk role\n\nRun it after `helpdesk` is `healthy`.\n' > "$fx/a.md"
u038_step8 "$fx/a.md" > /dev/null && { echo "FAIL: 038-U2: no failure for the old condition of step 8"; u038_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u038_ok" -eq 1 ] && echo "ok: 038-U2: step 8 comes after step 7" || failed=1

# 038-U3: the troubleshooting table has the key "No help desk role". A fixture with no row fails.
u038_ok=1
u038_has 038-U3 "$(u038_section "$repo_root/docs/install.md" '## Troubleshooting' | grep '^|')" 'No help desk role' 'invalid_scope' || u038_ok=0
fx="$(mktemp -d)"
tmp="$fx"
printf '## Troubleshooting\n\n| a | b | c |\n| - | - | - |\n| unhealthy | x | y |\n' > "$fx/a.md"
u038_has 038-U3 "$(u038_section "$fx/a.md" '## Troubleshooting' | grep '^|')" 'No help desk role' > /dev/null && { echo "FAIL: 038-U3: no failure for a table with no row"; u038_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u038_ok" -eq 1 ] && echo "ok: 038-U3: the troubleshooting table has a row for No help desk role" || failed=1

# 038-U4: step 11 names a TOTP code or a passkey, and the ticket list.
u038_ok=1
u038_has 038-U4 "$(u038_section "$repo_root/docs/install.md" '### Step 11.')" 'TOTP code or a passkey' 'ticket list' || u038_ok=0
[ "$u038_ok" -eq 1 ] && echo "ok: 038-U4: step 11 names the second factor and the ticket list" || failed=1

# 038-U5: the image tags in the docs are the versions in compose.yaml. Two fixtures fail.
u038_ok=1
u038_tags "$repo_root" || u038_ok=0
fx="$(mktemp -d)"
tmp="$fx"
mkdir -p "$fx/docs"
printf '    image: ghcr.io/techorionai/constellation-identity:0.14.0\n    image: ghcr.io/techorionai/constellation-helpdesk:0.15.0\n' > "$fx/compose.yaml"
: > "$fx/README.md"
printf 'It uses the image `ghcr.io/techorionai/constellation-identity:0.13.0`.\n' > "$fx/docs/email.md"
u038_tags "$fx" > /dev/null && { echo "FAIL: 038-U5: no failure for an old image tag"; u038_ok=0; }
printf 'See [x](https://github.com/techorionai/constellation-helpdesk/blob/v0.14.1/docs/a.md).\n' > "$fx/docs/email.md"
u038_tags "$fx" > /dev/null && { echo "FAIL: 038-U5: no failure for an old tag link"; u038_ok=0; }
printf 'The identity image is `0.13.0`.
' > "$fx/docs/email.md"
u038_tags "$fx" > /dev/null && { echo "FAIL: 038-U5: no failure for an old tag in prose"; u038_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u038_ok" -eq 1 ] && echo "ok: 038-U5: the image tags in the docs agree with compose.yaml" || failed=1

# 038-U6: helpdesk.md describes the page No help desk role. identity.md First admin names the page You are logged in.
u038_ok=1
u038_helpdesk() {
  u038_has 038-U6 "$(tr -d '\r' < "$1")" 'No help desk role' 'install.md#step-8-give-the-admin-a-helpdesk-role' || return 1
  if tr -d '\r' < "$1" | grep -qF 'gets `invalid_scope` at the login'; then echo "FAIL: 038-U6: helpdesk.md has the old invalid_scope sentence"; return 1; fi
}
u038_helpdesk "$repo_root/docs/helpdesk.md" || u038_ok=0
u038_has 038-U6 "$(u038_section "$repo_root/docs/identity.md" '### First admin')" 'You are logged in' || u038_ok=0
fx="$(mktemp -d)"
tmp="$fx"
printf 'A user with no helpdesk role gets `invalid_scope` at the login. No help desk role. install.md#step-8-give-the-admin-a-helpdesk-role\n' > "$fx/h.md"
u038_helpdesk "$fx/h.md" > /dev/null && { echo "FAIL: 038-U6: no failure for the old sentence"; u038_ok=0; }
printf '### First admin\n\nSet up TOTP or a passkey.\n' > "$fx/i.md"
u038_has 038-U6 "$(u038_section "$fx/i.md" '### First admin')" 'You are logged in' > /dev/null && { echo "FAIL: 038-U6: no failure for First admin with no You are logged in"; u038_ok=0; }
rm -rf "$fx"
tmp=""
[ "$u038_ok" -eq 1 ] && echo "ok: 038-U6: helpdesk.md and identity.md describe the first use pages" || failed=1

if [ "$failed" -ne 0 ]; then
  exit 1
fi
echo "check-compose-cases: all cases passed"
