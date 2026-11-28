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
  (cd "$repo_root" &&     HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k     EMAIL_CLIENT_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k     docker compose --env-file "$1" config 2>&1)
}

# Plan 016 U1: the configuration selects the provider. An env file with no SMTP variable does not stop
# docker compose config when EMAIL_PROVIDER=ses. An env file with no SES variable does not stop it when
# EMAIL_PROVIDER=smtp.
tmp="$(mktemp -d)"
grep -vE '^(EMAIL_PROVIDER|EMAIL_SMTP_[A-Z_]*)=' "$repo_root/tests/smoke.env" > "$tmp/ses.env"
printf 'EMAIL_PROVIDER=ses
EMAIL_SES_REGION=eu-west-1
EMAIL_SES_SNS_TOPIC_ARNS=arn:aws:sns:eu-west-1:111122223333:t
' >> "$tmp/ses.env"
if out="$(email_config "$tmp/ses.env")" && printf '%s
' "$out" | grep -qF 'EMAIL_PROVIDER: ses'; then
  echo "ok: provider ses: docker compose config works with no SMTP variable"
else
  echo "FAIL: provider ses: docker compose config fails with no SMTP variable"
  echo "$out"
  failed=1
fi
grep -vE '^(EMAIL_PROVIDER|EMAIL_SES_[A-Z_]*)=' "$repo_root/tests/smoke.env" > "$tmp/smtp.env"
if out="$(email_config "$tmp/smtp.env")" && printf '%s
' "$out" | grep -qF 'EMAIL_PROVIDER: smtp'; then
  echo "ok: provider smtp: docker compose config works with no SES variable"
else
  echo "FAIL: provider smtp: docker compose config fails with no SES variable"
  echo "$out"
  failed=1
fi
rm -rf "$tmp"
tmp=""

# U3: the 7 SES names of .env map to the config names of the email service. No emulator variable.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
printf 'EMAIL_PROVIDER=ses
EMAIL_SES_REGION=eu-west-1
EMAIL_SES_CONFIGURATION_SET=cs1
EMAIL_SES_SNS_TOPIC_ARNS=arn:aws:sns:eu-west-1:111122223333:t
EMAIL_SES_MAX_MESSAGE_BYTES=5242880
EMAIL_SES_SNS_MAX_AGE=2h
EMAIL_PROVIDER_NOTIFICATIONS_RETENTION=96h
EMAIL_SES_ACCESS_KEY_ID=AKIAEXAMPLE
' >> "$tmp/env"
# The later line of an env file wins.
u3_output="$(email_config "$tmp/env")"
u3_ok=1
for pair in 'EMAIL_PROVIDER: ses' 'EMAIL_SES__REGION: eu-west-1' 'EMAIL_SES__CONFIGURATION_SET: cs1'   'EMAIL_SES__SNS__TOPIC_ARNS: arn:aws:sns:eu-west-1:111122223333:t' 'EMAIL_SES__MAX_MESSAGE_BYTES: "5242880"'   'EMAIL_SES__SNS__MAX_AGE: 2h' 'EMAIL_RETENTION__PROVIDER_NOTIFICATIONS__PERIOD: 96h' 'EMAIL_SES__ACCESS_KEY_ID: AKIAEXAMPLE'; do
  printf '%s
' "$u3_output" | grep -qF "$pair" || { echo "FAIL: U3: missing $pair"; u3_ok=0; }
done
if printf '%s
' "$u3_output" | grep -qE 'EMAIL_SES__(ENDPOINT|ALLOW_INSECURE)'; then
  echo "FAIL: U3: the email service has an emulator variable"
  u3_ok=0
fi
if [ "$u3_ok" -eq 1 ]; then
  echo "ok: U3: SES variables map to config names"
else
  failed=1
fi
rm -rf "$tmp"
tmp=""

# U4: EMAIL_TRUSTED_PROXIES maps to EMAIL_HTTP__TRUSTED_PROXIES.
tmp="$(mktemp -d)"
cp "$repo_root/tests/smoke.env" "$tmp/env"
printf 'EMAIL_TRUSTED_PROXIES=172.16.0.0/12
' >> "$tmp/env"
if email_config "$tmp/env" | grep -qF 'EMAIL_HTTP__TRUSTED_PROXIES: 172.16.0.0/12'; then
  echo "ok: U4: trusted proxies map"
else
  echo "FAIL: U4: EMAIL_HTTP__TRUSTED_PROXIES has no value"
  failed=1
fi
rm -rf "$tmp"
tmp=""

# U3 and U6: an env file with no HELPDESK_PUBLIC_BASE_URL stops docker compose config. The error names the variable.
tmp="$(mktemp -d)"
grep -v '^HELPDESK_PUBLIC_BASE_URL=' "$repo_root/tests/smoke.env" > "$tmp/env"
u3_output="$(cd "$repo_root" && \
  HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k \
  EMAIL_CLIENT_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k \
  docker compose --env-file "$tmp/env" config 2>&1)"
u3_code=$?
if [ "$u3_code" -ne 0 ] && printf '%s\n' "$u3_output" | grep -qF 'HELPDESK_PUBLIC_BASE_URL'; then
  echo "ok: U3: no HELPDESK_PUBLIC_BASE_URL stops docker compose config"
else
  echo "FAIL: U3: expected a failure that names HELPDESK_PUBLIC_BASE_URL, got exit code $u3_code"
  echo "$u3_output"
  failed=1
fi
rm -rf "$tmp"
tmp=""

# U5 and U7: an env file with no POSTGRES_MAX_CONNECTIONS gives the default max_connections=300.
tmp="$(mktemp -d)"
grep -v '^POSTGRES_MAX_CONNECTIONS=' "$repo_root/tests/smoke.env" > "$tmp/env"
if (cd "$repo_root" && CONSTELLATION_ENV_FILE="$tmp/env" \
  HELPDESK_CLIENT_KEY_FILE=./k IDENTITY_MASTER_KEY_FILE=./k EVENTS_CLIENT_KEY_FILE=./k AUDIT_CLIENT_KEY_FILE=./k \
  EMAIL_CLIENT_KEY_FILE=./k EMAIL_SECRETS_MASTER_KEY_FILE=./k \
  docker compose --env-file "$tmp/env" config 2>&1) | grep -qF 'max_connections=300'; then
  echo "ok: U5: default max_connections"
else
  echo "FAIL: U5: the default of POSTGRES_MAX_CONNECTIONS is not 300"
  failed=1
fi
rm -rf "$tmp"
tmp=""

if [ "$failed" -ne 0 ]; then
  exit 1
fi
echo "check-compose-cases: all cases passed"
