#!/usr/bin/env bash
# Static checks of the Compose project. No container runs.
#
# Usage: bash scripts/check-compose.sh [folder]
#
# The folder has the default ".". Checks 1 to 5, check 7, and checks 9 to 11 use the files in the folder.
# Checks 6 and 8 use the scripts of this repository.
# Check 10: no AWS credential in a compose*.yaml file, .env.example, or config/backup-s3.yaml.
# Check 11: docker compose config works for each email provider with only the variables of that provider.
# Check 12: the network "alerts" has exactly Grafana and the pager, and Grafana is not on the network "services".
# Check 13: the network "pager-webhooks" is internal and has exactly the pager and the webhook receiver.
# Check 14: PAGER_DATABASE__MAX_CONNS is 10 + PAGER_WORKER__CONCURRENCY (default 4) or more.
# Check 15: the backup job. The restore service uses the image of the backup service. Both config files have
# "discover: true". The stop_grace_period is equal to or longer than schedule.stopTimeout. docker compose config
# works for the 4 combinations of the backup override files. The restore from S3 mounts config/backup-s3.yaml.
# Check 16: in .env.example, HELPDESK_INBOUND_ADDRESSES is empty or a comma list of email addresses. A warning shows
# if it is set and EMAIL_INBOUND_ENABLED is not "true". HELPDESK_INBOUND_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR is empty
# or an integer from 1 to 1000. HELPDESK_INBOUND_MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR is empty or an integer from 1 to 100000.
# Check 17: in .env.example, the web form and SLA variables of the helpdesk are empty or in range. A commented line
# counts as not set. HELPDESK_WEBFORM_KEY_FILE is a path and is not tested.
# Check 18: compose.yaml does not set HELPDESK_WEBFORM__ENABLED. compose.webform.yaml sets the challenge key only as a file.
# HELPDESK_DATABASE__MAX_CONNS in compose.yaml is 13 or more. docker compose config works with compose.webform.yaml.
# Check 19: if compose.yaml has a service valkey, its command has --save "", --appendfsync everysec,
# --no-appendfsync-on-rewrite yes, and --latency-monitor-threshold 100.
# Check 20: in .env.example, IDENTITY_VALKEY_CALL_TIMEOUT is empty or a duration from 500ms to 8s. A commented line
# counts as not set.
# Check 21: compose.dev.yaml works with compose.yaml and compose.webform.yaml. The merged service mailpit has the volume
# mailpit-data and MP_DATABASE=/data/mailpit.db.
# Each failed check prints "ERROR: <check>: <file or value>". The exit code is 1.
set -u

folder="${1:-.}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
failed=0

fail() {
  echo "ERROR: $1: $2"
  failed=1
}

# True if the file has a CR character. Plain grep on Windows hides the CR character.
has_cr() {
  local content
  content="$(cat "$1")"
  [[ "$content" == *$'\r'* ]]
}

compose_file="$folder/compose.yaml"
ses_file="$folder/compose.ses.yaml"
webform_file="$folder/compose.webform.yaml"
example_file="$folder/.env.example"
provider_tmp=""

cleanup() {
  if [ -n "$provider_tmp" ]; then
    rm -rf "$provider_tmp"
  fi
}
trap cleanup EXIT

# 1. The Compose file is valid, also with all profiles.
if [ ! -f "$compose_file" ]; then
  fail compose-config "compose.yaml"
elif [ ! -f "$example_file" ]; then
  fail compose-config ".env.example"
else
  if ! (cd "$folder" && CONSTELLATION_ENV_FILE=.env.example \
    docker compose --env-file .env.example config --quiet); then
    fail compose-config "compose.yaml"
  fi
  if ! (cd "$folder" && CONSTELLATION_ENV_FILE=.env.example \
    docker compose --env-file .env.example --profile '*' config --quiet); then
    fail compose-config "compose.yaml (all profiles)"
  fi
  if [ -f "$ses_file" ] && ! (cd "$folder" && CONSTELLATION_ENV_FILE=.env.example \
    docker compose --env-file .env.example -f compose.yaml -f compose.ses.yaml --profile '*' config --quiet); then
    fail compose-config "compose.ses.yaml"
  fi
  if [ -f "$webform_file" ] && ! (cd "$folder" && CONSTELLATION_ENV_FILE=.env.example \
    HELPDESK_WEBFORM_KEY_FILE="${HELPDESK_WEBFORM_KEY_FILE:-./secrets/helpdesk-webform-key}" \
    docker compose --env-file .env.example -f compose.yaml -f compose.webform.yaml --profile '*' config --quiet); then
    fail compose-config "compose.webform.yaml"
  fi
fi

# 2. Each image has an exact tag or a digest.
tag_re='^v?[0-9]+\.[0-9]+(\.[0-9]+)?(-[A-Za-z0-9.]+)?$'
digest_re='@sha256:[0-9a-f]{64}$'
if [ -f "$compose_file" ]; then
  while IFS= read -r line; do
    image="${line#*image:}"
    image="${image//\"/}"
    image="${image//\'/}"
    image="${image#"${image%%[![:space:]]*}"}"
    image="${image%"${image##*[![:space:]]}"}"
    if [[ "$image" =~ $digest_re ]]; then
      continue
    fi
    last="${image##*/}"
    if [[ "$last" != *:* ]]; then
      fail image "$image"
      continue
    fi
    tag="${last##*:}"
    if ! [[ "$tag" =~ $tag_re ]]; then
      fail image "$image"
    fi
  done < <(grep -E '^[[:space:]]+image:' "$compose_file")
fi

# 3. Each published port has the host IP 127.0.0.1. The check reads the normalized output of
# "docker compose config", so it handles each form of "ports:" (short, long, and flow syntax).
# The values of .env.example apply. The default of each host IP variable must be 127.0.0.1.
# The check runs for compose.yaml alone and for compose.yaml with the override file compose.ses.yaml.
port_check() {
  # $1 = label. The other arguments are the "-f" options of docker compose.
  local label="$1" host_ip published target
  shift
  while IFS='|' read -r host_ip published target; do
    if [ "$host_ip" != "127.0.0.1" ]; then
      fail port "${label}$published:$target (host IP: ${host_ip:-none})"
    fi
  done < <(cd "$folder" && CONSTELLATION_ENV_FILE=.env.example \
    docker compose --env-file .env.example "$@" --profile '*' config 2>/dev/null | tr -d '\r' | awk '
    function flush() {
      if (have) { print host_ip "|" published "|" target }
      have = 0; host_ip = ""; published = ""; target = ""
    }
    function field(text,   key, value) {
      key = text; sub(/:.*/, "", key)
      value = text; sub(/^[^:]*:[[:space:]]*/, "", value)
      gsub(/"/, "", value); gsub(/\047/, "", value)
      if (key == "host_ip") host_ip = value
      if (key == "published") published = value
      if (key == "target") target = value
    }
    /^    ports:[[:space:]]*$/ { inports = 1; next }
    inports && /^      - / { flush(); have = 1; line = $0; sub(/^      - /, "", line); field(line); next }
    inports && /^        [a-z_]+:/ { line = $0; sub(/^ +/, "", line); field(line); next }
    { flush(); inports = 0 }
    END { flush() }
  ')
}
if [ -f "$compose_file" ] && [ -f "$example_file" ]; then
  port_check "" -f compose.yaml
  if [ -f "$ses_file" ]; then
    port_check "compose.ses.yaml " -f compose.yaml -f compose.ses.yaml
  fi
fi

# 4. Git ignores .env.
if ! grep -qx '\.env' "$folder/.gitignore" 2>/dev/null; then
  fail gitignore ".gitignore"
fi

# 5. Each password, secret, token, and key in .env.example is a placeholder.
# The variable name has the word PASSWORD, SECRET, TOKEN, or KEY between underscores.
# 22 exact names hold no secret (BACKUP_S3_ACCESS_KEY_ID_FILE and BACKUP_S3_SECRET_ACCESS_KEY_FILE are paths): IDENTITY_MASTER_KEY_FILE, EVENTS_CLIENT_KEY_FILE, AUDIT_CLIENT_KEY_FILE, HELPDESK_CLIENT_KEY_FILE, HELPDESK_WEBFORM_KEY_FILE,
# EMAIL_CLIENT_KEY_FILE, EMAIL_SECRETS_MASTER_KEY_FILE, and EVENTS_SECRETS_MASTER_KEY_FILE (paths), IDENTITY_MASTER_KEY_ID, EVENTS_CLIENT_KEY_ID,
# AUDIT_CLIENT_KEY_ID, HELPDESK_CLIENT_KEY_ID, EMAIL_CLIENT_KEY_ID, EMAIL_SECRETS_MASTER_KEY_ID, and
# EVENTS_SECRETS_MASTER_KEY_ID (identifiers). PAGER_CLIENT_KEY_FILE and PAGER_GRAFANA_TOKEN_FILE (paths) and PAGER_CLIENT_KEY_ID (identifier) are also exempt. So are PAGER_SECRETS_MASTER_KEY_FILE (path) and PAGER_SECRETS_MASTER_KEY_ID (identifier). They can have any value. No other name is exempt.
secret_re='^([A-Za-z0-9_]*_)?(PASSWORD|SECRET|TOKEN|KEY)(_[A-Za-z0-9_]*)?='
if [ -f "$example_file" ]; then
  while IFS= read -r line; do
    name="${line%%=*}"
    value="${line#*=}"
    case "$name" in
      IDENTITY_MASTER_KEY_FILE | IDENTITY_MASTER_KEY_ID | EVENTS_CLIENT_KEY_FILE | EVENTS_CLIENT_KEY_ID | AUDIT_CLIENT_KEY_FILE | AUDIT_CLIENT_KEY_ID | HELPDESK_CLIENT_KEY_FILE | HELPDESK_WEBFORM_KEY_FILE | HELPDESK_CLIENT_KEY_ID | EMAIL_CLIENT_KEY_FILE | EMAIL_CLIENT_KEY_ID | EMAIL_SECRETS_MASTER_KEY_FILE | EMAIL_SECRETS_MASTER_KEY_ID | EVENTS_SECRETS_MASTER_KEY_FILE | EVENTS_SECRETS_MASTER_KEY_ID | PAGER_CLIENT_KEY_FILE | PAGER_CLIENT_KEY_ID | PAGER_GRAFANA_TOKEN_FILE | PAGER_SECRETS_MASTER_KEY_FILE | PAGER_SECRETS_MASTER_KEY_ID | BACKUP_S3_ACCESS_KEY_ID_FILE | BACKUP_S3_SECRET_ACCESS_KEY_FILE) continue ;;
    esac
    if [ "$value" != "change-me" ]; then
      fail example-secret "$name"
    fi
  done < <(grep -E "$secret_re" "$example_file" | tr -d '\r')
fi

# 6. The provisioning scripts reject bad service names.
bad_names=(Bad-Name postgres template0 template1 public default backup pg_monitor 'a;drop'
  aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 'identity,default' 'identity,')
# The variable CHECK_COMPOSE_PROVISION_DIR is for tests/check-compose-cases.sh. It gives a folder with changed scripts.
provision_dir="${CHECK_COMPOSE_PROVISION_DIR:-$repo_root/provision}"
for script in postgres valkey; do
  path="$provision_dir/$script.sh"
  for name in "${bad_names[@]}"; do
    if sh "$path" --check-names "$name" >/dev/null 2>&1; then
      fail provision-names "$script.sh accepts $name"
    fi
  done
  if ! sh "$path" --check-names 'identity,audit,audit_log' >/dev/null 2>&1; then
    fail provision-names "$script.sh rejects identity,audit,audit_log"
  fi
done

# U1: the reader of the audit streams. AUDIT_STREAM_READER must be in the service list and pass
# the name rule. The check runs with no server.
reader_check() {
  # $1 = value of AUDIT_STREAM_READER, or "unset". $2 = service list. $3 = expected exit code.
  local code
  if [ "$1" = "unset" ]; then
    env -u AUDIT_STREAM_READER sh "$repo_root/provision/valkey.sh" --check-names "$2" >/dev/null 2>&1
  else
    AUDIT_STREAM_READER="$1" sh "$repo_root/provision/valkey.sh" --check-names "$2" >/dev/null 2>&1
  fi
  code=$?
  if [ "$code" -ne "$3" ]; then
    fail provision-reader "AUDIT_STREAM_READER=$1 with $2 gave exit code $code"
  fi
}
reader_check unset identity,events,audit 0
reader_check '' identity,events,audit 0
reader_check crm identity,events,audit 1
reader_check Bad identity,events,audit 1
reader_check unset identity,events 1
for reader_value in crm Bad; do
  if ! AUDIT_STREAM_READER="$reader_value" sh "$repo_root/provision/valkey.sh" --check-names identity,events,audit 2>&1 | grep -q AUDIT_STREAM_READER; then
    fail provision-reader "the message for AUDIT_STREAM_READER=$reader_value does not name AUDIT_STREAM_READER"
  fi
done
if ! env -u AUDIT_STREAM_READER sh "$repo_root/provision/valkey.sh" --check-names identity,events 2>&1 | grep -q AUDIT_STREAM_READER; then
  fail provision-reader "the message for a reader that is not in the list does not name AUDIT_STREAM_READER"
fi

# U8 and U9: the list VALKEY_SCRIPTING_SERVICES. Each name must pass the name rule and be in the
# service list. The check runs with no server.
scripting_check() {
  # $1 = value of VALKEY_SCRIPTING_SERVICES. $2 = service list. $3 = expected exit code.
  local code
  VALKEY_SCRIPTING_SERVICES="$1" sh "$repo_root/provision/valkey.sh" --check-names "$2" >/dev/null 2>&1
  code=$?
  if [ "$code" -ne "$3" ]; then
    fail provision-scripting "VALKEY_SCRIPTING_SERVICES=$1 with $2 gave exit code $code"
  fi
}
scripting_check '' identity,audit,email 1
scripting_check '' identity,audit 0
scripting_check identity identity,audit,email 1
scripting_check email identity,audit,email 0
scripting_check 'email,identity' identity,audit,email 0
scripting_check crm identity,audit,email 1
scripting_check Bad identity,audit,email 1
scripting_check 'email,default' identity,audit,email,default 1
scripting_check 'email,' identity,audit,email 1
scripting_check 'a;drop' identity,audit,email 1
if ! VALKEY_SCRIPTING_SERVICES=crm sh "$repo_root/provision/valkey.sh" --check-names identity,audit,email 2>&1 | grep -q VALKEY_SCRIPTING_SERVICES; then
  fail provision-scripting "the message for a name that is not in the list does not name VALKEY_SCRIPTING_SERVICES"
fi

# C2: the lists EVENT_STREAM_CONSUMERS and EVENT_STREAM_READERS. Each item is <svc>:<app>. The check
# runs with no server. The default values skip the items of a service that is not in the list.
stream_check() {
  # $1 = variable name. $2 = value. $3 = service list. $4 = expected exit code.
  local code out
  out=$(env "$1=$2" sh "$repo_root/provision/valkey.sh" --check-names "$3" 2>&1)
  code=$?
  if [ "$code" -ne "$4" ]; then
    fail provision-streams "$1=$2 with $3 gave exit code $code"
  fi
  if [ "$4" -ne 0 ] && ! printf '%s' "$out" | grep -q "$1"; then
    fail provision-streams "the message for $1=$2 does not name $1"
  fi
}
stream_check EVENT_STREAM_CONSUMERS '' identity,events,audit 0
stream_check EVENT_STREAM_READERS '' identity,events,audit 0
stream_check EVENT_STREAM_CONSUMERS 'events:*,identity:audit' identity,events,audit 0
stream_check EVENT_STREAM_READERS 'events:identity' identity,events,audit 0
stream_check EVENT_STREAM_CONSUMERS 'Bad:identity' identity,events,audit 1
stream_check EVENT_STREAM_CONSUMERS 'events:a-b' identity,events,audit 1
stream_check EVENT_STREAM_CONSUMERS 'events' identity,events,audit 1
stream_check EVENT_STREAM_CONSUMERS 'events:*,' identity,events,audit 1
stream_check EVENT_STREAM_CONSUMERS 'crm:identity' identity,events,audit 1
stream_check EVENT_STREAM_READERS 'events:*' identity,events,audit 1
stream_check EVENT_STREAM_READERS 'events:' identity,events,audit 1
stream_check EVENT_STREAM_READERS 'default:identity' identity,events,audit 1
stream_check EVENT_STREAM_READERS 'crm:identity' identity,events,audit 1
stream_check EVENT_STREAM_READERS 'events:a;b' identity,events,audit 1

# 7. No shell file has a CR character.
while IFS= read -r -d '' file; do
  if has_cr "$file"; then
    fail crlf "${file#"$folder"/}"
  fi
done < <(find "$folder" -name '*.sh' -not -path '*/.git/*' -print0)

# 8. The password rules of the scripts reject the placeholder, short values, and white space.
# shellcheck source=/dev/null
(. "$repo_root/provision/check-password.sh"
  [ "$MIN_PASSWORD_LENGTH" -ge 12 ] || exit 1
  ! check_password TEST_PASSWORD "change-me" 2>/dev/null || exit 1
  ! check_password TEST_PASSWORD "my-change-me-password" 2>/dev/null || exit 1
  ! check_password TEST_PASSWORD "" 2>/dev/null || exit 1
  ! check_password TEST_PASSWORD "short" 2>/dev/null || exit 1
  check_password TEST_PASSWORD "a-long-enough-test-value" 2>/dev/null || exit 1
  ! check_no_whitespace TEST_PASSWORD "has a space" 2>/dev/null || exit 1
  ! check_no_whitespace TEST_PASSWORD "has"$'\n'"newline" 2>/dev/null || exit 1
  check_no_whitespace TEST_PASSWORD "no-space-here" 2>/dev/null || exit 1
) || fail password-rules "provision/check-password.sh"

# 9. Identity, events, the helpdesk, the email service, and the pager set the retention of the audit stream. Without it, the image default of
# 168h applies and failed token requests can fill the Valkey memory. The check applies only
# if the Compose file runs the identity image, the events image, the helpdesk image, the email image, or the pager image.
if [ -f "$compose_file" ]; then
  for pair in "constellation-identity:IDENTITY_RETENTION__AUDIT_STREAM__PERIOD" "constellation-events:EVENTS_RETENTION__AUDIT_STREAM__PERIOD" "constellation-helpdesk:HELPDESK_RETENTION__AUDIT_STREAM__PERIOD" "constellation-email:EMAIL_RETENTION__AUDIT_STREAM__PERIOD" "constellation-pager:PAGER_RETENTION__AUDIT_STREAM__PERIOD"; do
    img="${pair%%:*}"
    var="${pair#*:}"
    if grep -qE "image:.*/$img:" "$compose_file" && ! grep -qE "^[[:space:]]+$var:[[:space:]]*[^[:space:]]" "$compose_file"; then
      fail audit-retention "$var"
    fi
  done
fi

# 10. No AWS credential is in a compose*.yaml file of the folder, .env.example, or config/backup-s3.yaml, also not in a
# comment line. The default AWS credential chain reads these variables from the environment. A value in a file is plain text.
aws_files=()
for file in "$folder"/compose*.yaml; do
  aws_files+=("$file")
done
aws_files+=("$example_file" "$folder/config/backup-s3.yaml")
for file in "${aws_files[@]}"; do
  [ -f "$file" ] || continue
  for aws_var in AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE; do
    if grep -qw "$aws_var" "$file"; then
      fail aws-credential "$(basename "$file"): $aws_var"
    fi
  done
done

# 11. The configuration selects the email provider. docker compose config must work for each provider
# with only the variables of that provider. An env file with no SMTP variable and EMAIL_PROVIDER=ses
# must pass. An env file with no SES variable and EMAIL_PROVIDER=smtp must pass.
if [ -f "$compose_file" ] && [ -f "$example_file" ]; then
  provider_tmp="$(mktemp -d)"
  grep -vE '^#?[[:space:]]*(EMAIL_PROVIDER|EMAIL_SMTP_[A-Z_]*)=' "$example_file" > "$provider_tmp/ses.env"
  printf 'EMAIL_PROVIDER=ses\nEMAIL_SES_REGION=eu-west-1\nEMAIL_SES_SNS_TOPIC_ARNS=%s\n' \
    'arn:aws:sns:eu-west-1:111122223333:example' >> "$provider_tmp/ses.env"
  grep -vE '^#?[[:space:]]*(EMAIL_PROVIDER|EMAIL_SES_[A-Z_]*|EMAIL_PROVIDER_NOTIFICATIONS_RETENTION)=' "$example_file" > "$provider_tmp/smtp.env"
  printf 'EMAIL_PROVIDER=smtp\n' >> "$provider_tmp/smtp.env"
  for provider in ses smtp; do
    if ! (cd "$folder" && CONSTELLATION_ENV_FILE="$provider_tmp/$provider.env" \
      docker compose --env-file "$provider_tmp/$provider.env" --profile '*' config --quiet >/dev/null 2>&1); then
      fail email-provider-config "docker compose config fails with EMAIL_PROVIDER=$provider"
    fi
  done
  rm -rf "$provider_tmp"
  provider_tmp=""
fi

# 12. The network "alerts" has exactly Grafana and the pager. Grafana is not on the network "services".
# Grafana must reach the pager, but not PostgreSQL or Valkey. The check runs only if a service
# lists the network "alerts".
# The check reads the list form, the map form, and the flow form of "networks:".
if [ -f "$compose_file" ] && grep -qE '^      (- )?alerts:?[[:space:]]*(\{.*\})?[[:space:]]*(#.*)?$|^    networks:[[:space:]]*\[.*alerts' "$compose_file"; then
  memberships="$(tr -d '\r' < "$compose_file" | awk '
    /^[a-z]/ { top = $0; sub(/:.*/, "", top); next }
    top != "services" { next }
    /^  [a-z][a-z0-9_-]*:/ { svc = $0; sub(/^  /, "", svc); sub(/:.*/, "", svc); innet = 0; next }
    /^    networks:[[:space:]]*\[/ {
      line = $0; sub(/^    networks:[[:space:]]*\[/, "", line); sub(/\].*/, "", line)
      n = split(line, parts, /[[:space:],]+/)
      for (i = 1; i <= n; i++) if (parts[i] != "") print svc " " parts[i]
      next
    }
    /^    networks:/ { innet = 1; next }
    /^    [a-z]/ { innet = 0; next }
    innet && /^      - / { net = $0; sub(/^      - /, "", net); sub(/[[:space:]]*#.*/, "", net); print svc " " net; next }
    innet && /^      [a-z][a-z0-9_-]*:/ { net = $0; sub(/^      /, "", net); sub(/:.*/, "", net); print svc " " net }
  ')"
  alerts_members="$(printf '%s\n' "$memberships" | awk '$2 == "alerts" { print $1 }' | sort | tr '\n' ' ')"
  if [ "$alerts_members" != "grafana pager " ]; then
    fail alerts-network "the members of alerts are: ${alerts_members:-none}"
  fi
  if printf '%s\n' "$memberships" | grep -qx 'grafana services'; then
    fail alerts-network "grafana is on the network services"
  fi
fi

# 13. The network "pager-webhooks" is internal and has exactly the pager and the webhook receiver.
# The pager must not reach the events network, and the events service must not reach this network.
# The check runs if the file has a service "pager". Then the network must exist and the two members must list it.
# A missing network or a missing member fails the check. It reads the same forms as check 12.
if [ -f "$compose_file" ] && grep -qE '^  pager:' "$compose_file"; then
  pw_members="$(tr -d '\r' < "$compose_file" | awk '
    /^[a-z]/ { top = $0; sub(/:.*/, "", top); next }
    top != "services" { next }
    /^  [a-z][a-z0-9_-]*:/ { svc = $0; sub(/^  /, "", svc); sub(/:.*/, "", svc); innet = 0; next }
    /^    networks:[[:space:]]*\[/ {
      line = $0; sub(/^    networks:[[:space:]]*\[/, "", line); sub(/\].*/, "", line)
      n = split(line, parts, /[[:space:],]+/)
      for (i = 1; i <= n; i++) if (parts[i] == "pager-webhooks") print svc
      next
    }
    /^    networks:/ { innet = 1; next }
    /^    [a-z]/ { innet = 0; next }
    innet && /^      - / { net = $0; sub(/^      - /, "", net); sub(/[[:space:]]*#.*/, "", net); if (net == "pager-webhooks") print svc; next }
    innet && /^      pager-webhooks:/ { print svc }
  ' | sort | tr '\n' ' ')"
  if [ "$pw_members" != "pager webhook-receiver " ]; then
    fail pager-webhooks-network "the members of pager-webhooks are: ${pw_members:-none}"
  fi
  pw_internal="$(tr -d '\r' < "$compose_file" | awk '
    /^[a-z]/ { top = $0; sub(/:.*/, "", top); next }
    top != "networks" { next }
    /^  [a-z][a-z0-9_-]*:/ { net = $0; sub(/^  /, "", net); sub(/:.*/, "", net); next }
    net == "pager-webhooks" && /^    internal:[[:space:]]*true[[:space:]]*(#.*)?$/ { print "yes" }
  ')"
  if [ "$pw_internal" != "yes" ]; then
    fail pager-webhooks-network "pager-webhooks is not internal: true"
  fi
fi

# 14. The pager pool has 10 (the image default) plus PAGER_WORKER__CONCURRENCY (default 4) connections or more.
# The check runs if the file has a service "pager". A value of the form ${VAR:-N} counts as N.
if [ -f "$compose_file" ] && grep -qE '^  pager:' "$compose_file"; then
  pool_values="$(tr -d '\r' < "$compose_file" | awk '
    function num(v) {
      sub(/[[:space:]]*#.*/, "", v); gsub(/["'"'"'[:space:]]/, "", v)
      if (match(v, /:-[0-9]+\}/)) return substr(v, RSTART + 2, RLENGTH - 3)
      return v
    }
    /^[a-z]/ { top = $0; sub(/:.*/, "", top); next }
    top != "services" { next }
    /^  [a-z][a-z0-9_-]*:/ { svc = $0; sub(/^  /, "", svc); sub(/:.*/, "", svc); next }
    svc == "pager" && /^      PAGER_DATABASE__MAX_CONNS:/ { v = $0; sub(/^[^:]*:/, "", v); conns = num(v) }
    svc == "pager" && /^      PAGER_WORKER__CONCURRENCY:/ { v = $0; sub(/^[^:]*:/, "", v); conc = num(v) }
    END { print (conns == "" ? "none" : conns), (conc == "" ? "4" : conc) }
  ')"
  pool_conns="${pool_values% *}"
  pool_conc="${pool_values#* }"
  case "$pool_conns$pool_conc" in
    *[!0-9]* | "")
      fail pager-pool "PAGER_DATABASE__MAX_CONNS (${pool_conns}) or PAGER_WORKER__CONCURRENCY (${pool_conc}) is not a number"
      ;;
    *)
      if [ "$pool_conns" -lt $((10 + pool_conc)) ]; then
        fail pager-pool "PAGER_DATABASE__MAX_CONNS is $pool_conns. The minimum is 10 + PAGER_WORKER__CONCURRENCY = $((10 + pool_conc))"
      fi
      ;;
  esac
fi

# 15. The backup job. The check runs if compose.yaml has a service "backup".
# The value of a field of a service. Arguments: file, service, field. The field has the indent of 4 spaces.
service_field() {
  tr -d '\r' < "$1" | awk -v svc="$2" -v field="$3" '
    /^[a-z]/ { top = $0; sub(/:.*/, "", top); next }
    top != "services" { next }
    /^  [a-z][a-z0-9_-]*:/ { cur = $0; sub(/^  /, "", cur); sub(/:.*/, "", cur); next }
    cur == svc && $0 ~ "^    " field ":" {
      v = $0; sub(/^[^:]*:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*/, "", v); gsub(/["\047]/, "", v)
      print v; exit
    }
  '
}

# Seconds of a duration such as 31m, 1h30m, or 90s. An invalid value gives an empty text.
to_seconds() {
  local rest="$1" total=0 num unit
  [ -n "$rest" ] || return 0
  while [ -n "$rest" ]; do
    if [[ "$rest" =~ ^([0-9]+)([hms])(.*)$ ]]; then
      num="${BASH_REMATCH[1]}"
      unit="${BASH_REMATCH[2]}"
      rest="${BASH_REMATCH[3]}"
      case "$unit" in
        h) total=$((total + num * 3600)) ;;
        m) total=$((total + num * 60)) ;;
        s) total=$((total + num)) ;;
      esac
    else
      return 0
    fi
  done
  echo "$total"
}

if [ -f "$compose_file" ] && grep -qE '^  backup:' "$compose_file"; then
  restore_file="$folder/compose.backup-restore.yaml"
  restore_s3_file="$folder/compose.backup-restore-s3.yaml"
  backup_image="$(service_field "$compose_file" backup image)"
  if [ -f "$restore_file" ]; then
    restore_image="$(service_field "$restore_file" backup-restore image)"
    if [ "$backup_image" != "$restore_image" ]; then
      fail backup-image "backup-restore uses $restore_image and backup uses $backup_image"
    fi
  else
    fail backup-image "compose.backup-restore.yaml"
  fi
  grace_seconds="$(to_seconds "$(service_field "$compose_file" backup stop_grace_period)")"
  for config_name in backup backup-s3; do
    config_file="$folder/config/$config_name.yaml"
    if [ ! -f "$config_file" ]; then
      fail backup-config "config/$config_name.yaml"
      continue
    fi
    if ! tr -d '\r' < "$config_file" | grep -qE '^discover:[[:space:]]*true[[:space:]]*(#.*)?$'; then
      fail backup-discover "config/$config_name.yaml does not have discover: true"
    fi
    stop_value="$(tr -d '\r' < "$config_file" | sed -nE 's/^  stopTimeout:[[:space:]]*([^[:space:]#]+).*/\1/p' | head -n 1)"
    stop_seconds="$(to_seconds "$stop_value")"
    if [ -z "$grace_seconds" ] || [ -z "$stop_seconds" ]; then
      fail backup-grace "stop_grace_period or stopTimeout of config/$config_name.yaml is not a duration"
    elif [ "$grace_seconds" -lt "$stop_seconds" ]; then
      fail backup-grace "stop_grace_period of backup is shorter than stopTimeout of config/$config_name.yaml"
    fi
  done
  # The restore from S3 reads the S3 config and not the local config.
  if [ -f "$restore_s3_file" ]; then
    if ! tr -d '\r' < "$restore_s3_file" | grep -q 'config/backup-s3\.yaml' \
      || tr -d '\r' < "$restore_s3_file" | grep -qE 'config/backup\.yaml'; then
      fail backup-restore-s3 "backup-restore must mount config/backup-s3.yaml in compose.backup-restore-s3.yaml"
    fi
  else
    fail backup-restore-s3 "compose.backup-restore-s3.yaml"
  fi
  # docker compose config works for the 4 combinations. The key and identity files need only a path here.
  if [ -f "$example_file" ]; then
    backup_config() {
      # $1 = label. The other arguments are the "-f" options of docker compose.
      local label="$1"
      shift
      if ! (cd "$folder" && CONSTELLATION_ENV_FILE=.env.example BACKUP_AGE_IDENTITY_FILE=./k \
        BACKUP_S3_BUCKET=bucket BACKUP_S3_ACCESS_KEY_ID_FILE=./k BACKUP_S3_SECRET_ACCESS_KEY_FILE=./k \
        docker compose --env-file .env.example "$@" --profile '*' config --quiet >/dev/null 2>&1); then
        fail backup-config "docker compose config fails for $label"
      fi
    }
    backup_config "compose.yaml" -f compose.yaml
    backup_config "compose.backup-restore.yaml" -f compose.yaml -f compose.backup-restore.yaml
    backup_config "compose.backup-s3.yaml" -f compose.yaml -f compose.backup-s3.yaml
    backup_config "the restore from S3" -f compose.yaml -f compose.backup-s3.yaml -f compose.backup-restore.yaml \
      -f compose.backup-restore-s3.yaml
  fi
fi

# 16. The helpdesk inbound settings of .env.example. A commented line counts as not set.
example_value() {
  # $1 = variable name. Prints the value of the last uncommented line, with no quotes and no CR.
  tr -d '\r' < "$example_file" | awk -F= -v name="$1" '
    $1 == name { v = substr($0, length(name) + 2); sub(/[[:space:]]*#.*/, "", v); gsub(/["\047]/, "", v); found = v }
    END { print found }
  '
}
if [ -f "$example_file" ]; then
  inbound_addresses="$(example_value HELPDESK_INBOUND_ADDRESSES)"
  if [ -n "$inbound_addresses" ]; then
    address_re='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
    IFS=',' read -r -a address_list <<< "$inbound_addresses"
    for address in "${address_list[@]}"; do
      if ! [[ "$address" =~ $address_re ]]; then
        fail helpdesk-inbound "HELPDESK_INBOUND_ADDRESSES has the item '$address'. It must be a comma list of email addresses"
      fi
    done
    if [ "$(example_value EMAIL_INBOUND_ENABLED)" != "true" ]; then
      echo "WARNING: helpdesk-inbound: HELPDESK_INBOUND_ADDRESSES is set and EMAIL_INBOUND_ENABLED is not true. The helpdesk gets no inbound email"
    fi
  fi
  for limit_pair in "HELPDESK_INBOUND_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR:1000" "HELPDESK_INBOUND_MAX_NEW_UNVERIFIED_TICKETS_PER_HOUR:100000"; do
    limit_name="${limit_pair%%:*}"
    limit_max="${limit_pair##*:}"
    limit_value="$(example_value "$limit_name")"
    if [ -n "$limit_value" ]; then
      if ! [[ "$limit_value" =~ ^[0-9]+$ ]] || [ "${#limit_value}" -gt 6 ] || [ "$limit_value" -lt 1 ] || [ "$limit_value" -gt "$limit_max" ]; then
        fail helpdesk-inbound "$limit_name is '$limit_value'. It must be empty or an integer from 1 to $limit_max"
      fi
    fi
  done
fi

# 17. The web form and SLA variables of the helpdesk in .env.example. A commented line counts as not set.
if [ -f "$example_file" ]; then
  for range_pair in "HELPDESK_WEBFORM_CHALLENGE_MAX_NUMBER:1000:10000000" "HELPDESK_WEBFORM_CHALLENGE_IP_LIMIT_PER_MINUTE:1:10000" \
    "HELPDESK_WEBFORM_SUBMIT_IP_LIMIT_PER_HOUR:1:10000" "HELPDESK_WEBFORM_MAX_NEW_TICKETS_PER_SENDER_PER_HOUR:1:1000" \
    "HELPDESK_WEBFORM_MAX_NEW_TICKETS_PER_HOUR:1:100000" "HELPDESK_SLA_BATCH_SIZE:1:1000"; do
    IFS=: read -r range_name range_min range_max <<< "$range_pair"
    range_value="$(example_value "$range_name")"
    if [ -n "$range_value" ]; then
      if ! [[ "$range_value" =~ ^[0-9]+$ ]] || [ "${#range_value}" -gt 8 ] || [ "$range_value" -lt "$range_min" ] || [ "$range_value" -gt "$range_max" ]; then
        fail helpdesk-webform "$range_name is '$range_value'. It must be empty or an integer from $range_min to $range_max"
      fi
    fi
  done
  for duration_name in HELPDESK_WEBFORM_CHALLENGE_TTL HELPDESK_SLA_POLL_INTERVAL; do
    duration_value="$(example_value "$duration_name")"
    if [ -n "$duration_value" ] && ! [[ "$duration_value" =~ ^[0-9]+(s|m|h)$ ]]; then
      fail helpdesk-webform "$duration_name is '$duration_value'. It must be empty or a duration such as 30s, 10m, or 1h"
    fi
  done
fi

# 18. The web form is off in compose.yaml. The challenge key is a file in compose.webform.yaml. The helpdesk pool has
# 13 connections or more (the pool of 12 plus the SLA worker). A value of the form ${VAR:-N} counts as N.
if [ -f "$compose_file" ] && grep -qE '^  helpdesk:' "$compose_file"; then
  if grep -qE '^[[:space:]]+HELPDESK_WEBFORM__ENABLED:' "$compose_file"; then
    fail helpdesk-webform "compose.yaml sets HELPDESK_WEBFORM__ENABLED. Only compose.webform.yaml turns the web form on"
  fi
  helpdesk_conns="$(tr -d '\r' < "$compose_file" | awk '
    /^[a-z]/ { top = $0; sub(/:.*/, "", top); next }
    top != "services" { next }
    /^  [a-z][a-z0-9_-]*:/ { svc = $0; sub(/^  /, "", svc); sub(/:.*/, "", svc); next }
    svc == "helpdesk" && /^      HELPDESK_DATABASE__MAX_CONNS:/ {
      v = $0; sub(/^[^:]*:/, "", v); sub(/[[:space:]]*#.*/, "", v); gsub(/["\047[:space:]]/, "", v)
      if (match(v, /:-[0-9]+\}/)) v = substr(v, RSTART + 2, RLENGTH - 3)
      print v
    }
  ')"
  case "$helpdesk_conns" in
    "" | *[!0-9]*)
      fail helpdesk-pool "HELPDESK_DATABASE__MAX_CONNS (${helpdesk_conns:-none}) is not a number"
      ;;
    *)
      if [ "$helpdesk_conns" -lt 13 ]; then
        fail helpdesk-pool "HELPDESK_DATABASE__MAX_CONNS is $helpdesk_conns. The minimum is 13"
      fi
      ;;
  esac
fi
if [ -f "$webform_file" ]; then
  if grep -qE '^[[:space:]]+HELPDESK_WEBFORM__CHALLENGE_KEY:' "$webform_file"; then
    fail helpdesk-webform "compose.webform.yaml sets HELPDESK_WEBFORM__CHALLENGE_KEY as a value. Use HELPDESK_WEBFORM__CHALLENGE_KEY_FILE"
  fi
  if ! grep -qE '^[[:space:]]+HELPDESK_WEBFORM__CHALLENGE_KEY_FILE: /run/secrets/' "$webform_file"; then
    fail helpdesk-webform "compose.webform.yaml does not set HELPDESK_WEBFORM__CHALLENGE_KEY_FILE to a secret file"
  fi
fi

# 19. Valkey persistence settings (plan 030). AOF is the only persistence method, the AOF does not call fsync during
# a rewrite, and the latency monitor is on. The check reads the normalized output of "docker compose config". It
# applies only if compose.yaml has a service valkey and .env.example exists (check 1 reports a missing file).
if [ -f "$compose_file" ] && [ -f "$example_file" ] && grep -qE '^  valkey:' "$compose_file"; then
  valkey_args=()
  while IFS= read -r valkey_arg; do
    valkey_args+=("$valkey_arg")
  done < <(cd "$folder" && CONSTELLATION_ENV_FILE=.env.example \
    docker compose --env-file .env.example config 2>/dev/null | tr -d '\r' | awk '
    /^[a-z]/ { top = $0; sub(/:.*/, "", top); next }
    top != "services" { next }
    /^  [a-z][a-z0-9_-]*:/ { svc = $0; sub(/^  /, "", svc); sub(/:.*/, "", svc); incmd = 0; next }
    svc != "valkey" { next }
    /^    command:/ { incmd = 1; next }
    incmd && /^      - / { v = $0; sub(/^      - /, "", v); gsub(/["\047]/, "", v); print "[" v "]"; next }
    { incmd = 0 }
  ')
  valkey_has_pair() {
    # $1 = argument name. $2 = expected value.
    # Valkey uses the last value of a repeated argument, so the check uses the last occurrence.
    local i last=""
    for ((i = 0; i + 1 < ${#valkey_args[@]}; i++)); do
      if [ "${valkey_args[i]}" = "[$1]" ]; then
        last="${valkey_args[i + 1]}"
      fi
    done
    [ "$last" = "[$2]" ]
  }
  valkey_has_pair --save "" || fail valkey-persistence '--save "" (AOF must be the only persistence method)'
  valkey_has_pair --appendfsync everysec || fail valkey-persistence '--appendfsync everysec'
  valkey_has_pair --no-appendfsync-on-rewrite yes || fail valkey-persistence '--no-appendfsync-on-rewrite yes'
  valkey_has_pair --latency-monitor-threshold 100 || fail valkey-persistence '--latency-monitor-threshold 100'
fi

# 20. The Valkey call limit of identity in .env.example (plan 041). Empty, or a duration from 500ms to 8s, the same range
# as the start check of identity. A commented line counts as not set.
if [ -f "$example_file" ]; then
  valkey_timeout="$(example_value IDENTITY_VALKEY_CALL_TIMEOUT)"
  if [ -n "$valkey_timeout" ]; then
    timeout_ok=0
    if [[ "$valkey_timeout" =~ ^([0-9]{1,5})(ms|s)$ ]]; then
      timeout_number="$((10#${BASH_REMATCH[1]}))"
      if [ "${BASH_REMATCH[2]}" = "s" ]; then
        timeout_number="$((timeout_number * 1000))"
      fi
      if [ "$timeout_number" -ge 500 ] && [ "$timeout_number" -le 8000 ]; then
        timeout_ok=1
      fi
    fi
    if [ "$timeout_ok" -ne 1 ]; then
      fail identity-valkey "IDENTITY_VALKEY_CALL_TIMEOUT is '$valkey_timeout'. It must be a duration from 500ms to 8s, for example 500ms or 5s"
    fi
  fi
fi

# 21. The override file of the dev environment (scripts/dev.sh). docker compose config works with it, and the merged
# service mailpit has the named volume mailpit-data and MP_DATABASE=/data/mailpit.db.
dev_file="$folder/compose.dev.yaml"
if [ -f "$dev_file" ] && [ -f "$compose_file" ] && [ -f "$example_file" ] && [ -f "$webform_file" ]; then
  dev_config="$(cd "$folder" && CONSTELLATION_ENV_FILE=.env.example \
    HELPDESK_WEBFORM_KEY_FILE="${HELPDESK_WEBFORM_KEY_FILE:-./secrets/helpdesk-webform-key}" \
    docker compose --env-file .env.example -f compose.yaml -f compose.webform.yaml -f compose.dev.yaml \
    --profile mailpit config 2>/dev/null)" || dev_config=""
  if [ -z "$dev_config" ]; then
    fail compose-dev "compose.dev.yaml. docker compose config fails"
  else
    dev_mailpit="$(printf '%s\n' "$dev_config" | tr -d '\r' | awk '/^  mailpit:/ { on = 1; next } on && /^  [a-z]/ { on = 0 } on { print }')"
    printf '%s\n' "$dev_mailpit" | grep -q 'MP_DATABASE: /data/mailpit.db' ||
      fail compose-dev "compose.dev.yaml. The service mailpit has no MP_DATABASE=/data/mailpit.db"
    printf '%s\n' "$dev_mailpit" | grep -q 'source: mailpit-data' ||
      fail compose-dev "compose.dev.yaml. The service mailpit has no volume mailpit-data"
  fi
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi
echo "check-compose: all checks passed"
