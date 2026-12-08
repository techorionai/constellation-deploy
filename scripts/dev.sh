#!/usr/bin/env bash
# Dev environment of the platform with Docker Compose. One command starts all services with Mailpit.
#
# Usage:
#   bash scripts/dev.sh up                 Make the missing files, start the stack, and wait until it is healthy.
#   bash scripts/dev.sh stop               Stop the containers. The data stays.
#   bash scripts/dev.sh down [--purge [--yes]]
#                                          Remove the containers, the networks, and the volumes.
#                                          With --purge, also remove the folder .dev/ after a confirmation.
#   bash scripts/dev.sh status             Show the containers and the URLs.
#   bash scripts/dev.sh pager-test         Send a test notification on the pager channel dev-oncall-email.
#   bash scripts/dev.sh compose <args>     Run docker compose with the settings of the dev environment.
#   bash scripts/dev.sh init               Make the missing files only. No container starts.
#
# The Compose project is "constellation-dev". The generated files are in the folder .dev/ (git-ignored).
# The script never prints a password, a key, or a token. See docs/dev.md.
#
# Variables of the shell:
#   DEV_GRAFANA_PORT, DEV_IDENTITY_PORT, DEV_HELPDESK_PORT, DEV_MAILPIT_PORT: the host ports. They apply only when
#     the script makes .dev/.env.dev.
#   DEV_PROJECT: the Compose project name. The default is constellation-dev.
#   DEV_UP_TIMEOUT: the time limit of "up" in seconds. The default is 1800.
set -euo pipefail

# The C locale makes the ranges a-z in the checks match lowercase letters only.
export LC_ALL=C
# Stop Git Bash on Windows from changing paths in the arguments of docker.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'

script_path="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
script_dir="$(dirname "$script_path")"
repo_root="$(dirname "$script_dir")"
cd "$repo_root"

# shellcheck source=/dev/null
source "$script_dir/lib/clients-file.sh"
# shellcheck source=/dev/null
source "$script_dir/lib/dev-http.sh"

dev_dir=".dev"
env_file="$dev_dir/.env.dev"
dev_secrets_dir="$dev_dir/secrets"
backup_dir="$dev_dir/backup-keys"
clients_file="$dev_secrets_dir/identity-clients.yaml"
# shellcheck disable=SC2034
dev_issuer=""
channel_name="dev-oncall-email"

die() {
  echo "ERROR: $*" >&2
  exit 1
}

usage() {
  cat >&2 <<'USAGE'
Usage: bash scripts/dev.sh <command>
Commands:
  up                              Make the missing files, start the stack, and wait until it is healthy.
  stop                            Stop the containers. The data stays.
  down [--purge [--yes]]          Remove the containers, the networks, and the volumes.
                                  With --purge, also remove the folder .dev/ after a confirmation.
  status                          Show the containers and the URLs.
  pager-test                      Send a test notification on the pager channel dev-oncall-email.
  compose <args>                  Run docker compose with the settings of the dev environment.
  init                            Make the missing files only. No container starts.
USAGE
  exit 2
}

# The project name and the time limit come from the shell only. They are not in .dev/.env.dev.
project="${DEV_PROJECT:-constellation-dev}"
[[ "$project" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { echo "ERROR: DEV_PROJECT must match ^[a-z0-9][a-z0-9_-]*\$, got: '$project'" >&2; exit 2; }
up_timeout="${DEV_UP_TIMEOUT:-1800}"
[[ "$up_timeout" =~ ^[1-9][0-9]*$ ]] || { echo "ERROR: DEV_UP_TIMEOUT must be a positive integer with no leading zero (seconds), got: '$up_timeout'" >&2; exit 2; }

# Run docker compose for the dev environment.
dc() {
  docker compose -p "$project" --env-file "$env_file" \
    -f compose.yaml -f compose.webform.yaml -f compose.dev.yaml --profile mailpit "$@"
}

# Read a value from .dev/.env.dev. The file is not a shell file, so the script does not source it.
envval() {
  grep -E "^$1=" "$env_file" | head -n 1 | cut -d= -f2- | tr -d '\r'
}

# Export each KEY=VALUE line of .dev/.env.dev. A variable in the shell of the user has priority over --env-file,
# so the export makes sure that the dev values are used.
load_env() {
  local line key value
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[A-Z_][A-Z0-9_]*= ]] || continue
    key="${line%%=*}"
    value="${line#*=}"
    export "$key=$value"
  done < "$env_file"
  export CONSTELLATION_ENV_FILE="$env_file"
  # shellcheck disable=SC2034
  dev_issuer="$(envval IDENTITY_ISSUER)"
}

need_env() {
  [ -f "$env_file" ] || die "the file $env_file does not exist. Run: bash scripts/dev.sh up"
  load_env
}

need_tools() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || die "the tool $tool is not installed"
  done
}

# Set KEY=VALUE in a file. A line "KEY=" or "# KEY=" is replaced. Without such a line, the pair goes to the end.
# The value must not have a newline.
set_env() {
  local file="$1" key="$2" value="$3" tmp found=0 line
  tmp="$(mktemp "$file.XXXXXX")"
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      "$key="* | "# $key="*)
        if [ "$found" -eq 0 ]; then
          printf '%s=%s\n' "$key" "$value"
          found=1
        fi
        ;;
      *) printf '%s\n' "$line" ;;
    esac
  done < "$file" > "$tmp"
  if [ "$found" -eq 0 ]; then
    printf '%s=%s\n' "$key" "$value" >> "$tmp"
  fi
  mv "$tmp" "$file"
}

# A port is an integer from 1 to 65535 with no leading zero. Arguments: the variable name, the value.
check_port_value() {
  local name="$1" value="$2"
  if ! [[ "$value" =~ ^[1-9][0-9]{0,4}$ ]] || [ "$value" -gt 65535 ]; then
    echo "ERROR: $name must be an integer from 1 to 65535, got: '$value'" >&2
    exit 2
  fi
}

# The image of the backup job, from compose.yaml.
backup_image() {
  grep -E '^[[:space:]]+image:[[:space:]]*ghcr\.io/techorionai/constellation-backup:' compose.yaml |
    head -n 1 | sed -E 's/^[[:space:]]+image:[[:space:]]*//' | tr -d '\r"'
}

# A path for docker run -v and for the native openssl of Git Bash on Windows.
host_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1"
  else
    printf '%s' "$1"
  fi
}

# A client has two parts: the key file and the entry in the clients file.
# Print "both", "none", or the name of the missing part. Arguments: client ID, whether the client has a key file (1 or 0).
client_state() {
  local id="$1" with_key="$2" has_key=0 has_entry=0
  if [ "$with_key" = "1" ] && [ -e "$dev_secrets_dir/$id-client-key.pem" ]; then
    has_key=1
  fi
  if clients_file_has_id "$clients_file" "$id"; then
    has_entry=1
  fi
  if [ "$with_key" = "0" ]; then
    if [ "$has_entry" = "1" ]; then echo both; else echo none; fi
    return 0
  fi
  if [ "$has_key" = "1" ] && [ "$has_entry" = "1" ]; then
    echo both
  elif [ "$has_key" = "0" ] && [ "$has_entry" = "0" ]; then
    echo none
  elif [ "$has_key" = "1" ]; then
    echo "entry"
  else
    echo "key"
  fi
}

# The service clients: ID and roles. One line each. The ID is the first word.
service_clients() {
  cat <<'CLIENTS'
events
audit
helpdesk events:producer email:sender email:inbound_reader
email events:producer
pager events:producer email:sender
dev_pager_admin pager:admin
CLIENTS
}

clients_added=0

# Make the missing files of the dev environment. Existing files never change.
make_files() {
  local line id roles state name value recipient out image
  clients_added=0

  # Check the state of all clients before any file changes.
  clients_file_examine "$clients_file"
  while IFS= read -r line; do
    id="${line%% *}"
    state="$(client_state "$id" 1)"
    case "$state" in
      key) die "the client $id has an entry in the clients file $clients_file but has no key file $dev_secrets_dir/$id-client-key.pem. Remove the entry, or run: bash scripts/dev.sh down --purge" ;;
      entry) die "the client $id has the key file $dev_secrets_dir/$id-client-key.pem but has no entry in the clients file $clients_file. Remove the key file, or run: bash scripts/dev.sh down --purge" ;;
    esac
  done < <(service_clients)

  # Check the port overrides before any file changes. They apply only when the env file is new.
  if [ ! -f "$env_file" ]; then
    check_port_value DEV_GRAFANA_PORT "${DEV_GRAFANA_PORT:-13000}"
    check_port_value DEV_IDENTITY_PORT "${DEV_IDENTITY_PORT:-18080}"
    check_port_value DEV_HELPDESK_PORT "${DEV_HELPDESK_PORT:-18081}"
    check_port_value DEV_MAILPIT_PORT "${DEV_MAILPIT_PORT:-18025}"
    if [ -e "$backup_dir/backup.agekey" ]; then
      die "the file $backup_dir/backup.agekey exists, but $env_file does not. Run: bash scripts/dev.sh down --purge"
    fi
  fi
  need_tools openssl

  (umask 077; mkdir -p "$dev_secrets_dir" "$backup_dir")
  chmod 0700 "$dev_dir" "$dev_secrets_dir" "$backup_dir" 2>/dev/null || true

  # Master keys.
  for name in identity events email pager; do
    if [ ! -e "$dev_secrets_dir/$name-master-key" ]; then
      openssl rand -base64 32 > "$dev_secrets_dir/$name-master-key"
      chmod 0444 "$dev_secrets_dir/$name-master-key"
      echo "made $dev_secrets_dir/$name-master-key"
    fi
  done

  # Service clients. A client with both parts missing is new.
  while IFS= read -r line; do
    id="${line%% *}"
    roles="${line#"$id"}"
    roles="${roles# }"
    if [ "$(client_state "$id" 1)" = "none" ]; then
      # shellcheck disable=SC2086
      bash "$script_dir/new-service-client.sh" --secrets-dir "$dev_secrets_dir" --clients-file "$clients_file" \
        "$id" $roles >/dev/null
      chmod 0444 "$dev_secrets_dir/$id-client-key.pem"
      clients_added=1
      echo "made the client $id"
    fi
  done < <(service_clients)

  # Other secrets.
  if [ ! -e "$dev_secrets_dir/pager-grafana-token" ]; then
    printf 'pgi_%s' "$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\r\n')" > "$dev_secrets_dir/pager-grafana-token"
    chmod 0444 "$dev_secrets_dir/pager-grafana-token"
    echo "made $dev_secrets_dir/pager-grafana-token"
  fi
  if [ ! -e "$dev_secrets_dir/helpdesk-webform-key" ]; then
    openssl rand -base64 48 > "$dev_secrets_dir/helpdesk-webform-key"
    chmod 0444 "$dev_secrets_dir/helpdesk-webform-key"
    echo "made $dev_secrets_dir/helpdesk-webform-key"
  fi

  # The env file.
  if [ ! -f "$env_file" ]; then
    make_env_file
  fi

  # The public client of the helpdesk UI. It has the redirect URI of HELPDESK_PUBLIC_BASE_URL.
  if [ "$(client_state helpdesk-ui 0)" = "none" ]; then
    bash "$script_dir/new-public-client.sh" --clients-file "$clients_file" \
      helpdesk-ui helpdesk "$(envval HELPDESK_PUBLIC_BASE_URL)" >/dev/null
    clients_added=1
    echo "made the client helpdesk-ui"
  fi

  # The age key pair of the backup job.
  if [ ! -e "$backup_dir/backup.agekey" ]; then
    image="$(backup_image)"
    [ -n "$image" ] || die "could not read the backup image from compose.yaml"
    need_tools docker
    out="$(docker run --rm --user "$(id -u)" -v "$(host_path "$PWD")/$backup_dir:/out" "$image" keygen --out /out/backup.agekey)" ||
      die "the backup keygen failed"
    chmod 0444 "$backup_dir/backup.agekey" 2>/dev/null || true
    recipient="$(printf '%s\n' "$out" | grep -o 'age1[a-z0-9]*' | head -n 1)"
    [ -n "$recipient" ] || die "the backup keygen gave no recipient"
    set_env "$env_file" BACKUP_AGE_RECIPIENT "$recipient"
    echo "made $backup_dir/backup.agekey"
  fi
}

# Make .dev/.env.dev from .env.example with the dev values.
make_env_file() {
  local tmp name value grafana identity helpdesk mailpit
  grafana="${DEV_GRAFANA_PORT:-13000}"
  identity="${DEV_IDENTITY_PORT:-18080}"
  helpdesk="${DEV_HELPDESK_PORT:-18081}"
  mailpit="${DEV_MAILPIT_PORT:-18025}"
  tmp="$(mktemp "$dev_dir/.env.dev.XXXXXX")"
  cp .env.example "$tmp"
  chmod 0600 "$tmp"
  # Each PASSWORD and GRAFANA_SECRET_KEY gets a hex value. A hex value needs no URL encoding.
  # shellcheck disable=SC2013
  for name in $(sed -n 's/^\([A-Z_]*PASSWORD\)=change-me$/\1/p;s/^\(GRAFANA_SECRET_KEY\)=change-me$/\1/p' "$tmp"); do
    value="$(openssl rand -hex 24 | tr -d '\r\n')"
    sed -i.bak "s/^${name}=change-me\$/${name}=${value}/;s/^${name}_URLENCODED=change-me\$/${name}_URLENCODED=${value}/" "$tmp"
  done
  rm -f "$tmp.bak"
  set_env "$tmp" CONSTELLATION_ENV_FILE "$env_file"
  set_env "$tmp" EMAIL_SMTP_HOST mailpit
  set_env "$tmp" EMAIL_SMTP_PORT 1025
  set_env "$tmp" EMAIL_SMTP_TLS none
  set_env "$tmp" EMAIL_SMTP_ALLOW_INSECURE true
  set_env "$tmp" HELPDESK_WEBFORM_KEY_FILE "./$dev_secrets_dir/helpdesk-webform-key"
  set_env "$tmp" IDENTITY_MASTER_KEY_FILE "./$dev_secrets_dir/identity-master-key"
  set_env "$tmp" EVENTS_SECRETS_MASTER_KEY_FILE "./$dev_secrets_dir/events-master-key"
  set_env "$tmp" EMAIL_SECRETS_MASTER_KEY_FILE "./$dev_secrets_dir/email-master-key"
  set_env "$tmp" PAGER_SECRETS_MASTER_KEY_FILE "./$dev_secrets_dir/pager-master-key"
  set_env "$tmp" PAGER_GRAFANA_TOKEN_FILE "./$dev_secrets_dir/pager-grafana-token"
  for name in events audit helpdesk email pager; do
    set_env "$tmp" "$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')_CLIENT_KEY_FILE" "./$dev_secrets_dir/$name-client-key.pem"
  done
  set_env "$tmp" IDENTITY_CLIENTS_PATH "./$clients_file"
  set_env "$tmp" GRAFANA_PORT "$grafana"
  set_env "$tmp" IDENTITY_PORT "$identity"
  set_env "$tmp" HELPDESK_PORT "$helpdesk"
  set_env "$tmp" MAILPIT_PORT "$mailpit"
  # load_env exports the keys of the env file. This beats a BIND variable in the shell and keeps all ports on loopback.
  set_env "$tmp" GRAFANA_BIND 127.0.0.1
  set_env "$tmp" IDENTITY_BIND 127.0.0.1
  set_env "$tmp" HELPDESK_BIND 127.0.0.1
  set_env "$tmp" MAILPIT_BIND 127.0.0.1
  set_env "$tmp" IDENTITY_ISSUER "http://localhost:$identity"
  set_env "$tmp" HELPDESK_PUBLIC_BASE_URL "http://localhost:$helpdesk"
  set_env "$tmp" COMPOSE_PROFILES mailpit
  set_env "$tmp" DEV_ONCALL_EMAIL oncall@example.com
  mv "$tmp" "$env_file"
  chmod 0600 "$env_file"
  echo "made $env_file"
}

# True if a process listens on the port of the host.
port_in_use() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

# Stop if a host port of the dev environment is in use.
check_ports() {
  local name port
  for name in GRAFANA_PORT IDENTITY_PORT HELPDESK_PORT MAILPIT_PORT; do
    port="$(envval "$name")"
    if port_in_use "$port"; then
      die "the port $port on the host is in use. Set another value of $name in $env_file (change IDENTITY_ISSUER or HELPDESK_PUBLIC_BASE_URL also, when you change a port of them), or stop the process that uses the port."
    fi
  done
}

# Check the states of the services. Return 0 when the stack is ready, 1 when it is not ready yet, and 2 when a
# service failed. The variable wait_reason has the reason and wait_service has the name of a failed service.
wait_reason=""
wait_service=""
check_states() {
  local states service state health code
  wait_reason=""
  wait_service=""
  states="$(dc ps -a --format '{{.Service}} {{.State}} {{.Health}} {{.ExitCode}}' | tr -d '\r')"
  for service in postgres valkey prometheus grafana identity events audit helpdesk email pager mailpit backup; do
    state="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $2 }')"
    health="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $3 }')"
    if [ "$state" = "exited" ] || [ "$state" = "dead" ] || [ "$health" = "unhealthy" ]; then
      wait_reason="$service is $state $health"
      wait_service="$service"
      return 2
    fi
    if [ "$health" != "healthy" ]; then
      wait_reason="$service is not healthy: $state $health"
      return 1
    fi
  done
  for service in otel-collector loki tempo; do
    state="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $2 }')"
    if [ "$state" = "exited" ] || [ "$state" = "dead" ]; then
      wait_reason="$service is $state"
      wait_service="$service"
      return 2
    fi
    if [ "$state" != "running" ]; then
      wait_reason="$service is not running: $state"
      return 1
    fi
  done
  for service in provision-postgres provision-valkey pager-import-grafana-source; do
    state="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $2 }')"
    code="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $NF }')"
    if [ "$state" = "exited" ] && [ "$code" != "0" ]; then
      wait_reason="$service exited with code $code"
      wait_service="$service"
      return 2
    fi
    if [ "$state" != "exited" ]; then
      wait_reason="$service did not end: $state"
      return 1
    fi
  done
  return 0
}

# Wait until the stack is ready. A failed service stops the wait at once.
wait_ready() {
  local end=$((SECONDS + up_timeout)) code
  while true; do
    code=0
    check_states || code=$?
    if [ "$code" -eq 0 ]; then
      return 0
    fi
    if [ "$code" -eq 2 ] || [ "$SECONDS" -ge "$end" ]; then
      echo "ERROR: the dev environment is not ready: $wait_reason" >&2
      dc ps -a >&2 || true
      if [ -n "$wait_service" ]; then
        dc logs --no-color --tail 50 "$wait_service" >&2 || true
      else
        dc logs --no-color --tail 20 >&2 || true
      fi
      return 1
    fi
    sleep 3
  done
}

# Run the email CLI in a one-off container. The outer limit is 120 s, when the tool timeout exists.
email_cli() {
  if command -v timeout >/dev/null 2>&1; then
    timeout --kill-after=10s 120s bash "$script_path" compose run --rm --no-deps -T email "$@" </dev/null
  else
    dc run --rm --no-deps -T email "$@" </dev/null
  fi
}

# Make the sender rule of an app. The command is idempotent and prints "created <id>" or "exists <id>".
make_sender_rule() {
  local app="$1" value="$2" out
  out="$(email_cli sender-rules create --timeout 60s --app "$app" --kind address --value "$value" 2>&1)" ||
    { printf '%s\n' "$out" | tail -n 10 >&2; die "the sender rule of the app $app failed"; }
  echo "sender rule of the app $app: $(printf '%s\n' "$out" | tr -d '\r' | grep -E '^(created|exists) ' | head -n 1 | cut -d' ' -f1)"
}

# Print the ID of the pager channel dev-oncall-email, or nothing. Argument: the token.
find_channel_id() {
  local out
  out="$(net_http pager 8080 GET /v1/notification-channels "$1" application/json "")"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "the list of channels gave status $(printf '%s\n' "$out" | http_status_of)" >&2; return 1; }
  printf '%s\n' "$out" | http_body_of | jq -r --arg n "$channel_name" '(.items // .channels // [])[] | select(.name == $n) | .id' | head -n 1
}

pager_token() {
  client_token dev_pager_admin pager "pager:channel:read pager:channel:write"
}

# Make the email channel of the on-call user, if it does not exist.
make_pager_channel() {
  local token id out status body
  token="$(pager_token)" || die "the token of dev_pager_admin failed: $token"
  id="$(find_channel_id "$token")" || die "could not list the pager channels"
  if [ -n "$id" ]; then
    echo "pager channel $channel_name: exists"
    return 0
  fi
  body="$(jq -nc --arg n "$channel_name" --arg a "$(envval DEV_ONCALL_EMAIL)" \
    '{name: $n, kind: "email", addresses: [$a], minSeverity: "warning"}')"
  out="$(net_http pager 8080 POST /v1/notification-channels "$token" application/json "$body")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "201" ] || die "the create of the pager channel gave status $status"
  echo "pager channel $channel_name: created"
}

print_urls() {
  local grafana identity helpdesk mailpit
  grafana="$(envval GRAFANA_PORT)"
  identity="$(envval IDENTITY_PORT)"
  helpdesk="$(envval HELPDESK_PORT)"
  mailpit="$(envval MAILPIT_PORT)"
  cat <<URLS
Identity:       http://localhost:$identity
Helpdesk:       http://localhost:$helpdesk
Web form:       http://localhost:$helpdesk/support
Grafana:        http://localhost:$grafana (user $(envval GRAFANA_ADMIN_USER), password is GRAFANA_ADMIN_PASSWORD in $env_file)
Mailpit:        http://localhost:$mailpit
Env file:       $env_file
URLS
}

cmd_up() {
  local running
  need_tools docker jq
  make_files
  need_env
  running="$(dc ps -q 2>/dev/null || true)"
  if [ -z "$running" ]; then
    check_ports
  fi
  # No --wait: Docker Compose 5.1.0 gives exit code 1 when a one-shot service exits.
  if ! dc up -d; then
    echo "ERROR: docker compose up failed. The states and the logs of the one-shot jobs follow." >&2
    dc ps -a >&2 || true
    dc logs --no-color --tail 40 provision-postgres provision-valkey pager-import-grafana-source >&2 || true
    exit 1
  fi
  if [ "$clients_added" -eq 1 ] && [ -n "$running" ]; then
    # Identity reads the clients file only at the start.
    dc up -d --force-recreate --no-deps identity
  fi
  wait_ready || exit 1
  make_sender_rule identity "$(envval IDENTITY_EMAIL_FROM)"
  make_sender_rule helpdesk "$(envval HELPDESK_EMAIL_FROM)"
  make_sender_rule pager "$(envval PAGER_EMAIL_FROM)"
  make_pager_channel
  echo "The dev environment is ready."
  print_urls
}

cmd_stop() {
  need_env
  dc stop
}

# Remove the containers, the networks, and the volumes of the project by label. For a project with no env file.
label_cleanup() {
  local filter="label=com.docker.compose.project=$project" ids
  ids="$(docker ps -aq --filter "$filter")"
  if [ -n "$ids" ]; then
    # shellcheck disable=SC2086
    docker rm -f -v $ids >/dev/null
  fi
  ids="$(docker network ls -q --filter "$filter")"
  if [ -n "$ids" ]; then
    # shellcheck disable=SC2086
    docker network rm $ids >/dev/null
  fi
  ids="$(docker volume ls -q --filter "$filter")"
  if [ -n "$ids" ]; then
    # shellcheck disable=SC2086
    docker volume rm $ids >/dev/null
  fi
}

cmd_down() {
  local purge=0 yes=0 answer arg
  for arg in "$@"; do
    case "$arg" in
      --purge) purge=1 ;;
      --yes) yes=1 ;;
      *) usage ;;
    esac
  done
  [ "$yes" -eq 0 ] || [ "$purge" -eq 1 ] || usage
  if [ "$purge" -eq 1 ] && [ "$yes" -eq 0 ]; then
    echo "This removes the containers, the volumes, and the folder $dev_dir/ with all secrets of the dev environment."
    printf 'Type yes to continue: '
    answer=""
    read -r answer || true
    if [ "$answer" != "yes" ]; then
      echo "Not confirmed. Nothing was removed." >&2
      exit 1
    fi
  fi
  need_tools docker
  if [ -f "$env_file" ]; then
    load_env
    dc down -v --remove-orphans
  else
    label_cleanup
  fi
  if [ "$purge" -eq 1 ]; then
    rm -rf "$dev_dir"
    echo "removed $dev_dir/"
  fi
}

cmd_status() {
  need_env
  dc ps -a
  print_urls
}

cmd_pager_test() {
  local token id out status
  need_tools docker jq openssl
  need_env
  token="$(pager_token)" || die "the token of dev_pager_admin failed: $token"
  id="$(find_channel_id "$token")" || die "could not list the pager channels"
  [ -n "$id" ] || die "the pager channel $channel_name does not exist. Run: bash scripts/dev.sh up"
  out="$(net_http pager 8080 POST "/v1/notification-channels/$id/test" "$token" application/json "")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "202" ] || die "the channel test gave status $status"
  echo "The test notification is sent. See the messages in Mailpit: http://localhost:$(envval MAILPIT_PORT)"
}

[ "$#" -ge 1 ] || usage
command_name="$1"
shift
case "$command_name" in
  up) [ "$#" -eq 0 ] || usage; cmd_up ;;
  init) [ "$#" -eq 0 ] || usage; make_files ;;
  stop) [ "$#" -eq 0 ] || usage; need_tools docker; cmd_stop ;;
  down) cmd_down "$@" ;;
  status) [ "$#" -eq 0 ] || usage; need_tools docker; cmd_status ;;
  pager-test) [ "$#" -eq 0 ] || usage; cmd_pager_test ;;
  compose) need_tools docker; need_env; dc "$@" ;;
  *) usage ;;
esac
