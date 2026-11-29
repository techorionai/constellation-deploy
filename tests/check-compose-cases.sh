#!/usr/bin/env bash
# Negative cases of scripts/check-compose.sh.
#
# Each case is a folder in tests/fixtures/check-compose/. The folder has the files that
# the check reads (compose.yaml, .env.example, .gitignore) with one defect, and a file
# expect.txt. The script copies the case to a temporary folder outside the repository and
# runs the check on the copy. The case passes if:
#   - expect.txt is "PASS" and the exit code is 0, or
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
  expect="$(cat "$case_dir/expect.txt")"
  if [ "$expect" = "PASS" ]; then
    if [ "$code" -eq 0 ]; then
      echo "ok: $name"
    else
      echo "FAIL: $name: expected exit code 0, got $code"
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
    EMAIL_CLIENT_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k \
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
    EMAIL_CLIENT_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k \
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
  EMAIL_CLIENT_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k \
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

# Default max_connections: an env file with no POSTGRES_MAX_CONNECTIONS gives the default max_connections=300.
tmp="$(mktemp -d)"
grep -v '^POSTGRES_MAX_CONNECTIONS=' "$repo_root/tests/smoke.env" > "$tmp/env"
if (cd "$repo_root" && CONSTELLATION_ENV_FILE="$tmp/env" \
  HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k \
  EMAIL_CLIENT_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k \
  docker compose --env-file "$tmp/env" config 2>&1) | grep -qF 'max_connections=300'; then
  echo "ok: default max_connections"
else
  echo "FAIL: default max_connections: the default of POSTGRES_MAX_CONNECTIONS is not 300"
  failed=1
fi
rm -rf "$tmp"
tmp=""

if [ "$failed" -ne 0 ]; then
  exit 1
fi
echo "check-compose-cases: all cases passed"
