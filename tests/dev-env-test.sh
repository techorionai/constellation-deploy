#!/usr/bin/env bash
# Integration test of the dev environment (plan 042, I1 to I9) with live containers. It needs Docker.
#
# Usage: bash tests/dev-env-test.sh
#
# The test works in a temporary copy of the repository, so it does not touch the folder .dev/ of the user.
# It uses the project name "constellation-dev-test" and four free host ports. At the end, also after a failed
# check, it removes the containers, the volumes, and the temporary copy.
# Variable DEV_UP_TIMEOUT changes the time limit of "up" (default 1800 seconds).
set -u
export LC_ALL=C
# Stop Git Bash on Windows from changing paths in the arguments of docker.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
project=constellation-dev-test
work=""
failures=()
channel_name="dev-oncall-email"

for tool in docker jq curl openssl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: $tool is not installed"; exit 1; }
done

# shellcheck disable=SC2329
cleanup() {
  local code=$?
  if [ -n "$work" ] && [ -d "$work" ]; then
    (cd "$work" && DEV_PROJECT="$project" bash scripts/dev.sh down --purge --yes >/dev/null 2>&1)
    chmod -R u+w "$work" 2>/dev/null
    rm -rf "$work"
  fi
  local leftovers
  leftovers="$(docker ps -aq --filter "label=com.docker.compose.project=$project")$(docker volume ls -q --filter "label=com.docker.compose.project=$project")"
  if [ -n "$leftovers" ]; then
    echo "FAIL: cleanup: containers or volumes of $project stay after down"
    code=1
  else
    echo "ok: cleanup: no container or volume of $project stays"
  fi
  exit "$code"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# Run a check. Print ok or FAIL with the name. Print the output of a failed check.
run_check() {
  local name="$1"
  shift
  local output
  if output="$("$@" 2>&1)"; then
    echo "ok: $name"
  else
    echo "FAIL: $name"
    printf '%s\n' "$output" | head -n 30
    failures+=("$name")
  fi
}

# True if a process listens on the port of the host.
port_in_use() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

# Print four different free ports, one for each line.
free_ports() {
  local python_cmd
  python_cmd=""
  for candidate in python3 python; do
    if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import socket' >/dev/null 2>&1; then
      python_cmd="$candidate"
      break
    fi
  done
  if [ -n "$python_cmd" ]; then
    "$python_cmd" -c '
import socket
socks = []
for _ in range(4):
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    socks.append(s)
for s in socks:
    print(s.getsockname()[1])
' | tr -d '\r'
    return
  fi
  local found=0 port
  while [ "$found" -lt 4 ]; do
    port=$((20000 + RANDOM % 30000))
    if ! port_in_use "$port"; then
      echo "$port"
      found=$((found + 1))
    fi
  done
}

mapfile -t ports < <(free_ports)
[ "${#ports[@]}" -eq 4 ] || { echo "ERROR: could not find four free ports"; exit 1; }

work="$(mktemp -d)"
(cd "$repo_root" && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | tar xf - -C "$work" ||
  { echo "ERROR: could not copy the repository"; exit 1; }

export DEV_PROJECT="$project"
export DEV_GRAFANA_PORT="${ports[0]}" DEV_IDENTITY_PORT="${ports[1]}" DEV_HELPDESK_PORT="${ports[2]}" DEV_MAILPIT_PORT="${ports[3]}"

# Run scripts/dev.sh in the temporary copy.
dev() {
  (cd "$work" && bash scripts/dev.sh "$@")
}

# The helpers of dev.sh for the token and for the HTTP calls in the network of the stack.
dc() {
  dev compose "$@"
}
# shellcheck source=/dev/null
source "$repo_root/scripts/lib/dev-http.sh"

envval() {
  grep -E "^$1=" "$work/.dev/.env.dev" | head -n 1 | cut -d= -f2- | tr -d '\r'
}

sums() {
  (cd "$work" && find .dev -type f -exec md5sum {} + | sort)
}

mailpit_get() {
  curl -fsS "http://127.0.0.1:$(envval MAILPIT_PORT)$1"
}

# The IDs of the Mailpit messages for an address. Argument: the address.
mailpit_ids_to() {
  mailpit_get /api/v1/messages | jq -r --arg a "$1" '.messages[]? | select(any(.To[]?; .Address == $a)) | .ID'
}

mailpit_has_to() {
  mailpit_ids_to "$1" | grep -q .
}

# True if Mailpit has a test notification for an address. Argument: the address.
mailpit_has_test_to() {
  mailpit_get /api/v1/messages |
    jq -e --arg a "$1" '[.messages[]? | select(any(.To[]?; .Address == $a) and (.Subject | contains("TEST")))] | length >= 1' >/dev/null
}

# Wait for a command. Arguments: the limit in seconds, then the command.
poll() {
  local limit="$1"
  shift
  local end=$((SECONDS + limit))
  while ! "$@" >/dev/null 2>&1; do
    if [ "$SECONDS" -ge "$end" ]; then
      return 1
    fi
    sleep 3
  done
}

# The ID of the pager channel dev-oncall-email, or nothing, and the number of channels with this name.
channel_ids() {
  local token out
  token="$(client_token dev_pager_admin pager "pager:channel:read pager:channel:write")" || { echo "$token" >&2; return 1; }
  out="$(net_http pager 8080 GET /v1/notification-channels "$token" application/json "")"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "list status $(printf '%s\n' "$out" | http_status_of)" >&2; return 1; }
  printf '%s\n' "$out" | http_body_of | jq -r --arg n "$channel_name" '(.items // .channels // [])[] | select(.name == $n) | .id'
}

# Each long-running service is healthy. Each one-shot job exited with code 0.
check_states() {
  local states service state health code
  states="$(dc ps -a --format '{{.Service}} {{.State}} {{.Health}} {{.ExitCode}}' | tr -d '\r')"
  for service in postgres valkey prometheus grafana identity events audit helpdesk email pager mailpit backup; do
    health="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $3 }')"
    [ "$health" = "healthy" ] || { echo "$service is not healthy: $health"; return 1; }
  done
  for service in otel-collector loki tempo; do
    state="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $2 }')"
    [ "$state" = "running" ] || { echo "$service is not running: $state"; return 1; }
  done
  for service in provision-postgres provision-valkey pager-import-grafana-source; do
    state="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $2 }')"
    code="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $NF }')"
    { [ "$state" = "exited" ] && [ "$code" = "0" ]; } || { echo "$service did not exit with code 0: $state $code"; return 1; }
  done
}

# The IDs of the containers and the names of the volumes of the default project "constellation".
default_project_things() {
  {
    docker ps -aq --filter "label=com.docker.compose.project=constellation"
    docker volume ls -q --filter "label=com.docker.compose.project=constellation"
  } | sort
}

default_before="$(default_project_things)"

test_i1_up() {
  local code=0
  dev up >"$work/up.log" 2>&1 || code=$?
  if [ "$code" -ne 0 ]; then
    grep -v '^ \(Container\|Network\|Volume\) ' "$work/up.log" | tail -n 30
    return 1
  fi
  check_states || return 1
  # The first run made the files.
  [ -s "$work/.dev/.env.dev" ] || { echo "no .dev/.env.dev"; return 1; }
  # The output has no secret.
  if grep -qF -- "$(envval IDENTITY_DB_PASSWORD)" "$work/up.log"; then
    echo "the output of up has a password"
    return 1
  fi
}

# Set after I1, because the helpers read the env file.
set_helper_vars() {
  # shellcheck disable=SC2034
  dev_secrets_dir="$work/.dev/secrets"
  # shellcheck disable=SC2034
  dev_issuer="$(envval IDENTITY_ISSUER)"
}

test_i2_sender_rules() {
  local app value out
  for app in identity helpdesk pager; do
    case "$app" in
      identity) value="$(envval IDENTITY_EMAIL_FROM)" ;;
      helpdesk) value="$(envval HELPDESK_EMAIL_FROM)" ;;
      pager) value="$(envval PAGER_EMAIL_FROM)" ;;
    esac
    out="$(dev compose run --rm --no-deps -T email sender-rules create --timeout 60s --app "$app" --kind address --value "$value" </dev/null 2>&1)" ||
      { echo "sender-rules create for $app failed: $out"; return 1; }
    printf '%s\n' "$out" | tr -d '\r' | grep -q '^exists ' || { echo "the rule of $app is not 'exists': $out"; return 1; }
  done
}

test_i3_invite() {
  local out ids
  out="$(dev compose exec -T identity /identity invite test@example.com helpdesk:support_agent 2>&1)" || { echo "invite failed: $out"; return 1; }
  printf '%s\n' "$out" | grep -q '^invited' || { echo "invite output: $out"; return 1; }
  poll 60 mailpit_has_to test@example.com ||
    { echo "no Mailpit message to test@example.com"; return 1; }
  ids="$(mailpit_ids_to test@example.com)"
  [ "$(printf '%s\n' "$ids" | grep -c .)" = "1" ] || { echo "Mailpit has not one message: $ids"; return 1; }
  echo "$ids" > "$work/invite-id"
}

test_i4_pager() {
  local ids oncall
  ids="$(channel_ids)" || return 1
  [ "$(printf '%s\n' "$ids" | grep -c .)" = "1" ] || { echo "the channel count is not 1: $ids"; return 1; }
  dev pager-test >/dev/null 2>&1 || { echo "pager-test failed"; return 1; }
  oncall="$(envval DEV_ONCALL_EMAIL)"
  poll 90 mailpit_has_test_to "$oncall" ||
    { echo "no test notification to $oncall in Mailpit"; return 1; }
}

test_i6_labels() {
  local all labeled volumes_all volumes_labeled default_after
  all="$(docker ps -aq --filter "name=${project}-" | sort)"
  labeled="$(docker ps -aq --filter "label=com.docker.compose.project=$project" | sort)"
  [ -n "$labeled" ] || { echo "no container has the project label"; return 1; }
  [ "$all" = "$labeled" ] || { echo "a container with the project name has no project label"; return 1; }
  volumes_all="$(docker volume ls -q --filter "name=${project}_" | sort)"
  volumes_labeled="$(docker volume ls -q --filter "label=com.docker.compose.project=$project" | sort)"
  [ -n "$volumes_labeled" ] || { echo "no volume has the project label"; return 1; }
  [ "$volumes_all" = "$volumes_labeled" ] || { echo "a volume with the project name has no project label"; return 1; }
  printf '%s\n' "$volumes_labeled" | grep -q "${project}_mailpit-data" || { echo "no volume mailpit-data"; return 1; }
  default_after="$(default_project_things)"
  [ "$default_after" = "$default_before" ] || { echo "the things of the project constellation changed"; return 1; }
}

test_i9_ports() {
  local issuer discovered code
  issuer="$(envval IDENTITY_ISSUER)"
  discovered="$(curl -fsS "http://127.0.0.1:$(envval IDENTITY_PORT)/.well-known/openid-configuration" | jq -r .issuer)" ||
    { echo "no discovery document"; return 1; }
  [ "$discovered" = "$issuer" ] || { echo "the issuer is $discovered, not $issuer"; return 1; }
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$(envval HELPDESK_PORT)/")"
  [ "$code" = "200" ] || { echo "the helpdesk gave status $code"; return 1; }
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$(envval MAILPIT_PORT)/api/v1/messages")"
  [ "$code" = "200" ] || { echo "Mailpit gave status $code"; return 1; }
}

test_i8_second_up() {
  local before out
  before="$(sums)"
  out="$(dev up 2>&1)" || { printf '%s\n' "$out" | grep -v '^ \(Container\|Network\|Volume\) ' | tail -n 20; return 1; }
  printf '%s\n' "$out" | grep -q 'is in use' && { echo "up checked the ports of its own stack"; return 1; }
  [ "$(sums)" = "$before" ] || { echo "a file in .dev/ changed"; return 1; }
}

test_i5_stop_up() {
  local before ids out
  before="$(sums)"
  dev stop >/dev/null 2>&1 || { echo "stop failed"; return 1; }
  out="$(dev up 2>&1)" || { printf '%s\n' "$out" | grep -v '^ \(Container\|Network\|Volume\) ' | tail -n 20; return 1; }
  [ "$(sums)" = "$before" ] || { echo "a file in .dev/ changed"; return 1; }
  check_states || return 1
  mailpit_ids_to test@example.com | grep -qxF "$(cat "$work/invite-id")" || { echo "the Mailpit message of I3 is gone"; return 1; }
  out="$(dev compose exec -T identity /identity invite test@example.com helpdesk:support_agent 2>&1)" || { echo "invite failed: $out"; return 1; }
  printf '%s\n' "$out" | grep -q 'invited again' || { echo "the user of I3 does not exist: $out"; return 1; }
  ids="$(channel_ids)" || return 1
  [ "$(printf '%s\n' "$ids" | grep -c .)" = "1" ] || { echo "the channel count is not 1: $ids"; return 1; }
}

test_i7_down() {
  local left
  dev down >/dev/null 2>&1 || { echo "down failed"; return 1; }
  left="$(docker ps -aq --filter "label=com.docker.compose.project=$project")$(docker volume ls -q --filter "label=com.docker.compose.project=$project")$(docker network ls -q --filter "label=com.docker.compose.project=$project")"
  [ -z "$left" ] || { echo "a container, a volume, or a network stays after down"; return 1; }
  [ -s "$work/.dev/.env.dev" ] || { echo ".dev/ was removed by down"; return 1; }
  dev down --purge --yes >/dev/null 2>&1 || { echo "down --purge failed"; return 1; }
  [ ! -e "$work/.dev" ] || { echo ".dev/ stays after --purge"; return 1; }
}

run_check "I1: dev.sh up from an empty .dev/ starts a healthy stack" test_i1_up
set_helper_vars
if [ -s "$work/.dev/.env.dev" ]; then
  run_check "I2: the sender rules exist after up" test_i2_sender_rules
  run_check "I3: an invite goes to Mailpit" test_i3_invite
  run_check "I4: the pager channel exists and a test notification goes to Mailpit" test_i4_pager
  run_check "I6: the containers and volumes have the project label" test_i6_labels
  run_check "I9: the published ports work on the host" test_i9_ports
  run_check "I8: a second up on a running stack changes nothing" test_i8_second_up
  run_check "I5: a stop and an up keep the data" test_i5_stop_up
  run_check "I7: down removes the project, and --purge removes .dev/" test_i7_down
fi

if [ "${#failures[@]}" -ne 0 ]; then
  echo "dev-env-test: failed checks: ${failures[*]}"
  exit 1
fi
echo "dev-env-test: all checks passed"
