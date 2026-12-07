#!/usr/bin/env bash
# Smoke test of the Compose project with live containers.
#
# Usage: bash scripts/smoke-test.sh
#
# The script uses the project name "constellation-smoke" and the env file tests/smoke.env.
# It runs on the host and in GitHub CI. Do not run it under "act": a relative bind mount does
# not work under "act" with a Docker Desktop host.
# All checks run inside the Compose network with "docker compose exec" or "docker compose run",
# not through host ports. At the end, also after a failed check, the script removes the
# containers and the volumes of the project.
set -u

# Stop Git Bash on Windows from changing paths in the arguments of docker.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

# Check the limit of I1 before the cleanup trap and before any docker command.
# Only a positive integer with no leading zero is valid. Bash reads 08 as an octal number.
if [ -n "${SMOKE_UP_TIMEOUT+x}" ] && ! [[ "$SMOKE_UP_TIMEOUT" =~ ^[1-9][0-9]*$ ]]; then
  echo "ERROR: SMOKE_UP_TIMEOUT must be a positive integer with no leading zero (seconds), got: '$SMOKE_UP_TIMEOUT'" >&2
  exit 2
fi

project=constellation-smoke
env_file=tests/smoke.env
extra_env_file=tests/.smoke-extra.env
key_dir=""
failures=()

# After 026-S2, webform_on is 1. Later calls then keep compose.webform.yaml, so Compose does not recreate the
# helpdesk with the web form off. A call that gives its own -f option keeps its own files.
webform_on=0
dc() {
  local arg
  if [ "$webform_on" = "1" ]; then
    for arg in "$@"; do
      [ "$arg" = "-f" ] && { docker compose -p "$project" --env-file "$env_file" "$@"; return; }
    done
    docker compose -p "$project" --env-file "$env_file" -f compose.yaml -f compose.webform.yaml "$@"
    return
  fi
  docker compose -p "$project" --env-file "$env_file" "$@"
}

# Read a value from tests/smoke.env. The file is not a shell file, so the script does not source it.
envval() {
  grep -E "^$1=" "$env_file" | head -n 1 | cut -d= -f2-
}

# I16: remove the project, also after a failed check, and examine that nothing stays.
cleanup() {
  local code=$?
  dc down -v --remove-orphans >/dev/null 2>&1
  rm -f "$extra_env_file"
  if [ -n "$key_dir" ]; then
    rm -rf "$key_dir"
  fi
  local containers volumes
  if [ -n "$key_dir" ] && [ -e "$key_dir" ]; then
    echo "FAIL: I16: the temporary key folder stays after the cleanup"
    code=1
  elif [ -n "$key_dir" ]; then
    echo "ok: I16: the temporary key folder is removed"
  fi
  containers="$(docker ps -aq --filter "label=com.docker.compose.project=$project")"
  volumes="$(docker volume ls -q --filter "label=com.docker.compose.project=$project")"
  if [ -n "$containers$volumes" ]; then
    echo "FAIL: I16: containers or volumes of $project stay after docker compose down -v"
    code=1
  else
    echo "ok: I16: no container or volume of $project stays"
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
    printf '%s\n' "$output" | head -n 20
    failures+=("$name")
  fi
}

# Run a command many times until it succeeds or the time limit ends.
poll() {
  local limit="$1"
  shift
  local end=$((SECONDS + limit))
  while ! "$@" >/dev/null 2>&1; do
    if [ "$SECONDS" -ge "$end" ]; then
      return 1
    fi
    sleep 2
  done
}

# PostgreSQL. Arguments: user, password, database, then arguments for psql.
pg() {
  local user="$1" password="$2" database="$3"
  shift 3
  dc exec -T -e PGPASSWORD="$password" postgres \
    psql -h postgres -U "$user" -d "$database" -v ON_ERROR_STOP=1 -tA "$@"
}

# Valkey. Arguments: user, password, then the command.
vk() {
  local user="$1" password="$2"
  shift 2
  dc exec -T -e REDISCLI_AUTH="$password" valkey valkey-cli --user "$user" "$@"
}

# Valkey as the admin user.
vk_admin() {
  dc exec -T -e REDISCLI_AUTH="$(envval VALKEY_ADMIN_PASSWORD)" valkey valkey-cli "$@"
}

# curl in the grafana container. The container has curl and is in the Compose network.
gcurl() {
  dc exec -T grafana curl "$@"
}

expect_output() {
  # Arguments: expected text, then the command. The command can fail.
  local want="$1" output
  shift
  output="$("$@" 2>&1)"
  if ! printf '%s' "$output" | grep -qF -- "$want"; then
    echo "expected text: $want"
    echo "output: $output"
    return 1
  fi
}

# Arguments: expected output, then the command. The whole output must be equal to the text.
# A substring match is not enough: an error text can have the same letters.
expect_exact() {
  local want="$1" output
  shift
  output="$("$@" 2>&1 | tr -d '\r')" || true
  if [ "$output" != "$want" ]; then
    echo "expected output: $want"
    echo "output: $output"
    return 1
  fi
}

# ACL DRYRUN as the admin user. An allowed command gives exactly OK. A refused command gives a
# text that has "no permissions". The text is not an error reply. Arguments: user, then the command.
acl_allowed() {
  expect_exact OK vk_admin ACL DRYRUN "$@"
}
acl_refused() {
  expect_output "no permissions" vk_admin ACL DRYRUN "$@"
}

# No user except the admin user (named default) can run SREM on an audit key. ACL DRYRUN uses the rules of the
# user, with all selectors and all categories, so a category such as +@set or +@write also fails.
no_srem_selector() {
  local users user key
  users="$(vk_admin ACL USERS 2>&1 | tr -d '\r')"
  if [ -z "$users" ] || ! printf '%s\n' "$users" | grep -qx audit; then
    echo "the list of ACL users has no user audit: $users"
    return 1
  fi
  for user in $users; do
    [ "$user" = "default" ] && continue
    for key in audit.apps audit.streams; do
      acl_refused "$user" SREM "$key" x || { echo "user $user can run SREM on $key"; return 1; }
    done
  done
}

# I61: no user can use the old set audit.streams. ACL DRYRUN uses all selectors and categories.
test_no_audit_streams_access() {
  local users user
  users="$(vk_admin ACL USERS 2>&1 | tr -d '\r')"
  if [ -z "$users" ] || ! printf '%s\n' "$users" | grep -qx audit; then
    echo "the list of ACL users has no user audit: $users"
    return 1
  fi
  for user in $users; do
    [ "$user" = "default" ] && continue
    acl_refused "$user" SADD audit.streams x || { echo "user $user can run SADD on audit.streams"; return 1; }
    acl_refused "$user" SSCAN audit.streams 0 || { echo "user $user can run SSCAN on audit.streams"; return 1; }
    acl_refused "$user" SMEMBERS audit.streams || { echo "user $user can run SMEMBERS on audit.streams"; return 1; }
    acl_refused "$user" DEL audit.streams || { echo "user $user can run DEL on audit.streams"; return 1; }
  done
  if vk_admin ACL LIST 2>&1 | tr -d '\r' | grep -F 'audit.streams' | grep -v '^user default ' >/dev/null; then
    echo "a rule of ACL LIST has the text audit.streams"
    return 1
  fi
}

# SISMEMBER audit.apps as the admin user. Arguments: name, expected reply (0 or 1).
expect_registered() {
  expect_exact "$2" vk_admin SISMEMBER audit.apps "$1"
}

# The checks of the audit.apps ACL for the reader and one producer. Arguments: reader, producer.
check_audit_apps_acl() {
  acl_allowed "$1" SSCAN audit.apps 0 || return 1
  acl_refused "$1" SREM audit.apps x || return 1
  acl_refused "$1" SADD audit.apps x || return 1
  acl_refused "$2" SADD audit.apps x || return 1
  acl_refused "$2" SSCAN audit.apps 0 || return 1
  acl_refused "$2" SREM audit.apps x || return 1
  no_srem_selector
}

expect_refused() {
  # Arguments: expected text, then the command. The command must fail.
  local want="$1" output
  shift
  if output="$("$@" 2>&1)"; then
    echo "the command did not fail: $output"
    return 1
  fi
  if ! printf '%s' "$output" | grep -qF -- "$want"; then
    echo "expected text: $want"
    echo "output: $output"
    return 1
  fi
}

# I2 (and I18): connect to the own database, make a table, use advisory locks.
test_postgres_own() {
  local svc="$1" password="$2"
  pg "$svc" "$password" "$svc" \
    -c 'CREATE TABLE IF NOT EXISTS smoke_t (id int)' \
    -c 'SELECT pg_advisory_lock(42)' \
    -c 'SELECT pg_advisory_unlock(42)' >/dev/null
}

# I5: SET, GET, and XADD in the own key prefix.
test_valkey_own() {
  local svc="$1" password="$2"
  expect_exact OK vk "$svc" "$password" SET "$svc:k" v || return 1
  expect_exact v vk "$svc" "$password" GET "$svc:k" || return 1
  vk "$svc" "$password" XADD "$svc:s" '*' f v >/dev/null
}

http_ready() {
  gcurl -fsS -o /dev/null "$1"
}

# I1: start the project and wait for the states.
# The script does not use "up --wait". Compose 5 stops "up --wait" with an error when a
# one-shot service exits, also with exit code 0, if no other service depends on it.
# A service of a later idea depends on both provisioning services, and then "--wait" works.
# The limit is SMOKE_UP_TIMEOUT seconds. The default is 1800 (30 minutes). The first start of
# Grafana runs about 800 database migrations. On Docker Desktop or a hard disk drive it can take
# about 8 minutes, and the Grafana start period is 15 minutes. The limit must be longer than that.
test_up() {
  local end=$((SECONDS + ${SMOKE_UP_TIMEOUT:-1800}))
  local up_output
  if ! up_output="$(dc up -d 2>&1)"; then
    # Show the end of the output, the states, and the logs of the one-shot and pager containers.
    # The check runner shows only the first lines of the output of a failed check.
    printf '%s\n' "$up_output" | tail -n 30
    dc ps -a
    dc logs --tail 40 pager-import-grafana-source pager provision-postgres provision-valkey
    return 1
  fi
  until check_states >/dev/null 2>&1; do
    if [ "$SECONDS" -ge "$end" ]; then
      check_states
      dc ps -a
      dc logs --tail 40
      return 1
    fi
    sleep 3
  done
}

# Each long-running service with a health check is healthy. The collector, Loki, and Tempo
# are running. Both provisioning services exited with code 0.
check_states() {
  local states service state health code
  states="$(dc ps -a --format '{{.Service}} {{.State}} {{.Health}} {{.ExitCode}}')"
  for service in postgres valkey prometheus grafana identity events audit helpdesk email pager mailpit backup; do
    health="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $3 }')"
    if [ "$health" != "healthy" ]; then
      echo "$service is not healthy: $health"
      return 1
    fi
  done
  for service in otel-collector loki tempo webhook-receiver; do
    state="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $2 }')"
    if [ "$state" != "running" ]; then
      echo "$service is not running: $state"
      return 1
    fi
  done
  for service in provision-postgres provision-valkey pager-import-grafana-source; do
    state="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $2 }')"
    code="$(printf '%s\n' "$states" | awk -v s="$service" '$1 == s { print $NF }')"
    if [ "$state" != "exited" ] || [ "$code" != "0" ]; then
      echo "$service did not exit with code 0: $state $code"
      return 1
    fi
  done
}

# I17: the ready endpoints of the services with no Compose health check.
test_ready_endpoints() {
  local url
  for url in http://otel-collector:13133/ http://loki:3100/ready http://tempo:3200/ready; do
    if ! poll 120 http_ready "$url"; then
      echo "not ready in 120 seconds: $url"
      return 1
    fi
  done
}

# I8: the Valkey settings.
test_valkey_settings() {
  expect_output yes vk_admin CONFIG GET appendonly || return 1
  expect_output noeviction vk_admin CONFIG GET maxmemory-policy || return 1
  # Plan 030 I1. The output of CONFIG GET is the name and the value on two lines. The value of save is empty,
  # so the whole output is only "save". expect_exact is necessary, because expect_output matches an empty text.
  expect_exact "save" vk_admin CONFIG GET save || return 1
  expect_exact "appendfsync
everysec" vk_admin CONFIG GET appendfsync || return 1
  expect_exact "no-appendfsync-on-rewrite
yes" vk_admin CONFIG GET no-appendfsync-on-rewrite || return 1
  expect_exact "latency-monitor-threshold
100" vk_admin CONFIG GET latency-monitor-threshold
}

# I20: commands that Valkey does not filter by key pattern are refused.
test_valkey_unfiltered_commands() {
  local password
  password="$(envval SMOKE_A_VALKEY_PASSWORD)"
  expect_output NOPERM vk smoke_a "$password" SCAN 0 || return 1
  expect_output NOPERM vk smoke_a "$password" RANDOMKEY || return 1
  expect_output NOPERM vk smoke_a "$password" DBSIZE || return 1
  expect_output NOPERM vk smoke_a "$password" MEMORY STATS
}

# I9: run both provisioning services again.
test_reprovision() {
  dc run --rm --no-deps -T provision-postgres || return 1
  dc run --rm --no-deps -T provision-valkey || return 1
  test_postgres_own smoke_a "$(envval SMOKE_A_DB_PASSWORD)" || return 1
  test_valkey_own smoke_a "$(envval SMOKE_A_VALKEY_PASSWORD)"
}

# I10: restart Valkey. The ACL users stay.
test_valkey_restart() {
  # Plan 030 I3 (D11). A known entry must stay after the restart, because the AOF is the only persistence method.
  local entry_id length_before
  entry_id="$(vk_admin XADD smoke:aof-restart '*' check i10 | tr -d '\r')"
  if [ -z "$entry_id" ]; then
    echo "XADD to smoke:aof-restart gave no entry ID"
    return 1
  fi
  length_before="$(vk_admin XLEN smoke:aof-restart | tr -d '\r')"
  dc restart valkey || return 1
  dc up -d --wait valkey || return 1
  test_valkey_own smoke_a "$(envval SMOKE_A_VALKEY_PASSWORD)" || return 1
  expect_exact "$length_before" vk_admin XLEN smoke:aof-restart || return 1
  expect_output "$entry_id" vk_admin XRANGE smoke:aof-restart "$entry_id" "$entry_id" || return 1
  vk_admin DEL smoke:aof-restart >/dev/null
}

# I19: valkey-server does not run as root.
test_valkey_not_root() {
  local uids uid
  uids="$(dc exec -T valkey grep '^Uid:' /proc/1/status)" || return 1
  for uid in $(printf '%s' "$uids" | cut -f2-); do
    if [ "$uid" = "0" ]; then
      echo "process 1 runs as root: $uids"
      return 1
    fi
  done
}

# I11: the flow for a new service.
test_new_service() {
  local pw_db="smoke-c-db-pw" pw_valkey="smoke-c-valkey-pw"
  sed -e "s|^CONSTELLATION_ENV_FILE=.*|CONSTELLATION_ENV_FILE=$extra_env_file|" \
    -e 's|^CONSTELLATION_SERVICES=.*|CONSTELLATION_SERVICES=smoke_a,smoke_b,identity,events,audit,smoke_c|' \
    -e 's|^VALKEY_SCRIPTING_SERVICES=.*|VALKEY_SCRIPTING_SERVICES=|' \
    -e 's|^EVENT_STREAM_CONSUMERS=.*|EVENT_STREAM_CONSUMERS=events:*,smoke_a:smoke_b|' \
    "$env_file" > "$extra_env_file"
  {
    echo "SMOKE_C_DB_PASSWORD=$pw_db"
    echo "SMOKE_C_VALKEY_PASSWORD=$pw_valkey"
  } >> "$extra_env_file"
  local output
  output="$(docker compose -p "$project" --env-file "$extra_env_file" run --rm --no-deps -T provision-postgres 2>&1)" \
    || { printf '%s\n' "$output"; return 1; }
  output="$output
$(docker compose -p "$project" --env-file "$extra_env_file" run --rm --no-deps -T provision-valkey 2>&1)" \
    || { printf '%s\n' "$output"; return 1; }
  # R18: the output of the provisioning of smoke_c has no password of smoke_c.
  if printf '%s' "$output" | grep -qF -e "$pw_db" -e "$pw_valkey"; then
    echo "the output of the provisioning has a password of smoke_c"
    return 1
  fi
  test_postgres_own smoke_c "$pw_db" || return 1
  expect_registered smoke_c 1 || return 1
  test_valkey_own smoke_c "$pw_valkey"
}

random_hex() {
  od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'
}

# Send one OTLP HTTP request from the postgres container. This container is on the network
# "services" only, like a business service. Arguments: signal path, JSON body.
otlp_post() {
  dc exec -T postgres wget -q -T 10 -O /dev/null --header 'Content-Type: application/json' \
    --post-data "$2" "http://otel-collector:4318/v1/$1"
}

# I12: one trace, one metric, and one log record go through the collector.
test_telemetry() {
  local now trace_id span_id marker resource
  now="$(date +%s)000000000"
  trace_id="$(random_hex 16)"
  span_id="$(random_hex 8)"
  marker="smoke-log-$(random_hex 4)"
  resource='"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"smoke-test"}}]}'

  otlp_post traces "{\"resourceSpans\":[{$resource,\"scopeSpans\":[{\"scope\":{\"name\":\"smoke\"},\"spans\":[{\"traceId\":\"$trace_id\",\"spanId\":\"$span_id\",\"name\":\"smoke-span\",\"kind\":1,\"startTimeUnixNano\":\"$now\",\"endTimeUnixNano\":\"$now\"}]}]}]}" || return 1
  otlp_post metrics "{\"resourceMetrics\":[{$resource,\"scopeMetrics\":[{\"scope\":{\"name\":\"smoke\"},\"metrics\":[{\"name\":\"smoke_test_gauge\",\"gauge\":{\"dataPoints\":[{\"timeUnixNano\":\"$now\",\"asDouble\":1}]}}]}]}]}" || return 1
  otlp_post logs "{\"resourceLogs\":[{$resource,\"scopeLogs\":[{\"scope\":{\"name\":\"smoke\"},\"logRecords\":[{\"timeUnixNano\":\"$now\",\"severityText\":\"INFO\",\"body\":{\"stringValue\":\"$marker\"},\"traceId\":\"$trace_id\",\"spanId\":\"$span_id\"}]}]}]}" || return 1

  poll 60 gcurl -fsS -o /dev/null "http://tempo:3200/api/traces/$trace_id" \
    || { echo "Tempo has no trace $trace_id in 60 seconds"; return 1; }
  poll 60 prometheus_has_metric \
    || { echo "Prometheus has no metric smoke_test_gauge in 60 seconds"; return 1; }
  poll 60 loki_has_log "$marker" \
    || { echo "Loki has no log line $marker in 60 seconds"; return 1; }
}

prometheus_has_metric() {
  gcurl -fsS -G --data-urlencode 'query=smoke_test_gauge{job="smoke-test"}' \
    http://prometheus:9090/api/v1/query | grep -q '"smoke_test_gauge"'
}

loki_has_log() {
  gcurl -fsS -G --data-urlencode 'query={service_name="smoke-test"}' \
    http://loki:3100/loki/api/v1/query_range | grep -qF -- "$1"
}

# I22: a container on the network "services" cannot reach the stores. It reaches the collector.
test_network_isolation() {
  local url output
  for url in http://loki:3100/ready http://tempo:3200/ready http://prometheus:9090/-/ready; do
    if output="$(dc exec -T postgres wget -q -T 5 -O /dev/null "$url" 2>&1)"; then
      echo "a container on the network services reaches $url"
      return 1
    fi
    if ! printf '%s' "$output" | grep -qF 'bad address'; then
      echo "expected a name error for $url, got: $output"
      return 1
    fi
  done
  otlp_post logs '{"resourceLogs":[]}' || { echo "the collector does not accept an OTLP request"; return 1; }
}

# I23: the scripts reject the placeholder, a short password, and white space in a Valkey password.
# The command line of "docker compose run" has test values. They are not real passwords.
test_weak_passwords() {
  local weak msg
  for weak in change-me short-pw; do
    msg=placeholder
    [ "$weak" = short-pw ] && msg="too short"
    expect_refused "$msg" dc run --rm --no-deps -T -e "SMOKE_A_DB_PASSWORD=$weak" provision-postgres || return 1
    expect_refused "$msg" dc run --rm --no-deps -T -e "POSTGRES_PASSWORD=$weak" provision-postgres || return 1
    expect_refused "$msg" dc run --rm --no-deps -T -e "SMOKE_A_VALKEY_PASSWORD=$weak" provision-valkey || return 1
    expect_refused "$msg" dc run --rm --no-deps -T -e "VALKEY_ADMIN_PASSWORD=$weak" provision-valkey || return 1
    expect_refused "$msg" dc run --rm --no-deps -T -e "POSTGRES_PASSWORD=$weak" postgres || return 1
    expect_refused "$msg" dc run --rm --no-deps -T -e "VALKEY_ADMIN_PASSWORD=$weak" valkey || return 1
    expect_refused "$msg" dc run --rm --no-deps -T -e "GF_SECURITY_ADMIN_PASSWORD=$weak" grafana || return 1
    expect_refused "$msg" dc run --rm --no-deps -T -e "GF_SECURITY_SECRET_KEY=$weak" grafana || return 1
  done
  expect_refused "white space" dc run --rm --no-deps -T \
    -e "SMOKE_A_VALKEY_PASSWORD=has a space inside" provision-valkey || return 1
  # The refused runs changed nothing: the passwords of smoke_a still work.
  test_postgres_own smoke_a "$(envval SMOKE_A_DB_PASSWORD)" || return 1
  test_valkey_own smoke_a "$(envval SMOKE_A_VALKEY_PASSWORD)"
}

# I13: Grafana health and data sources.
test_grafana() {
  local user password sources
  user="$(envval GRAFANA_ADMIN_USER)"
  password="$(envval GRAFANA_ADMIN_PASSWORD)"
  gcurl -fsS http://localhost:3000/api/health | grep -Eq '"database":[[:space:]]*"ok"' \
    || { echo "Grafana health is not ok"; return 1; }
  sources="$(gcurl -fsS -u "$user:$password" http://localhost:3000/api/datasources)" || return 1
  local name
  for name in prometheus loki tempo; do
    if ! printf '%s' "$sources" | grep -Eq "\"uid\":[[:space:]]*\"$name\""; then
      echo "Grafana has no data source $name"
      return 1
    fi
  done
}

# I14: no anonymous access.
test_grafana_anonymous() {
  local code
  code="$(gcurl -s -o /dev/null -w '%{http_code}' http://localhost:3000/api/datasources)" || return 1
  if [ "$code" != "401" ]; then
    echo "expected HTTP 401, got $code"
    return 1
  fi
}

# I15: the logs of the provisioning services have no password.
test_no_password_in_logs() {
  local logs line password
  logs="$(dc logs provision-postgres provision-valkey 2>&1)" || return 1
  while IFS= read -r line; do
    password="${line#*=}"
    if printf '%s' "$logs" | grep -qF -- "$password"; then
      echo "a log has the value of ${line%%=*}"
      return 1
    fi
  done < <(grep -E '^[A-Za-z0-9_]*_PASSWORD=' "$env_file")
}

# Make the keys in a temporary folder with the procedures of docs/identity.md and the other service pages: the master key of
# identity, and the client keys and the clients file of the events and audit services (scripts/new-service-client.sh).
# The folder has mode 0700 and each key file has mode 0444, so the container user can read it.
# The script exports the paths. A shell variable overrides the env file.
make_keys() {
  key_dir="$(mktemp -d)" || return 1
  chmod 0700 "$key_dir"
  openssl rand -base64 32 > "$key_dir/identity-master-key" || return 1
  chmod 0444 "$key_dir/identity-master-key"
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    events >/dev/null || return 1
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    audit >/dev/null || return 1
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    helpdesk events:producer email:sender email:inbound_reader >/dev/null || return 1
  # The smoke client calls the helpdesk and reads the event catalog. Only the host reads its key.
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    smoke_helpdesk helpdesk:support_agent events:reader >/dev/null || return 1
  # The public client of the helpdesk UI (plan 024 D4). It has the redirect URI of HELPDESK_PUBLIC_BASE_URL.
  bash scripts/new-public-client.sh --clients-file "$key_dir/identity-clients.yaml" \
    helpdesk-ui helpdesk "$(envval HELPDESK_PUBLIC_BASE_URL)" >/dev/null || return 1
  # The email service has one client for its events and a master key for its secrets store. The
  # smoke clients smoke_email (role sender) and smoke_email_admin (role admin) call it.
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    email events:producer >/dev/null || return 1
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    smoke_email email:sender >/dev/null || return 1
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    smoke_email_admin email:admin >/dev/null || return 1
  # The smoke client smoke_identity_admin revokes API tokens. It has the role identity:admin. Only the host reads its key.
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    smoke_identity_admin identity:admin >/dev/null || return 1
  # The pager has one client for its events. The smoke clients smoke_pager_reporter (role reporter) and
  # smoke_pager_responder (role responder) call it.
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    pager events:producer email:sender >/dev/null || return 1
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    smoke_pager_reporter pager:reporter >/dev/null || return 1
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    smoke_pager_responder pager:responder events:reader >/dev/null || return 1
  # The smoke client smoke_pager_admin manages the notification channels (role pager:admin).
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    smoke_pager_admin pager:admin >/dev/null || return 1
  # The intake token of Grafana for the pager. Grafana (UID 472) and the pager (UID 65532) read it, so the file
  # has the mode 0444, as the key files.
  printf 'pgi_%s' "$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\r\n')" > "$key_dir/pager-grafana-token" || return 1
  chmod 0444 "$key_dir/pager-grafana-token"
  chmod 0444 "$key_dir/pager-client-key.pem"
  # The smoke client smoke_webhooks has the role webhook_admin of the events service only.
  bash scripts/new-service-client.sh --secrets-dir "$key_dir" --clients-file "$key_dir/identity-clients.yaml" \
    smoke_webhooks events:webhook_admin >/dev/null || return 1
  openssl rand -base64 32 > "$key_dir/events-master-key" || return 1
  chmod 0444 "$key_dir/events-master-key"
  openssl rand -base64 32 > "$key_dir/pager-master-key" || return 1
  chmod 0444 "$key_dir/pager-master-key"
  openssl rand -base64 32 > "$key_dir/email-master-key" || return 1
  chmod 0444 "$key_dir/email-master-key"
  chmod 0444 "$key_dir/email-client-key.pem"
  chmod 0444 "$key_dir/helpdesk-client-key.pem"
  # Plan 026 D6: the challenge key of the web form. The helpdesk reads it with the user 65532.
  openssl rand -base64 48 > "$key_dir/helpdesk-webform-key" || return 1
  chmod 0444 "$key_dir/helpdesk-webform-key"
  chmod 0444 "$key_dir/audit-client-key.pem"
  chmod 0444 "$key_dir/events-client-key.pem"
  # Docker on Windows needs a Windows path. Git Bash gives one with cygpath.
  local host_dir="$key_dir"
  if command -v cygpath >/dev/null 2>&1; then
    host_dir="$(cygpath -m "$key_dir")"
  fi
  IDENTITY_MASTER_KEY_FILE="$host_dir/identity-master-key"
  EVENTS_CLIENT_KEY_FILE="$host_dir/events-client-key.pem"
  AUDIT_CLIENT_KEY_FILE="$host_dir/audit-client-key.pem"
  HELPDESK_CLIENT_KEY_FILE="$host_dir/helpdesk-client-key.pem"
  HELPDESK_WEBFORM_KEY_FILE="$host_dir/helpdesk-webform-key"
  EMAIL_CLIENT_KEY_FILE="$host_dir/email-client-key.pem"
  EMAIL_SECRETS_MASTER_KEY_FILE="$host_dir/email-master-key"
  EVENTS_SECRETS_MASTER_KEY_FILE="$host_dir/events-master-key"
  PAGER_CLIENT_KEY_FILE="$host_dir/pager-client-key.pem"
  PAGER_GRAFANA_TOKEN_FILE="$host_dir/pager-grafana-token"
  PAGER_SECRETS_MASTER_KEY_FILE="$host_dir/pager-master-key"
  IDENTITY_CLIENTS_PATH="$host_dir/identity-clients.yaml"
  # Plan 023 D4: the age key pair of the backup job. keygen runs with the user of the host, so it can write in the folder.
  # The recipient goes to the backup job. The identity file goes to the restore job.
  docker run --rm --user "$(id -u)" -v "$host_dir:/out" "$(backup_image)" keygen --out /out/backup.agekey \
    > "$key_dir/backup-recipient" || return 1
  chmod 0444 "$key_dir/backup.agekey"
  BACKUP_AGE_RECIPIENT="$(grep -o 'age1[a-z0-9]*' "$key_dir/backup-recipient" | head -n 1)"
  [ -n "$BACKUP_AGE_RECIPIENT" ] || { echo "keygen gave no recipient"; return 1; }
  BACKUP_AGE_IDENTITY_FILE="$host_dir/backup.agekey"
  export BACKUP_AGE_RECIPIENT BACKUP_AGE_IDENTITY_FILE
  export IDENTITY_MASTER_KEY_FILE EVENTS_CLIENT_KEY_FILE AUDIT_CLIENT_KEY_FILE HELPDESK_CLIENT_KEY_FILE IDENTITY_CLIENTS_PATH
  export EMAIL_CLIENT_KEY_FILE EMAIL_SECRETS_MASTER_KEY_FILE EVENTS_SECRETS_MASTER_KEY_FILE HELPDESK_WEBFORM_KEY_FILE
  export PAGER_CLIENT_KEY_FILE PAGER_GRAFANA_TOKEN_FILE PAGER_SECRETS_MASTER_KEY_FILE
}

# Read a URL from the container postgres. It is in the network "services", like a business service.
svc_get() {
  dc exec -T postgres wget -q -T 10 -O - "$1"
}

# I30 (identity) and I48 (events): the URL-encoded database password decodes to the database
# password. The password has characters that need encoding, so a wrong encoded value stops the
# service from connecting. The argument is the prefix of the variable names.
check_password_encoding() {
  local prefix="$1" plain encoded decoded
  plain="$(envval "${prefix}_DB_PASSWORD")"
  encoded="$(envval "${prefix}_DB_PASSWORD_URLENCODED")"
  if [ "$plain" = "$encoded" ]; then
    echo "the test password does not need encoding"
    return 1
  fi
  decoded="$(printf '%b' "${encoded//%/\\x}")"
  if [ "$decoded" != "$plain" ]; then
    echo "the encoded password does not decode to ${prefix}_DB_PASSWORD"
    return 1
  fi
}

test_identity_password_encoding() {
  check_password_encoding IDENTITY
}

test_events_password_encoding() {
  check_password_encoding EVENTS
}

# I25: the JWKS has one public ES256 key and no private part.
test_identity_jwks() {
  local jwks count
  jwks="$(svc_get http://identity:8080/.well-known/jwks.json)" || return 1
  count="$(printf '%s' "$jwks" | grep -o '"kty"' | wc -l | tr -d ' ')"
  if [ "$count" != "1" ]; then
    echo "expected one key, got $count: $jwks"
    return 1
  fi
  local want
  for want in '"kty"[[:space:]]*:[[:space:]]*"EC"' '"crv"[[:space:]]*:[[:space:]]*"P-256"' '"alg"[[:space:]]*:[[:space:]]*"ES256"'; do
    if ! printf '%s' "$jwks" | grep -Eq "$want"; then
      echo "the JWKS does not match $want: $jwks"
      return 1
    fi
  done
  if printf '%s' "$jwks" | grep -Eq '"d"[[:space:]]*:'; then
    echo "the JWKS has a private key part"
    return 1
  fi
}

# I26: the discovery document has the issuer.
test_identity_discovery() {
  local doc issuer
  issuer="$(envval IDENTITY_ISSUER)"
  doc="$(svc_get http://identity:8080/.well-known/openid-configuration)" || return 1
  if ! printf '%s' "$doc" | grep -Eq "\"issuer\"[[:space:]]*:[[:space:]]*\"$issuer\""; then
    echo "the issuer is not $issuer: $doc"
    return 1
  fi
}

# I27: the log has one record about the setup link. It has no link and no token.
test_identity_setup_log() {
  local logs count
  logs="$(dc logs identity 2>&1 | tr -d '\r')" || return 1
  count="$(printf '%s\n' "$logs" | grep -cF 'identity: first-admin setup link')"
  if [ "$count" != "1" ]; then
    echo "expected one setup link record, got $count"
    return 1
  fi
  if printf '%s' "$logs" | grep -qF '/setup?token='; then
    echo "the log has a setup link"
    return 1
  fi
}

# I29: the log has no password and no master key.
test_identity_no_secret_in_logs() {
  local logs value name
  logs="$(dc logs identity 2>&1)" || return 1
  # I35 stores a test client secret. It must not be in the log, and not in the stderr of I35.
  if printf '%s' "$logs" | grep -qF -- "$idp_test_secret"; then
    echo "the log has the test client secret"
    return 1
  fi
  if [ -f "$key_dir/idp-stderr" ] && grep -qF -- "$idp_test_secret" "$key_dir/idp-stderr"; then
    echo "the stderr of set-idp-secret has the test client secret"
    return 1
  fi
  for name in IDENTITY_DB_PASSWORD IDENTITY_VALKEY_PASSWORD; do
    value="$(envval "$name")"
    if printf '%s' "$logs" | grep -qF -- "$value"; then
      echo "the log has the value of $name"
      return 1
    fi
  done
  value="$(tr -d '\r\n' < "$key_dir/identity-master-key")"
  if printf '%s' "$logs" | grep -qF -- "$value"; then
    echo "the log has the master key"
    return 1
  fi
}

# I31: the rate limit of GET /setup. The bucket setup_invite gives 10 requests in 15 minutes for one
# IP. Request 11 must get 429 and a Retry-After header. The requests have a bad token and no
# Sec-Fetch-* header, so the cross-site check of identity does not give 403. This is the only
# check that calls /setup.
test_identity_setup_rate_limit() {
  local i out code
  for i in 1 2 3 4 5 6 7 8 9 10 11; do
    # BusyBox wget does not print all headers of an error response. Thus the request is raw HTTP
    # through nc in the postgres container, which is in the network "services". The sleep keeps
    # the connection open. Without it, nc closes the connection and identity cancels the request.
    out="$(dc exec -T postgres sh -c \
      "(printf 'GET /setup?token=smoke-bad-token HTTP/1.0\r\nHost: identity:8080\r\n\r\n'; sleep 1) | nc -w 5 identity 8080" \
      2>&1 | tr -d '\r')" || true
    code="$(printf '%s\n' "$out" | sed -n 's/^ *HTTP\/[0-9.]* \([0-9]*\).*/\1/p' | head -n 1)"
    if [ "$i" -le 10 ] && [ "$code" = "429" ]; then
      echo "request $i got 429 before the limit"
      return 1
    fi
  done
  if [ "$code" != "429" ]; then
    echo "request 11 got status $code, expected 429"
    return 1
  fi
  if ! printf '%s\n' "$out" | grep -iEq '^retry-after: *[0-9]+'; then
    echo "request 11 has no Retry-After header: $out"
    return 1
  fi
}

# Test value for the client secret of check I35. It is for tests only. I29 looks for it in the log.
idp_test_secret="smoke-idp-secret-0123456789"

# A raw HTTP GET to identity from the container postgres, which is in the network "services".
# The output has the status line, the headers, and the body. BusyBox wget does not print the
# headers of an error response, so the request goes through nc (see I31).
identity_raw_get() {
  dc exec -T postgres sh -c \
    "(printf 'GET $1 HTTP/1.0\r\nHost: identity:8080\r\n\r\n'; sleep 1) | nc -w 5 identity 8080" \
    2>&1 | tr -d '\r'
}

# The HTTP status code of a response of identity_raw_get.
http_code() {
  printf '%s\n' "$1" | sed -n 's/^ *HTTP\/[0-9.]* \([0-9]*\).*/\1/p' | head -n 1
}

# Plan 030 I2 (D10) and plan 041 I1 (D5). 30 requests to /oauth/authorize with no query give 400 each. A Valkey
# stall of more than IDENTITY_VALKEY_CALL_TIMEOUT (default 5 seconds) gives 503, and the bucket limit gives 429.
# Then the Valkey latency monitor has no event of 5000 ms or more. LATENCY LATEST has 4 or 6 lines for each event (see the filter).
test_valkey_latency() {
  local i out code latest
  # Clear the events of the provisioning and of the restarts of earlier checks.
  vk_admin LATENCY RESET >/dev/null 2>&1 || true
  for i in $(seq 1 30); do
    out="$(identity_raw_get /oauth/authorize)"
    code="$(http_code "$out")"
    if [ "$code" != "400" ]; then
      echo "request $i to /oauth/authorize gave status '${code}'. Expected 400"
      echo "$out" | head -n 5
      return 1
    fi
  done
  latest="$(vk_admin LATENCY LATEST 2>&1 | tr -d '\r')"
  # Valkey 9.0.7 gives 6 lines for each event: name, time, latest, maximum, sum, count. Older versions
  # give 4 lines. A line that is not a number is the name of an event. The 3rd number after it is the
  # maximum latency of the event in ms. The numbers after the maximum do not matter.
  if printf '%s\n' "$latest" | awk '/^[0-9]+$/ { n++; if (n == 3 && $1 + 0 >= 5000) found = 1; next } NF { n = 0 } END { exit !found }'; then
    echo "Valkey recorded an event of 5000 ms or more:"
    echo "$latest"
    return 1
  fi
}

# Plan 041 I2 (D8). tests/smoke.env does not set IDENTITY_VALKEY_CALL_TIMEOUT. The running identity container has
# the default of Compose.
test_identity_valkey_call_timeout() {
  local out
  # The image of identity has no env program, so read the environment of the container from Docker.
  out="$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$(dc ps -q identity)" 2>&1 | tr -d '\r')"
  if ! printf '%s\n' "$out" | grep -qx 'IDENTITY_VALKEY_CALL_TIMEOUT=5s'; then
    echo "identity has no IDENTITY_VALKEY_CALL_TIMEOUT=5s. Got:"
    printf '%s\n' "$out" | grep IDENTITY_VALKEY_CALL_TIMEOUT || echo "(no line)"
    return 1
  fi
}

# I32: the login page gives 200 and has no link to an upstream login (no provider is set).
test_identity_login_no_provider() {
  local out
  out="$(identity_raw_get /login)"
  if [ "$(http_code "$out")" != "200" ]; then
    echo "GET /login did not give 200: $(printf '%s\n' "$out" | head -n 1)"
    return 1
  fi
  if printf '%s' "$out" | grep -qF '/login/oidc/'; then
    echo "the login page has a link to /login/oidc/ with no provider set"
    return 1
  fi
}

# I33: the login page has the CSP script-src 'self'. Passkeys are on, because the issuer host is localhost.
test_identity_login_csp() {
  local out
  out="$(identity_raw_get /login)"
  if ! printf '%s\n' "$out" | grep -iE '^content-security-policy:' | grep -qF "script-src 'self'"; then
    echo "the login page has no CSP with script-src 'self'"
    printf '%s\n' "$out" | head -n 20
    return 1
  fi
}

# I34: the command unlock-login for an email that is not locked.
test_identity_unlock_login() {
  # The command logs to stderr. The result is on stdout.
  local out code
  out="$(dc exec -T identity /identity unlock-login nobody@example.com 2>/dev/null)"
  code=$?
  out="$(printf '%s' "$out" | tr -d '\r')"
  if [ "$code" != "0" ] || [ "$out" != "not locked" ]; then
    echo "unlock-login: exit $code, stdout: $out"
    return 1
  fi
}

# I35: set-idp-secret reads stdin. A value gives exit 0 and "stored". Empty stdin gives exit 2.
# The stderr of the command goes to a file in the key folder. I29 looks for the test secret in it.
test_identity_set_idp_secret() {
  local out code
  out="$(printf '%s\n' "$idp_test_secret" | dc exec -T identity /identity set-idp-secret google 2>"$key_dir/idp-stderr")"
  code=$?
  out="$(printf '%s' "$out" | tr -d '\r')"
  if [ "$code" != "0" ] || [ "$out" != "stored" ]; then
    echo "set-idp-secret with a value: exit $code, output: $out"
    return 1
  fi
  out="$(printf '' | dc exec -T identity /identity set-idp-secret google 2>/dev/null)"
  code=$?
  if [ "$code" != "2" ]; then
    echo "set-idp-secret with empty stdin: expected exit 2, got $code. Output: $out"
    return 1
  fi
}

# Wait until identity is healthy.
identity_healthy() {
  [ "$(dc ps --format '{{.Service}} {{.Health}}' | awk '$1 == "identity" { print $2 }')" = "healthy" ]
}

# I36: a test Google client ID in a second env file. The login page then has a link to Google and
# no link to Microsoft. The secret of I35 is stored, so identity starts. Discovery is lazy, so no
# real account is necessary. After the check, the stack uses the first env file again.
# This check runs after I35 and after all other identity checks.
test_identity_google_enabled() {
  local result=0 out
  sed -e "s|^CONSTELLATION_ENV_FILE=.*|CONSTELLATION_ENV_FILE=$extra_env_file|" "$env_file" > "$extra_env_file"
  echo "IDENTITY_GOOGLE_CLIENT_ID=smoke-test-client.apps.googleusercontent.com" >> "$extra_env_file"
  if docker compose -p "$project" --env-file "$extra_env_file" up -d --no-deps --force-recreate identity >/dev/null 2>&1 \
    && poll 120 identity_healthy; then
    out="$(identity_raw_get /login)"
    if ! printf '%s' "$out" | grep -qF '/login/oidc/google'; then
      echo "the login page has no link to /login/oidc/google"
      result=1
    fi
    if printf '%s' "$out" | grep -qF '/login/oidc/microsoft'; then
      echo "the login page has a link to /login/oidc/microsoft"
      result=1
    fi
    out="$(identity_raw_get /login/oidc/microsoft)"
    if [ "$(http_code "$out")" != "404" ]; then
      echo "GET /login/oidc/microsoft did not give 404: $(printf '%s\n' "$out" | head -n 1)"
      result=1
    fi
    # The log of the identity container that started with the provider on has no test secret.
    if dc logs identity 2>&1 | grep -qF -- "$idp_test_secret"; then
      echo "the log of identity with a Google client ID has the test client secret"
      result=1
    fi
  else
    echo "identity did not become healthy with a Google client ID"
    dc logs --tail 20 identity
    result=1
  fi
  rm -f "$extra_env_file"
  if ! { dc up -d --no-deps --force-recreate identity >/dev/null 2>&1 && poll 120 identity_healthy; }; then
    echo "identity did not become healthy after the restore of the first env file"
    result=1
  fi
  return "$result"
}

# Wait until the events service is healthy.
events_healthy() {
  [ "$(dc ps --format '{{.Service}} {{.Health}}' | awk '$1 == "events" { print $2 }')" = "healthy" ]
}

# I37: the events service is healthy (it starts after identity accepted its client key).
test_events_healthy() {
  events_healthy || { echo "events is not healthy"; dc logs --tail 20 events; return 1; }
}

# I38: the readiness endpoint of the events service, from the network "services". The service is
# ready only after identity accepted its client assertion and its manifest.
test_events_ready() {
  svc_get http://events:9090/readyz >/dev/null
}

# The number of log records of identity about a refused client authentication.
identity_refusals() {
  dc logs identity 2>&1 | grep -F 'token request failed' | grep -cF 'invalid_client'
}

# I39: a wrong key ID in a second env file. The events service must not become ready, identity must
# refuse the key ID (a new "token request failed" record with invalid_client), and its log
# has no private key. After the check, the stack uses the first env file again.
test_events_wrong_key_id() {
  local result=0 i key_body before after
  before="$(identity_refusals)"
  sed -e "s|^CONSTELLATION_ENV_FILE=.*|CONSTELLATION_ENV_FILE=$extra_env_file|" \
    -e 's|^EVENTS_CLIENT_KEY_ID=.*|EVENTS_CLIENT_KEY_ID=events-wrong|' "$env_file" > "$extra_env_file"
  docker compose -p "$project" --env-file "$extra_env_file" up -d --no-deps --force-recreate events >/dev/null 2>&1 \
    || { echo "could not recreate events"; result=1; }
  for ((i = 0; i < 12; i++)); do
    sleep 5
    if events_healthy; then
      echo "events became healthy with a wrong key ID"
      result=1
      break
    fi
  done
  after="$(identity_refusals)"
  if [ "$after" -le "$before" ]; then
    echo "identity did not log a refused token request for the wrong key ID ($before before, $after after)"
    result=1
  fi
  key_body="$(sed -n 2p "$key_dir/events-client-key.pem")"
  if dc logs events 2>&1 | grep -qF -e 'PRIVATE KEY' -e "$key_body"; then
    echo "the events log has private key text"
    result=1
  fi
  rm -f "$extra_env_file"
  if ! { dc up -d --no-deps --force-recreate events >/dev/null 2>&1 && poll 120 events_healthy; }; then
    echo "events did not become healthy after the restore of the first env file"
    dc logs --tail 20 events
    result=1
  fi
  return "$result"
}

# Succeed if the text on stdin has an entry ID (the text <ms>-<seq> on one line).
has_entry_id() {
  tr -d '\r' | grep -qE '^[0-9]+-[0-9]+$'
}

# I40 (and I43): a service writes its own stream and not the stream of another app.
test_stream_write_own() {
  local pw out
  pw="$(envval SMOKE_A_VALKEY_PASSWORD)"
  out="$(vk smoke_a "$pw" XADD events.stream:smoke_a '*' k v 2>&1)"
  if ! printf '%s\n' "$out" | has_entry_id; then
    echo "XADD to the own stream gave: $out"
    return 1
  fi
  expect_output NOPERM vk smoke_a "$pw" XADD events.stream:smoke_b '*' k v
}

# I41 (and I44): a service reads, acks, and cleans up on the stream of another app. It cannot trim
# or delete that stream. The argument is the name of the consumer group.
test_stream_consume() {
  local group="$1" pw out id
  pw="$(envval SMOKE_A_VALKEY_PASSWORD)"
  vk_admin XADD events.stream:smoke_b '*' k v >/dev/null || return 1
  expect_exact OK vk smoke_a "$pw" XGROUP CREATE events.stream:smoke_b "$group" 0 || return 1
  out="$(vk smoke_a "$pw" XREADGROUP GROUP "$group" c1 COUNT 1 STREAMS events.stream:smoke_b '>' 2>&1 | tr -d '\r')"
  id="$(printf '%s\n' "$out" | grep -E '^[0-9]+-[0-9]+$' | head -n 1)"
  if [ -z "$id" ]; then
    echo "XREADGROUP gave no entry: $out"
    return 1
  fi
  expect_exact 1 vk smoke_a "$pw" XACK events.stream:smoke_b "$group" "$id" || return 1
  expect_output c1 vk smoke_a "$pw" XINFO CONSUMERS events.stream:smoke_b "$group" || return 1
  expect_exact 0 vk smoke_a "$pw" XGROUP DELCONSUMER events.stream:smoke_b "$group" c1 || return 1
  expect_output NOPERM vk smoke_a "$pw" XTRIM events.stream:smoke_b MINID 0 || return 1
  expect_output NOPERM vk smoke_a "$pw" DEL events.stream:smoke_b || return 1
  # D14: the consume selector of smoke_a covers only the stream of smoke_b. The user smoke_b has no
  # consumer selector, so it cannot create a group or read a group on the stream of smoke_a.
  pw="$(envval SMOKE_B_VALKEY_PASSWORD)"
  expect_output NOPERM vk smoke_b "$pw" XGROUP CREATE events.stream:smoke_a smoke_b_check 0 MKSTREAM || return 1
  expect_output NOPERM vk smoke_b "$pw" XREADGROUP GROUP "$group" c1 COUNT 1 STREAMS events.stream:smoke_a '>'
}

# I42: the user events has the consumer selector of all streams (EVENT_STREAM_CONSUMERS). The user audit has no consumer selector.
test_stream_events_user() {
  local pw out
  pw="$(envval EVENTS_VALKEY_PASSWORD)"
  expect_output NOPERM vk events "$pw" XADD events.stream:smoke_a '*' k v || return 1
  expect_output NOPERM vk events "$pw" DEL events.stream:smoke_a || return 1
  # The check makes its own entry and its own group. It does not use the group of I41.
  vk_admin XADD events.stream:smoke_b '*' k v >/dev/null || return 1
  expect_exact OK vk events "$pw" XGROUP CREATE events.stream:smoke_b smoke_events_check 0 || return 1
  expect_output smoke_events_check vk events "$pw" XINFO GROUPS events.stream:smoke_b || return 1
  out="$(vk events "$pw" XADD events.stream:events '*' k v 2>&1)"
  if ! printf '%s\n' "$out" | has_entry_id; then
    echo "XADD to the stream events gave: $out"
    return 1
  fi
  # The audit producer selectors: the user events writes its own audit stream and not the audit
  # stream of another app. It cannot read audit streams or list the set.
  out="$(vk events "$pw" XADD audit.stream:events '*' k v 2>&1)"
  if ! printf '%s\n' "$out" | has_entry_id; then
    echo "XADD to the own audit stream gave: $out"
    return 1
  fi
  expect_output NOPERM vk events "$pw" XADD audit.stream:smoke_a '*' k v || return 1
  expect_output NOPERM vk events "$pw" XRANGE audit.stream:events - + || return 1
  expect_output NOPERM vk events "$pw" SSCAN audit.streams 0 || return 1
  # The reader user audit has the event selectors and the reader selectors.
  pw="$(envval AUDIT_VALKEY_PASSWORD)"
  expect_output NOPERM vk audit "$pw" XGROUP CREATE events.stream:smoke_b smoke_audit_events_check 0 || return 1
  expect_output NOPERM vk audit "$pw" XINFO GROUPS events.stream:smoke_b || return 1
  # No selector gives access to the old set audit.streams.
  expect_output NOPERM vk audit "$pw" SSCAN audit.streams 0 || return 1
  expect_output smoke_a vk audit "$pw" SSCAN audit.apps 0 || return 1
  expect_output NOPERM vk audit "$pw" SREM audit.apps x || return 1
  expect_output NOPERM vk audit "$pw" SREM audit.streams x || return 1
  # The producer events cannot write or list the trusted set.
  pw="$(envval EVENTS_VALKEY_PASSWORD)"
  expect_output NOPERM vk events "$pw" SADD audit.apps x || return 1
  expect_output NOPERM vk events "$pw" SSCAN audit.apps 0 || return 1
  pw="$(envval AUDIT_VALKEY_PASSWORD)"
  expect_output NOPERM vk audit "$pw" XADD audit.stream:smoke_a '*' k v || return 1
  expect_output NOPERM vk audit "$pw" XADD events.stream:smoke_b '*' k v
}

# I43: the selectors stay after a Valkey restart.
test_stream_after_restart() {
  test_valkey_restart || return 1
  test_stream_write_own
}

# I44: the selectors stay after a new provisioning run. The users have the selector counts of the plan
# 019 (D14). The first count is the selectors that start with "(~". The second count is the reader
# selectors that start with "(%R~". The run registers the first list in audit.apps and deletes smoke_c.
test_stream_after_reprovision() {
  local count output name expect readers want
  output="$(dc run --rm --no-deps -T provision-valkey 2>&1)" || { printf '%s\n' "$output"; return 1; }
  if ! printf '%s\n' "$output" | grep -qx "valkey: unregistered smoke_c"; then
    echo "no 'valkey: unregistered smoke_c' in the output: $output"
    return 1
  fi
  test_stream_consume smoke_a.again || return 1
  for name in smoke_a smoke_b identity events audit; do
    expect_registered "$name" 1 || return 1
  done
  expect_registered smoke_c 0 || return 1
  check_audit_apps_acl audit smoke_a || return 1
  count="$(vk_admin ACL LIST 2>&1 | tr -d '\r' | grep '^user smoke_a ' | grep -o '(~' | wc -l | tr -d ' ')"
  if [ "$count" != "3" ]; then
    echo "the user smoke_a has $count selectors, not 3"
    return 1
  fi
  for expect in smoke_b:2:0 identity:2:0 helpdesk:3:1 email:2:1 pager:3:1 smoke_a:3:0 events:3:0; do
    name="${expect%%:*}"
    count="$(selector_count "$name")"
    readers="$(reader_stream_count "$name")"
    want="${expect#*:}"
    if [ "$count" != "${want%%:*}" ] || [ "$readers" != "${want#*:}" ]; then
      echo "the user $name has $count selectors and $readers reader selectors, not ${want%%:*} and ${want#*:}"
      return 1
    fi
  done
  count="$(selector_count audit)"
  readers="$(reader_stream_count audit)"
  if [ "$count" != "4" ] || [ "$readers" != "0" ]; then
    echo "the user audit has $count selectors and $readers reader selectors, not 4 and 0"
    return 1
  fi
  # 049-S6: the helpdesk can read events.stream:email with its group.
  acl_allowed helpdesk XREADGROUP GROUP helpdesk c1 COUNT 1 STREAMS events.stream:email '>' || return 1
}

# I60: two bad members in audit.apps, "Bad-name" and "*". The script does not delete them, does not
# print them, and exits 0. The member "*" must not expand to file names in the shell of the script.
test_audit_apps_bad_member() {
  local output name warnings
  vk_admin SADD audit.apps Bad-name '*' >/dev/null || return 1
  output="$(dc run --rm --no-deps -T provision-valkey 2>&1)" || { printf '%s\n' "$output"; vk_admin SREM audit.apps Bad-name '*' >/dev/null; return 1; }
  if [ "$(vk_admin SISMEMBER audit.apps Bad-name | tr -d '\r')" != "1" ]; then
    echo "Bad-name was deleted"
    vk_admin SREM audit.apps '*' >/dev/null
    return 1
  fi
  if [ "$(vk_admin SISMEMBER audit.apps '*' | tr -d '\r')" != "1" ]; then
    echo "the member * was deleted"
    vk_admin SREM audit.apps Bad-name >/dev/null
    return 1
  fi
  vk_admin SREM audit.apps Bad-name '*' >/dev/null || return 1
  warnings="$(printf '%s\n' "$output" | grep -cF "WARNING: valkey: audit.apps has a bad name, not deleted" || true)"
  if [ "$warnings" != "2" ]; then
    echo "expected 2 warnings, got $warnings: $output"
    return 1
  fi
  if printf '%s\n' "$output" | grep -qF -e "Bad-name" -e "unregistered"; then
    echo "the output has a bad name or an unregistered line: $output"
    return 1
  fi
  for name in smoke_a smoke_b identity events audit; do
    expect_registered "$name" 1 || return 1
  done
}

# I45: the database role and the Valkey user of the events service are isolated.
test_events_isolation() {
  local pw
  pw="$(envval EVENTS_VALKEY_PASSWORD)"
  expect_refused CONNECT pg events "$(envval EVENTS_DB_PASSWORD)" identity -c 'SELECT 1' || return 1
  expect_output NOPERM vk events "$pw" GET identity:k || return 1
  expect_exact OK vk events "$pw" SET events:smoke 1
}

# I46: the log of the events service has no password, no private key, and no token.
test_events_no_secret_in_logs() {
  local logs key_body name
  logs="$(dc logs events 2>&1)" || return 1
  key_body="$(sed -n 2p "$key_dir/events-client-key.pem")"
  for name in EVENTS_DB_PASSWORD EVENTS_VALKEY_PASSWORD; do
    if printf '%s' "$logs" | grep -qF -- "$(envval "$name")"; then
      echo "the events log has the value of $name"
      return 1
    fi
  done
  if printf '%s' "$logs" | grep -qF -e 'PRIVATE KEY' -e "$key_body" -e 'eyJ'; then
    echo "the events log has a private key or a token"
    return 1
  fi
}

# Wait until the audit service is healthy.
audit_healthy() {
  [ "$(dc ps --format '{{.Service}} {{.Health}}' | awk '$1 == "audit" { print $2 }')" = "healthy" ]
}

# I49: the audit service is healthy and its readiness endpoint gives 200. It is ready only after
# identity accepted its client assertion and its manifest, so the readiness check also proves that
# identity has the manifest of audit. A direct check of the manifest in identity needs a token with
# the right permission and is not practical in this test (decision mode Auto, base rule).
test_audit_healthy() {
  audit_healthy || { echo "audit is not healthy"; dc logs --tail 20 audit; return 1; }
  svc_get http://audit:9090/readyz >/dev/null
}

# I50: a service writes its own audit stream. It cannot write the audit stream of another app
# and cannot write the old set audit.streams.
test_audit_producer() {
  local pw out
  pw="$(envval SMOKE_A_VALKEY_PASSWORD)"
  out="$(vk smoke_a "$pw" XADD audit.stream:smoke_a '*' k v 2>&1)"
  if ! printf '%s\n' "$out" | has_entry_id; then
    echo "XADD to the own audit stream gave: $out"
    return 1
  fi
  expect_output NOPERM vk smoke_a "$pw" XADD audit.stream:smoke_b '*' k v || return 1
  # The producer cannot write the trusted set audit.apps. provision-valkey registers the name.
  expect_output NOPERM vk smoke_a "$pw" SADD audit.apps smoke_a || return 1
  # No selector gives access to the old set audit.streams.
  expect_output NOPERM vk smoke_a "$pw" SADD audit.streams smoke_a || return 1
}

# I51: a service that is not the reader cannot read audit streams or list the set.
test_audit_no_reader() {
  local pw
  pw="$(envval SMOKE_A_VALKEY_PASSWORD)"
  expect_output NOPERM vk smoke_a "$pw" XREADGROUP GROUP smoke_g c1 COUNT 1 STREAMS audit.stream:smoke_a '>' || return 1
  expect_output NOPERM vk smoke_a "$pw" XRANGE audit.stream:smoke_a - + || return 1
  expect_output NOPERM vk smoke_a "$pw" SSCAN audit.streams 0 || return 1
  expect_output NOPERM vk smoke_a "$pw" SSCAN audit.apps 0
}

# I52: the reader user reads audit streams and lists the set. It cannot write an audit stream.
test_audit_reader() {
  local pw
  pw="$(envval AUDIT_VALKEY_PASSWORD)"
  expect_exact OK vk audit "$pw" XGROUP CREATE audit.stream:smoke_a smoke_reader_check 0 || return 1
  expect_output smoke_reader_check vk audit "$pw" XINFO GROUPS audit.stream:smoke_a || return 1
  expect_output smoke_a vk audit "$pw" SSCAN audit.apps 0 || return 1
  expect_output NOPERM vk audit "$pw" SSCAN audit.streams 0 || return 1
  # XREADGROUP needs +xreadgroup in the reader selector.
  expect_output audit.stream:smoke_a vk audit "$pw" XREADGROUP GROUP smoke_reader_check c1 COUNT 1 STREAMS audit.stream:smoke_a '>' || return 1
  expect_output NOPERM vk audit "$pw" XADD audit.stream:smoke_a '*' k v
}

# A lowercase UUID in the text form.
new_uuid() {
  local h
  h="$(openssl rand -hex 16)"
  printf '%s-%s-4%s-a%s-%s' "${h:0:8}" "${h:8:4}" "${h:13:3}" "${h:17:3}" "${h:20:12}"
}

# I53: end to end. A service writes an audit entry in its stream. The audit service reads it and
# stores it. The table rejected_entries has no row.
test_audit_end_to_end() {
  local pw id now event rows rejected apass end out
  pw="$(envval SMOKE_A_VALKEY_PASSWORD)"
  apass="$(envval AUDIT_DB_PASSWORD)"
  id="$(new_uuid)"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  event="{\"specversion\":\"1.0\",\"id\":\"$id\",\"source\":\"/smoke_a\",\"type\":\"smoke_a.audit.recorded\",\"time\":\"$now\",\"datacontenttype\":\"application/json\",\"actor\":\"smoke_a\",\"actortype\":\"service\",\"data\":{\"action\":\"smoke_a:item:update\",\"result\":\"success\"}}"
  out="$(vk smoke_a "$pw" XADD audit.stream:smoke_a '*' event "$event" 2>&1)"
  if ! printf '%s\n' "$out" | has_entry_id; then
    echo "XADD gave: $out"
    return 1
  fi
  end=$((SECONDS + 90))
  while :; do
    rows="$(pg audit "$apass" audit -c "SELECT count(*) FROM audit_entries WHERE service = 'smoke_a' AND entry_id = '$id'" | tr -d '\r')"
    [ "$rows" = "1" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "no row in audit_entries in 90 seconds for $id"
      dc logs --tail 20 audit
      return 1
    fi
    sleep 3
  done
  rejected="$(pg audit "$apass" audit -c "SELECT count(*) FROM rejected_entries" | tr -d '\r')"
  if [ "$rejected" != "0" ]; then
    echo "rejected_entries has $rejected rows"
    return 1
  fi
}

# Count the selectors of a Valkey user.
selector_count() {
  vk_admin ACL LIST 2>&1 | tr -d '\r' | grep "^user $1 " | grep -o '(~' | wc -l | tr -d ' '
}

# Count the reader selectors of the event streams of a Valkey user.
reader_stream_count() {
  vk_admin ACL LIST 2>&1 | tr -d '\r' | grep "^user $1 " | grep -o '(%R~' | wc -l | tr -d ' '
}

# The names of the Valkey users that have the selector (~audit.apps +sscan).
reader_selector_users() {
  vk_admin ACL LIST 2>&1 | tr -d '\r' | grep -E '\(~audit\.apps [^)]*\+sscan\)' | awk '{ print $2 }'
}

# I54: AUDIT_STREAM_READER=events in a second env file. After a provisioning run, the user events
# has the reader selectors and the user audit has not. After the check, the first env file
# is used again.
test_audit_reader_variable() {
  local result=0
  sed -e "s|^CONSTELLATION_ENV_FILE=.*|CONSTELLATION_ENV_FILE=$extra_env_file|" \
    -e 's|^AUDIT_STREAM_READER=.*|AUDIT_STREAM_READER=events|' "$env_file" > "$extra_env_file"
  docker compose -p "$project" --env-file "$extra_env_file" run --rm --no-deps -T provision-valkey >/dev/null 2>&1 \
    || { echo "provision-valkey failed with the second env file"; result=1; }
  if [ "$(selector_count events)" != "5" ] || [ "$(selector_count audit)" != "2" ]; then
    echo "events has $(selector_count events) selectors and audit has $(selector_count audit), not 5 and 2"
    result=1
  fi
  if ! reader_selector_users | grep -qx events || reader_selector_users | grep -qx audit; then
    echo "the selector (~audit.apps +sscan) is not only on the user events"
    result=1
  fi
  check_audit_apps_acl events audit || result=1
  rm -f "$extra_env_file"
  dc run --rm --no-deps -T provision-valkey >/dev/null 2>&1 || { echo "provision-valkey failed after the restore"; result=1; }
  if [ "$(selector_count audit)" != "4" ] || [ "$(selector_count events)" != "3" ]; then
    echo "the restore did not give 4 selectors to audit and 3 to events"
    result=1
  fi
  if ! reader_selector_users | grep -qx audit || reader_selector_users | grep -qx events; then
    echo "the selector (~audit.apps +sscan) is not only on the user audit after the restore"
    result=1
  fi
  check_audit_apps_acl audit events || result=1
  return "$result"
}

# The CloudEvent id of one denied token entry of I58. I59 reads it. The checks run in subshells,
# so the id goes through a file in the key folder.
denied_id_file() {
  printf '%s/denied-event-id' "$key_dir"
}

# The shell text that sends one raw POST /oauth/token to identity. Argument: client ID.
# The container postgres runs the text. The body goes in as an argument of printf.
identity_token_script() {
  local body
  body="grant_type=client_credentials&client_id=$1&client_assertion_type=urn%3Aietf%3Aparams%3Aoauth%3Aclient-assertion-type%3Ajwt-bearer&client_assertion=a.b.c"
  printf '%s' "(printf 'POST /oauth/token HTTP/1.0\r\nHost: identity:8080\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: ${#body}\r\n\r\n%s' '$body'; sleep 1) | nc -w 5 identity 8080"
}

# One raw POST /oauth/token to identity from the container postgres. Argument: client ID.
# The output has the status line, the headers, and the body.
identity_raw_token() {
  dc exec -T postgres sh -c "$(identity_token_script "$1")" 2>&1 | tr -d '\r'
}

# N raw POST /oauth/token requests at the same time, from one shell in the container postgres.
# They all arrive in a few seconds, so they are in one window of a rate limit bucket.
# The output has one status line for each request. Arguments: client ID, N.
identity_token_burst() {
  dc exec -T postgres sh -c \
    "i=0; while [ \$i -lt $2 ]; do ( $(identity_token_script "$1") | head -n 1 ) & i=\$((i + 1)); done; wait" \
    2>&1 | tr -d '\r'
}

# The entries of audit.stream:identity after an ID, as admin. The ID is exclusive.
identity_entries_after() {
  vk_admin XRANGE audit.stream:identity "($1" + 2>&1 | tr -d '\r'
}

# The denied token entries of unknown clients in the output of identity_entries_after.
count_unknown_client_denied() {
  grep -E '"grant": *"client_credentials"' | grep -E '"reason": *"invalid_client"' | grep -vcF '"clientId"' || true
}

# I58: identity 0.9.0 limits the denied token entries. 40 requests in a short burst with one unknown client ID
# come from one IP (the container postgres), so the bucket token_denied (30 in 1 minute) applies.
# Identity writes no clientId for an unknown client, so the check filters by grant and reason.
test_identity_denied_limit() {
  local last cid out code count end
  last="$(vk_admin XREVRANGE audit.stream:identity + - COUNT 1 2>&1 | tr -d '\r' | head -n 1)"
  case "$last" in
    [0-9]*-[0-9]*) ;;
    *) last="0-0" ;;
  esac
  cid="smoke-unknown-$(openssl rand -hex 8)"
  # One full request, then a burst of 39 requests. The 40 requests are in one 1 minute window.
  out="$(identity_raw_token "$cid")"
  code="$(http_code "$out")"
  if [ "$code" != "401" ] || ! printf '%s\n' "$out" | grep -qF 'invalid_client'; then
    echo "request 1 got status $code: $(printf "%s" "$out" | tail -n 3)"
    return 1
  fi
  out="$(identity_token_burst "$cid" 39)"
  count="$(printf '%s\n' "$out" | grep -cE '^HTTP/[0-9.]+ 401' || true)"
  if [ "$count" != "39" ]; then
    echo "$count of 39 burst requests got status 401: $(printf '%s\n' "$out" | sort | uniq -c | head -n 5)"
    return 1
  fi
  end=$((SECONDS + 30))
  while :; do
    count="$(identity_entries_after "$last" | count_unknown_client_denied)"
    [ "$count" -ge 30 ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "only $count denied entries in 30 seconds, expected 30"
      echo "last id: $last, entries after: $(identity_entries_after "$last" | grep -c '^[0-9]*-[0-9]*$')"
      identity_entries_after "$last" | head -n 3 | cut -c1-400
      dc logs --tail 5 identity
      return 1
    fi
    sleep 2
  done
  sleep 5
  count="$(identity_entries_after "$last" | count_unknown_client_denied)"
  if [ "$count" != "30" ]; then
    echo "$count denied entries after the wait, expected 30"
    return 1
  fi
  identity_entries_after "$last" | grep -E '"grant": *"client_credentials"' | grep -E '"reason": *"invalid_client"' | grep -vF '"clientId"' | head -n 1 \
    | grep -oE '"id": *"[0-9a-f-]{36}"' | head -n 1 | cut -d'"' -f4 > "$(denied_id_file)"
  if [ ! -s "$(denied_id_file)" ]; then
    echo "no CloudEvent id in the denied entries"
    return 1
  fi
}

# I59: the denied entry of I58 is in audit_entries with service identity. The audit service finds
# identity through audit.apps, so this also shows the registration.
test_identity_entry_in_audit() {
  local id apass rows end
  id="$(cat "$(denied_id_file)" 2>/dev/null)"
  [ -n "$id" ] || { echo "no entry id from I58"; return 1; }
  apass="$(envval AUDIT_DB_PASSWORD)"
  end=$((SECONDS + 90))
  while :; do
    rows="$(pg audit "$apass" audit -c "SELECT count(*) FROM audit_entries WHERE service = 'identity' AND entry_id = '$id'" | tr -d '\r')"
    [ "$rows" = "1" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "no row in audit_entries in 90 seconds for $id"
      dc logs --tail 20 audit
      return 1
    fi
    sleep 3
  done
}

# I55: the database role and the Valkey user of the audit service are isolated.
test_audit_isolation() {
  local pw
  pw="$(envval AUDIT_VALKEY_PASSWORD)"
  expect_refused CONNECT pg audit "$(envval AUDIT_DB_PASSWORD)" events -c 'SELECT 1' || return 1
  expect_output NOPERM vk audit "$pw" GET events:k || return 1
  expect_exact OK vk audit "$pw" SET audit:smoke 1
}

# I56: the log of the audit service has no password, no private key, and no token. The service
# connects with a database password that has the characters + / =.
test_audit_no_secret_in_logs() {
  local logs key_body name
  check_password_encoding AUDIT || return 1
  logs="$(dc logs audit 2>&1)" || return 1
  key_body="$(sed -n 2p "$key_dir/audit-client-key.pem")"
  for name in AUDIT_DB_PASSWORD AUDIT_VALKEY_PASSWORD; do
    if printf '%s' "$logs" | grep -qF -- "$(envval "$name")"; then
      echo "the audit log has the value of $name"
      return 1
    fi
  done
  if printf '%s' "$logs" | grep -qF -e 'PRIVATE KEY' -e "$key_body" -e 'eyJ'; then
    echo "the audit log has a private key or a token"
    return 1
  fi
}

# I57: the API of the audit service refuses a request with no token.
test_audit_no_token() {
  local code
  code="$(dc exec -T postgres wget -q -T 10 -S -O /dev/null http://audit:8080/v1/audit-entries 2>&1 | grep -oE 'HTTP/[0-9.]+ [0-9]+' | tail -n 1 | cut -d' ' -f2)"
  if [ "$code" != "401" ]; then
    echo "expected 401, got: $code"
    return 1
  fi
}

# True if the Docker host is Docker Desktop. It ignores create_host_path: false for a bind mount.
docker_desktop_host() {
  [ "$(docker info --format '{{.OperatingSystem}}' 2>/dev/null | tr -d '\r')" = "Docker Desktop" ]
}

# I47: identity does not start when the clients file is missing, and Docker makes no directory.
# On a Linux host, Docker refuses the mount and names the host path, and the check needs this.
# Docker Desktop makes the path and ignores create_host_path: false. There, identity must still
# stop with an error that names the file of the container and says that it is a directory.
test_identity_missing_clients_file() {
  local missing out container_path=/etc/identity/clients.yaml
  missing="${IDENTITY_CLIENTS_PATH%/*}/missing/identity-clients.yaml"
  if out="$(IDENTITY_CLIENTS_PATH="$missing" dc run --rm --no-deps -T identity 2>&1)"; then
    echo "identity started with a missing clients file"
    return 1
  fi
  if printf '%s' "$out" | grep -qF -- "$missing"; then
    # Docker refused the mount. It must not make the path.
    if [ -e "$key_dir/missing" ]; then
      echo "Docker made the path of the missing clients file"
      return 1
    fi
  elif docker_desktop_host; then
    if ! { printf '%s' "$out" | grep -qF -- "$container_path" && printf '%s' "$out" | grep -qF 'is a directory'; }; then
      echo "identity did not stop with an error that names $container_path as a directory"
      printf '%s\n' "$out"
      return 1
    fi
    echo "note: Docker Desktop made the path as a directory. Identity stopped with an error."
  else
    echo "the output does not name the path $missing"
    printf '%s\n' "$out"
    return 1
  fi
}

# Encode the text on stdin as base64url with no padding.
b64url() {
  openssl base64 -A | tr '+/' '-_' | tr -d '='
}

# Convert an ES256 signature from the DER form of openssl to the raw form r || s (64 bytes).
# The signature is on stdin as binary data. The output is binary data.
der_to_raw() {
  local hex rlen slen r s pos
  hex="$(od -An -tx1 -v | tr -d ' \n')"
  [ "${hex:0:2}" = "30" ] && [ "${hex:4:2}" = "02" ] || return 1
  rlen=$((16#${hex:6:2}))
  r="${hex:8:$((rlen * 2))}"
  pos=$((8 + rlen * 2))
  [ "${hex:$pos:2}" = "02" ] || return 1
  slen=$((16#${hex:$((pos + 2)):2}))
  s="${hex:$((pos + 4)):$((slen * 2))}"
  # An integer in DER can have a leading zero byte, or can be shorter than 32 bytes.
  while [ "${#r}" -gt 64 ]; do r="${r:2}"; done
  while [ "${#s}" -gt 64 ]; do s="${s:2}"; done
  r="$(printf '%064s' "$r" | tr ' ' 0)"
  s="$(printf '%064s' "$s" | tr ' ' 0)"
  # shellcheck disable=SC2059
  printf "$(printf '%s%s' "$r" "$s" | sed 's/../\\x&/g')"
}

# One HTTP/1.0 request from the container postgres to a service in the network "services".
# The output has the status line, the headers, and the body, with no CR characters.
# Arguments: host, port, method, path, bearer token (can be empty), content type, body, one extra
# header line (can be empty).
net_http() {
  local host="$1" port="$2" method="$3" path="$4" token="$5" ctype="$6" body="${7:-}" extra="${8:-}" auth=""
  if [ -n "$token" ]; then
    auth="Authorization: Bearer $token"$'\r\n'
  fi
  if [ -n "$extra" ]; then
    auth="$auth$extra"$'\r\n'
  fi
  printf '%s %s HTTP/1.0\r\nHost: %s:%s\r\n%sContent-Type: %s\r\nContent-Length: %s\r\n\r\n%s' \
    "$method" "$path" "$host" "$port" "$auth" "$ctype" "${#body}" "$body" |
    dc exec -T postgres sh -c "(cat; sleep 2) | nc -w 5 $host $port" 2>&1 | tr -d '\r'
}

# The status code of the output of net_http (on stdin).
http_status_of() {
  sed -n '1s/^HTTP\/[0-9.]* \([0-9]*\).*/\1/p'
}

# The body of the output of net_http (on stdin).
http_body_of() {
  sed '1,/^$/d'
}

# The first string value of a JSON key in the text on stdin. Argument: key.
json_string() {
  grep -o "\"$1\" *: *\"[^\"]*\"" | head -n 1 | sed 's/^[^:]*: *"//;s/"$//'
}

# Get an access token with a client credentials grant and a private_key_jwt assertion.
# Arguments: client name, audience, scopes (separated by spaces). The key of the client is
# $key_dir/<client>-client-key.pem and the key ID is <client>-1. The assertion has the audience
# IDENTITY_ISSUER. Each call has a new jti. The output is the access token. If the status is not
# 200, the output is the status and the error code, and the return code is 1.
client_token() {
  local client="$1" audience="$2" scopes="$3" keyfile kid header claims input sig now jti form out status
  kid="$client-1"
  now="$(date +%s)"
  jti="$(openssl rand -hex 16)"
  header="$(printf '{"alg":"ES256","typ":"JWT","kid":"%s"}' "$kid" | b64url)"
  claims="$(printf '{"iss":"%s","sub":"%s","aud":"%s","jti":"%s","iat":%s,"exp":%s}' \
    "$client" "$client" "$(envval IDENTITY_ISSUER)" "$jti" "$now" "$((now + 240))" | b64url)"
  input="$header.$claims"
  # The openssl of Git Bash on Windows is a native build. It needs a Windows path.
  keyfile="$key_dir/$client-client-key.pem"
  if command -v cygpath >/dev/null 2>&1; then
    keyfile="$(cygpath -m "$keyfile")"
  fi
  sig="$(printf '%s' "$input" | openssl dgst -sha256 -sign "$keyfile" | der_to_raw | b64url)" || return 1
  form="grant_type=client_credentials&client_assertion_type=urn%3Aietf%3Aparams%3Aoauth%3Aclient-assertion-type%3Ajwt-bearer"
  form="$form&client_assertion=$input.$sig&audience=$audience&scope=${scopes// /%20}"
  form="${form//:/%3A}"
  out="$(net_http identity 8080 POST /oauth/token "" application/x-www-form-urlencoded "$form")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  if [ "$status" != "200" ]; then
    echo "token request status $status, error $(printf '%s\n' "$out" | http_body_of | json_string error)"
    return 1
  fi
  printf '%s\n' "$out" | http_body_of | json_string access_token
}

helpdesk_healthy() {
  [ "$(dc ps --format '{{.Service}} {{.Health}}' | awk '$1 == "helpdesk" { print $2 }')" = "healthy" ]
}

helpdesk_ready() {
  svc_get http://helpdesk:9090/readyz >/dev/null
}

# S1: the helpdesk is healthy and its readiness endpoint gives 200. It is ready only after it
# published its event types and its manifest to the events service.
test_helpdesk_healthy() {
  if ! poll 120 helpdesk_healthy; then
    echo "helpdesk is not healthy in 120 seconds"
    dc logs --tail 30 helpdesk
    return 1
  fi
  poll 120 helpdesk_ready || { echo "helpdesk /readyz is not 200"; dc logs --tail 30 helpdesk; return 1; }
}

# S2: the Valkey user helpdesk writes its own event stream and audit stream. It cannot write the
# audit stream of another app. The name is a member of audit.apps.
test_helpdesk_acl() {
  acl_allowed helpdesk XADD events.stream:helpdesk '*' k v || return 1
  acl_allowed helpdesk XADD audit.stream:helpdesk '*' k v || return 1
  acl_refused helpdesk XADD audit.stream:events '*' k v || return 1
  expect_registered helpdesk 1
}

# The number of rows of audit_entries. Argument: the WHERE condition.
audit_count() {
  pg audit "$(envval AUDIT_DB_PASSWORD)" audit -c "SELECT count(*) FROM audit_entries WHERE $1" | tr -d '\r'
}

# Wait until a condition on audit_entries has one row or more. Arguments: the limit in seconds, the condition.
wait_audit_rows() {
  local end=$((SECONDS + $1)) rows
  while :; do
    rows="$(audit_count "$2")"
    [ -n "$rows" ] && [ "$rows" != "0" ] && return 0
    if [ "$SECONDS" -ge "$end" ]; then
      echo "no row in audit_entries in $1 seconds for: $2"
      return 1
    fi
    sleep 3
  done
}

# S3 and S4: a scoped service token creates a customer and a ticket. The audit database has the entry.
test_helpdesk_create() {
  local token out status customer ticket
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:customer:write helpdesk:ticket:write")" ||
    { echo "$token"; return 1; }
  out="$(net_http helpdesk 8080 POST /v1/customers "$token" application/json \
    "{\"name\":\"Smoke Customer\",\"email\":\"smoke-$(openssl rand -hex 6)@example.test\"}")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  customer="$(printf '%s\n' "$out" | http_body_of | json_string id)"
  if [ "$status" != "201" ] || [ -z "$customer" ]; then
    echo "POST /v1/customers gave: $out"
    return 1
  fi
  out="$(net_http helpdesk 8080 POST /v1/tickets "$token" application/json \
    "{\"subject\":\"Smoke ticket\",\"customerId\":\"$customer\"}")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  ticket="$(printf '%s\n' "$out" | http_body_of | json_string id)"
  if [ "$status" != "201" ] || [ -z "$ticket" ]; then
    echo "POST /v1/tickets gave: $out"
    return 1
  fi
  wait_audit_rows 90 "service = 'helpdesk' AND action = 'helpdesk:ticket:create' AND result = 'success' AND actor = 'smoke_helpdesk' AND target_id = '$ticket'" ||
    { dc logs --tail 20 helpdesk; return 1; }
}

# S5: the event catalog of the events service has the 5 types of the helpdesk.
test_helpdesk_event_types() {
  local token out type
  token="$(client_token smoke_helpdesk events "events:catalog:read")" || { echo "$token"; return 1; }
  out="$(net_http events 8080 GET "/v1/event-types?app=helpdesk&pageSize=10" "$token" application/json)"
  for type in helpdesk.customer.created helpdesk.customer.updated helpdesk.ticket.created \
    helpdesk.ticket.updated helpdesk.ticket.status_changed; do
    if ! printf '%s' "$out" | grep -qF "\"$type\""; then
      echo "the event catalog has no type $type: $out"
      return 1
    fi
  done
}

# S6: a token with the scope helpdesk:ticket:read only cannot create a ticket. The refusal is in
# the audit database with the result denied.
test_helpdesk_denied() {
  local token out status
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:ticket:read")" || { echo "$token"; return 1; }
  out="$(net_http helpdesk 8080 POST /v1/tickets "$token" application/json \
    '{"subject":"Denied ticket","customerId":"00000000-0000-4000-8000-000000000000"}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  if [ "$status" != "403" ]; then
    echo "POST /v1/tickets with a read scope gave: $out"
    return 1
  fi
  wait_audit_rows 90 "service = 'helpdesk' AND action = 'helpdesk:ticket:create' AND result = 'denied' AND actor = 'smoke_helpdesk'"
}

# S7: the log of the helpdesk has no password, no private key, and no token.
test_helpdesk_no_secret_in_logs() {
  local logs key_body name
  check_password_encoding HELPDESK || return 1
  logs="$(dc logs helpdesk 2>&1)" || return 1
  key_body="$(sed -n 2p "$key_dir/helpdesk-client-key.pem")"
  for name in HELPDESK_DB_PASSWORD HELPDESK_DB_PASSWORD_URLENCODED HELPDESK_VALKEY_PASSWORD; do
    if printf '%s' "$logs" | grep -qF -- "$(envval "$name")"; then
      echo "the helpdesk log has the value of $name"
      return 1
    fi
  done
  if printf '%s' "$logs" | grep -qF -e 'PRIVATE KEY' -e "$key_body" -e 'eyJ'; then
    echo "the helpdesk log has a private key or a token"
    return 1
  fi
}

# S8: the published port of the helpdesk is on 127.0.0.1 (the default of HELPDESK_BIND).
# The smoke file sets HELPDESK_PORT=0, so Docker picks a free host port.
test_helpdesk_port() {
  local mapping
  mapping="$(dc port helpdesk 8080 | tr -d '\r' | head -n 1)"
  case "$mapping" in
    127.0.0.1:*) ;;
    *) echo "the port mapping is: $mapping"; return 1 ;;
  esac
}

# S9: a scope that the client does not have gives invalid_scope.
test_helpdesk_invalid_scope() {
  local out
  if out="$(client_token smoke_helpdesk helpdesk "helpdesk:admin")"; then
    echo "a token was issued for a scope that the client does not have: $out"
    return 1
  fi
  case "$out" in
    "token request status 400, error invalid_scope") ;;
    *) echo "unexpected result: $out"; return 1 ;;
  esac
}

# Plan 026. The web form checks. The text of a helpdesk request is in $key_dir/webform-subject.

# The standard base64 of the text on stdin, with no line break.
b64std() {
  openssl base64 -A
}

# Solve a challenge by brute force. Arguments: the salt, the challenge, the maxnumber. The output is the number.
# The smoke env file sets a small maxnumber (1000), so the loop is short.
solve_challenge() {
  local salt="$1" challenge="$2" max="$3" n=0 digest
  while [ "$n" -le "$max" ]; do
    digest="$(printf '%s%s' "$salt" "$n" | sha256sum | cut -d' ' -f1)"
    if [ "$digest" = "$challenge" ]; then
      printf '%s' "$n"
      return 0
    fi
    n=$((n + 1))
  done
  return 1
}

# Get a challenge and make the proof. The output is the base64 proof. The return code is 1 on a failure.
make_proof() {
  local out status body salt challenge signature max number json
  out="$(net_http helpdesk 8080 POST /v1/public/web-form/challenges "" application/json "{}")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  if [ "$status" != "200" ]; then
    echo "POST /v1/public/web-form/challenges gave: $out"
    return 1
  fi
  body="$(printf '%s\n' "$out" | http_body_of)"
  salt="$(printf '%s' "$body" | json_string salt)"
  challenge="$(printf '%s' "$body" | json_string challenge)"
  signature="$(printf '%s' "$body" | json_string signature)"
  max="$(printf '%s' "$body" | grep -o '"maxnumber" *: *[0-9]*' | head -n 1 | sed 's/^[^:]*: *//')"
  if [ -z "$salt" ] || [ -z "$challenge" ] || [ -z "$signature" ] || [ -z "$max" ]; then
    echo "the challenge is not complete: $body"
    return 1
  fi
  number="$(solve_challenge "$salt" "$challenge" "$max")" || { echo "no number solves the challenge: $body"; return 1; }
  json="$(printf '{"algorithm":"SHA-256","challenge":"%s","number":%s,"salt":"%s","signature":"%s"}' \
    "$challenge" "$number" "$salt" "$signature")"
  printf '%s' "$json" | b64std
}

# 026-S1: with the base files, the web form is off. The challenge operation gives 404.
test_webform_off() {
  local out
  out="$(net_http helpdesk 8080 POST /v1/public/web-form/challenges "" application/json "{}")"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "404" ] || { echo "the challenge operation gave: $out"; return 1; }
}

# 026-S2: the helpdesk starts again with compose.webform.yaml. A challenge, a solve, and a request give 202.
# The same proof gives 422 invalid_proof. A ticket with the channel web and an sla field exists.
test_webform_submit() {
  local subject email proof body out token items
  require_jq || return 1
  if ! dc -f compose.yaml -f compose.webform.yaml up -d --wait helpdesk >/dev/null 2>&1; then
    echo "docker compose up with compose.webform.yaml failed"
    dc logs --tail 30 helpdesk
    return 1
  fi
  webform_on=1
  poll 120 helpdesk_healthy || { echo "helpdesk is not healthy with the web form"; dc logs --tail 30 helpdesk; return 1; }
  poll 120 helpdesk_ready || { echo "helpdesk /readyz is not 200 with the web form"; dc logs --tail 30 helpdesk; return 1; }
  subject="Web form smoke $(random_hex 6)"
  email="smoke-web-$(random_hex 6)@example.test"
  printf '%s' "$subject" > "$key_dir/webform-subject"
  proof="$(make_proof)" || { echo "$proof"; return 1; }
  body="$(printf '{"name":"Smoke Web","email":"%s","subject":"%s","text":"Smoke test request","proof":"%s"}' "$email" "$subject" "$proof")"
  out="$(net_http helpdesk 8080 POST /v1/public/web-form/submissions "" application/json "$body")"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "202" ] || { echo "the first submission gave: $out"; return 1; }
  out="$(net_http helpdesk 8080 POST /v1/public/web-form/submissions "" application/json "$body")"
  if [ "$(printf '%s\n' "$out" | http_status_of)" != "422" ] || ! printf '%s' "$out" | grep -q 'invalid_proof'; then
    echo "the same proof did not give 422 invalid_proof: $out"
    return 1
  fi
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:ticket:read")" || { echo "$token"; return 1; }
  out="$(net_http helpdesk 8080 GET "/v1/tickets?pageSize=50" "$token" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "GET /v1/tickets gave: $out"; return 1; }
  # Take the ticket with the subject of this check. Parse the list with jq.
  items="$(printf '%s\n' "$out" | http_body_of | jq -c --arg s "$subject" '[.items[]? | select(.subject == $s)] | first // empty' 2>/dev/null)"
  [ -n "$items" ] || { echo "no ticket with the subject '$subject': $out"; return 1; }
  [ "$(printf '%s' "$items" | jq -r '.channel // empty')" = "web" ] || { echo "the ticket has not the channel web: $items"; return 1; }
  [ "$(printf '%s' "$items" | jq -r '.sla | type')" = "object" ] || { echo "the ticket has no sla field: $items"; return 1; }
}

# 026-S3: SlaPolicies_list gives the 4 policies.
test_sla_policies_list() {
  local token out body priority
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:ticket:read")" || { echo "$token"; return 1; }
  out="$(net_http helpdesk 8080 GET /v1/sla-policies "$token" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "GET /v1/sla-policies gave: $out"; return 1; }
  body="$(printf '%s\n' "$out" | http_body_of | tr -d ' \n')"
  [ "$(printf '%s' "$body" | grep -o '"priority":"[a-z]*"' | wc -l | tr -d ' ')" = "4" ] || { echo "not 4 policies: $body"; return 1; }
  for priority in urgent high normal low; do
    printf '%s' "$body" | grep -qF "\"priority\":\"$priority\"" || { echo "no policy $priority: $body"; return 1; }
  done
}

# 026-S4: the audit service has the entry helpdesk:ticket:create with the channel web.
test_webform_audit() {
  wait_audit_rows 90 "service = 'helpdesk' AND action = 'helpdesk:ticket:create' AND result = 'success' AND details->>'channel' = 'web'" ||
    { dc logs --tail 20 helpdesk; return 1; }
}

# 026-S5: the role support_agent cannot change the SLA policies. Identity refuses the scope helpdesk:sla_policy:write
# with invalid_scope, or it gives a token with no helpdesk:sla_policy:write. Both results are safe.
test_sla_write_scope_refused() {
  local out payload
  if out="$(client_token smoke_helpdesk helpdesk "helpdesk:sla_policy:write")"; then
    # A JWT payload is base64url. The check reads the claims as text.
    payload="$(printf '%s' "$out" | cut -d. -f2 | tr '_-' '/+')"
    while [ $(( ${#payload} % 4 )) -ne 0 ]; do payload="$payload="; done
    payload="$(printf '%s' "$payload" | openssl base64 -d -A 2>/dev/null)"
    if printf '%s' "$payload" | grep -qF 'helpdesk:sla_policy:write'; then
      echo "the token of the support agent has helpdesk:sla_policy:write: $payload"
      return 1
    fi
    return 0
  fi
  case "$out" in
    "token request status 400, error invalid_scope") ;;
    *) echo "unexpected result: $out"; return 1 ;;
  esac
}

# 078-S1: the role support_agent cannot change the teams. Identity refuses the scope helpdesk:team:write
# with invalid_scope, or it gives a token with no helpdesk:team:write. Both results are safe.
test_team_write_scope_refused() {
  local out payload
  if out="$(client_token smoke_helpdesk helpdesk "helpdesk:team:write")"; then
    payload="$(printf '%s' "$out" | cut -d. -f2 | tr '_-' '/+')"
    while [ $(( ${#payload} % 4 )) -ne 0 ]; do payload="$payload="; done
    payload="$(printf '%s' "$payload" | openssl base64 -d -A 2>/dev/null)"
    if printf '%s' "$payload" | grep -qF 'helpdesk:team:write'; then
      echo "the token of the support agent has helpdesk:team:write: $payload"
      return 1
    fi
    return 0
  fi
  case "$out" in
    "token request status 400, error invalid_scope") ;;
    *) echo "unexpected result: $out"; return 1 ;;
  esac
}

# The helpdesk UI checks (UI1 to UI8) use net_http from the container postgres. The output has the
# status line, the headers, and the body.

# The value of a response header, from the output of net_http (on stdin). Argument: the header name.
# The match of the name ignores the case.
header_value() {
  sed '/^$/q' | grep -i -m 1 "^$1:" | sed 's/^[^:]*:[[:space:]]*//; s/[[:space:]]*$//'
}

# The origin (scheme, host, and port) of a URL. Argument: the URL.
url_origin() {
  printf '%s' "$1" | sed -E 's#^(https?://[^/]+).*#\1#'
}

# Check that a header of a response has an exact value. Arguments: the response, the name, the value.
expect_header() {
  local got
  got="$(printf '%s\n' "$1" | header_value "$2")"
  [ "$got" = "$3" ] || { echo "the header $2 is '$got' and not '$3'"; return 1; }
}

# UI1: the helpdesk serves the UI on / with the headers of helpdesk#11 D3.
test_ui_root() {
  local out csp
  out="$(net_http helpdesk 8080 GET / "" text/html)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "GET / gave: $out"; return 1; }
  csp="default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self' $(url_origin "$(envval IDENTITY_ISSUER)"); object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'"
  expect_header "$out" Content-Type "text/html; charset=utf-8" || return 1
  expect_header "$out" Cache-Control "no-cache" || return 1
  expect_header "$out" Content-Security-Policy "$csp" || return 1
  expect_header "$out" X-Content-Type-Options "nosniff" || return 1
  expect_header "$out" Referrer-Policy "no-referrer" || return 1
  expect_header "$out" Cross-Origin-Opener-Policy "same-origin" || return 1
}

# UI2: /config.json has the issuer and the client ID of the UI.
test_ui_config() {
  local out body
  out="$(net_http helpdesk 8080 GET /config.json "" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "GET /config.json gave: $out"; return 1; }
  body="$(printf '%s\n' "$out" | http_body_of | tr -d ' \n')"
  printf '%s' "$body" | grep -qF "\"issuer\":\"$(envval IDENTITY_ISSUER)\"" || { echo "wrong issuer in: $body"; return 1; }
  printf '%s' "$body" | grep -qF '"clientId":"helpdesk-ui"' || { echo "wrong clientId in: $body"; return 1; }
  expect_header "$out" Cache-Control "no-store" || return 1
}

# UI3: the URL of a link template gives the HTML of the UI.
test_ui_link_template() {
  local out root
  out="$(net_http helpdesk 8080 GET "/tickets/00000000-0000-4000-8000-000000000000" "" text/html)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "GET /tickets/<uuid> gave: $out"; return 1; }
  printf '%s\n' "$out" | header_value Content-Type | grep -qi '^text/html' || { echo "not HTML: $out"; return 1; }
  # The body must be the document of the UI. It must be the same as the body of GET /.
  root="$(net_http helpdesk 8080 GET / "" text/html)"
  [ -n "$(printf '%s\n' "$out" | http_body_of)" ] || { echo "empty body: $out"; return 1; }
  [ "$(printf '%s\n' "$out" | http_body_of)" = "$(printf '%s\n' "$root" | http_body_of)" ] \
    || { echo "the body is not the document of GET /: $out"; return 1; }
}

# UI4: identity answers the CORS preflight for the origin of the helpdesk.
test_ui_cors() {
  local out base
  base="$(envval HELPDESK_PUBLIC_BASE_URL)"
  out="$(net_http identity 8080 OPTIONS /oauth/token "" text/plain "" "Origin: $base"$'\r\n'"Access-Control-Request-Method: POST")"
  expect_header "$out" Access-Control-Allow-Origin "$base" || { echo "$out"; return 1; }
}

# UI5: identity accepts the authorization request of the UI (7 helpdesk scopes, plan 026 D11 and helpdesk 0.16.0) and redirects to the login page.
test_ui_authorize() {
  local out base scope code redirect
  base="$(envval HELPDESK_PUBLIC_BASE_URL)"
  redirect="$base/auth/callback"
  redirect="${redirect//:/%3A}"
  redirect="${redirect//\//%2F}"
  scope="openid%20email%20profile%20offline_access%20helpdesk:ticket:read%20helpdesk:ticket:write%20helpdesk:ticket:reply%20helpdesk:customer:read%20helpdesk:customer:write%20helpdesk:sla_policy:write%20helpdesk:team:write"
  out="$(net_http identity 8080 GET "/oauth/authorize?client_id=helpdesk-ui&redirect_uri=$redirect&response_type=code&scope=$scope&state=$(random_hex 16)&nonce=$(random_hex 16)&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&code_challenge_method=S256" "" text/plain)"
  code="$(printf '%s\n' "$out" | http_status_of)"
  case "$code" in
    302 | 303 | 307) ;;
    *) echo "the authorization request gave status $code: $out"; return 1 ;;
  esac
  printf '%s\n' "$out" | header_value Location | grep -qF '/login?authRequest=' || { echo "no redirect to the login page: $out"; return 1; }
}

# The sender address of the helpdesk replies. The smoke env file sets it. The default of compose.yaml is the same.
helpdesk_from() {
  local from
  from="$(envval HELPDESK_EMAIL_FROM)"
  printf '%s' "${from:-support@example.com}"
}

# 049-S2: the email admin makes the sender rule of the app helpdesk (the kind address, not domain). An agent token
# with the scope helpdesk:ticket:reply sends a reply. Mailpit gets the email to the customer with the token
# [#<number>] in the subject, and the reply has the delivery status sent. Each wait is 120 seconds at most.
test_helpdesk_reply() {
  local etoken token out status customer ticket number email end sent
  require_jq || return 1
  etoken="$(client_token smoke_email_admin email "email:sender:write")" || { echo "$etoken"; return 1; }
  out="$(net_http email 8080 POST /v1/sender-rules "$etoken" application/json \
    "{\"app\":\"helpdesk\",\"kind\":\"address\",\"value\":\"$(helpdesk_from)\"}")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "201" ] || { echo "POST /v1/sender-rules for the helpdesk gave: $out"; return 1; }
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:customer:write helpdesk:ticket:write helpdesk:ticket:read helpdesk:ticket:reply")" ||
    { echo "$token"; return 1; }
  email="reply-$(random_hex 6)@example.test"
  out="$(net_http helpdesk 8080 POST /v1/customers "$token" application/json "{\"name\":\"Reply Customer\",\"email\":\"$email\"}")"
  customer="$(printf '%s\n' "$out" | http_body_of | json_string id)"
  { [ "$(printf '%s\n' "$out" | http_status_of)" = "201" ] && [ -n "$customer" ]; } || { echo "POST /v1/customers gave: $out"; return 1; }
  out="$(net_http helpdesk 8080 POST /v1/tickets "$token" application/json "{\"subject\":\"Reply ticket\",\"customerId\":\"$customer\"}")"
  ticket="$(printf '%s\n' "$out" | http_body_of | json_string id)"
  number="$(printf '%s\n' "$out" | http_body_of | jq -r '.number // empty')"
  { [ "$(printf '%s\n' "$out" | http_status_of)" = "201" ] && [ -n "$ticket" ] && [ -n "$number" ]; } || { echo "POST /v1/tickets gave: $out"; return 1; }
  printf '%s\n' "$ticket" >"$key_dir/reply-ticket-id"
  out="$(net_http helpdesk 8080 POST "/v1/tickets/$ticket/replies" "$token" application/json '{"text":"Smoke reply text"}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "202" ] || { echo "POST /v1/tickets/$ticket/replies gave: $out"; return 1; }
  end=$((SECONDS + 120))
  until [ "$(mailpit_get /api/v1/messages | jq --arg n "[#$number]" --arg to "$email" --arg from "$(helpdesk_from)" \
    '[.messages[]? | select((.Subject | contains($n)) and (any(.To[]?; .Address == $to)) and .From.Address == $from)] | length' 2>/dev/null)" = "1" ]; do
    if [ "$SECONDS" -ge "$end" ]; then
      echo "Mailpit has no email from $(helpdesk_from) to the customer with [#$number] in the subject in 120 seconds"
      dc logs --tail 20 helpdesk email
      return 1
    fi
    sleep 2
  done
  end=$((SECONDS + 120))
  while :; do
    out="$(net_http helpdesk 8080 GET "/v1/tickets/$ticket/messages" "$token" application/json)"
    sent="$(printf '%s\n' "$out" | http_body_of | jq -r '[.items[]? | select(.kind == "agent_reply") | .deliveryStatus] | first // empty' 2>/dev/null)"
    [ "$sent" = "sent" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "the reply has the delivery status '$sent', not sent, after 120 seconds"
      echo "last response: $out"
      return 1
    fi
    sleep 2
  done
}

# Checks of plan 027 (test IDs 027-S1 to 027-S7): the subcommands assign-role and list-roles of identity and
# sender-rules of the email service. They run after 049-S2, so the sender rule of the helpdesk exists. The
# identity command runs in the identity container. The email command runs in a new container with no
# dependencies (--no-deps), as an operator does it on a stack that runs.
cli_role_email="smoke-cli-role@example.test"
cli_rule_value="smoke-cli@example.test"

# Run "dc run" for the email service with an outer time limit of 120 s (plan 032, D2). The caller gives
# --timeout 60s to the email CLI, so the CLI ends the command first with a clear error. The outer limit ends the
# Compose client if the cause is outside the binary. Arguments: the arguments of "dc run" after "run". The
# standard input passes unchanged and is never logged. On exit code 124 or 137, it writes a message to
# $key_dir/cli-err and the state of the containers to $key_dir/cli-timeout.log.
email_timeout_warned=0
email_dc_run() {
  local code=0
  if ! command -v timeout >/dev/null 2>&1; then
    if [ "$email_timeout_warned" = "0" ]; then
      echo "warning: timeout is not installed. The email CLI runs with no outer time limit." >&2
      email_timeout_warned=1
    fi
    dc run "$@"
    return
  fi
  project="$project" env_file="$env_file" webform_on="$webform_on" \
    timeout --kill-after=10s 120s bash -c "$(declare -f dc)"'; dc run "$@"' _ "$@" || code=$?
  if [ "$code" = "124" ] || [ "$code" = "137" ]; then
    echo "email CLI did not end in 120 s: $*" >>"$key_dir/cli-err"
    # SIGKILL stops the Compose client but not the run container. Write the state first, then remove the container.
    {
      dc ps -a
      dc logs --no-color --tail 50 email postgres
    } >"$key_dir/cli-timeout.log" 2>&1
    docker ps -aq --filter "label=com.docker.compose.project=$project" --filter "label=com.docker.compose.service=email" \
      --filter "label=com.docker.compose.oneoff=True" | xargs -r docker rm -f >>"$key_dir/cli-timeout.log" 2>&1 || true
  fi
  return "$code"
}

# Run the email sender-rules command. Arguments: the arguments after "email". It writes the output to
# $key_dir/cli-out and $key_dir/cli-err and gives the exit code of the command. The caller puts
# --timeout 60s after the subcommand.
email_cli() {
  email_dc_run --rm --no-deps -T email "$@" >"$key_dir/cli-out" 2>"$key_dir/cli-err"
}

# 027-S1: assign-role gives exit 0 and the output "assigned", with no note: line on stderr. A second run gives
# "already assigned".
test_cli_assign_role() {
  local uid hex out
  hex="$(openssl rand -hex 32 | tr -d '\r\n')"
  uid="${hex:0:8}-${hex:8:4}-4${hex:13:3}-8${hex:17:3}-${hex:20:12}"
  pg identity "$(envval IDENTITY_DB_PASSWORD)" identity -c "
    INSERT INTO users (id, email, name, status, created_at, updated_at)
      VALUES ('$uid', '$cli_role_email', 'Smoke cli role', 'active', now(), now());" >/dev/null ||
    { echo "the insert of the user failed"; return 1; }
  out="$(dc exec -T identity /identity assign-role "$cli_role_email" helpdesk:support_agent 2>"$key_dir/cli-err")" ||
    { echo "assign-role failed: $out $(cat "$key_dir/cli-err")"; return 1; }
  [ "$out" = "assigned" ] || { echo "assign-role gave '$out', not 'assigned'"; return 1; }
  # The command writes log lines to stderr. A line that starts with "note:" gives a warning for a user that is not active.
  ! grep -q '^note:' "$key_dir/cli-err" || { echo "assign-role wrote a note: $(cat "$key_dir/cli-err")"; return 1; }
  out="$(dc exec -T identity /identity assign-role "$cli_role_email" helpdesk:support_agent 2>/dev/null)" ||
    { echo "the second assign-role failed"; return 1; }
  [ "$out" = "already assigned" ] || { echo "the second assign-role gave '$out', not 'already assigned'"; return 1; }
}

# 027-S2: list-roles has the role with the source api.
test_cli_list_roles() {
  local out
  out="$(dc exec -T identity /identity list-roles "$cli_role_email" 2>/dev/null)" || { echo "list-roles failed"; return 1; }
  printf '%s\n' "$out" | grep -qxF 'helpdesk:support_agent api' || { echo "list-roles gave: $out"; return 1; }
}

# 027-S3: sender-rules create gives "created <id>", then "exists <id>" with the same ID. The rule of 049-S2
# gives "exists <id>" too.
test_cli_sender_rule_create() {
  local out first second
  email_cli sender-rules create --timeout 60s --app helpdesk --kind address --value "$cli_rule_value" ||
    { echo "create failed: $(cat "$key_dir/cli-out" "$key_dir/cli-err")"; return 1; }
  out="$(cat "$key_dir/cli-out")"
  case "$out" in "created "*) first="${out#created }" ;; *) echo "create gave '$out'"; return 1 ;; esac
  printf '%s' "$first" >"$key_dir/cli-rule-id"
  email_cli sender-rules create --timeout 60s --app helpdesk --kind address --value "$cli_rule_value" ||
    { echo "the second create failed: $(cat "$key_dir/cli-out" "$key_dir/cli-err")"; return 1; }
  second="$(cat "$key_dir/cli-out")"
  [ "$second" = "exists $first" ] || { echo "the second create gave '$second', not 'exists $first'"; return 1; }
  email_cli sender-rules create --timeout 60s --app helpdesk --kind address --value "$(helpdesk_from)" ||
    { echo "the create of the 049-S2 rule failed: $(cat "$key_dir/cli-out" "$key_dir/cli-err")"; return 1; }
  [ "$(cut -d' ' -f1 "$key_dir/cli-out")" = "exists" ] || { echo "the 049-S2 rule gave: $(cat "$key_dir/cli-out")"; return 1; }
}

# 027-S4: sender-rules list has the line of the rule of 027-S3.
test_cli_sender_rule_list() {
  local id
  id="$(cat "$key_dir/cli-rule-id" 2>/dev/null)"
  [ -n "$id" ] || { echo "no rule ID from 027-S3"; return 1; }
  email_cli sender-rules list --timeout 60s --app helpdesk || { echo "list failed: $(cat "$key_dir/cli-err")"; return 1; }
  grep -qxF "$id helpdesk address $cli_rule_value" "$key_dir/cli-out" || { echo "list gave: $(cat "$key_dir/cli-out")"; return 1; }
}

# 027-S5: assign-role with an unknown role gives exit 1 and the manifest text.
test_cli_unknown_role() {
  local code=0
  dc exec -T identity /identity assign-role "$cli_role_email" helpdesk:missing >/dev/null 2>"$key_dir/cli-err" || code=$?
  [ "$code" = "1" ] || { echo "assign-role with an unknown role gave exit code $code"; return 1; }
  grep -qF 'not in a published manifest' "$key_dir/cli-err" || { echo "the error has no manifest text: $(cat "$key_dir/cli-err")"; return 1; }
}

# 027-S6: sender-rules create with a value that is not an address gives exit 1 and the validation text.
test_cli_sender_rule_invalid() {
  local code=0
  email_cli sender-rules create --timeout 60s --app helpdesk --kind address --value example.com || code=$?
  [ "$code" = "1" ] || { echo "create with an invalid value gave exit code $code"; return 1; }
  grep -q '^sender-rules create failed: ' "$key_dir/cli-err" || { echo "the error text is: $(cat "$key_dir/cli-err")"; return 1; }
  grep -qF 'value' "$key_dir/cli-err" || { echo "the error is not a validation error of the value: $(cat "$key_dir/cli-err")"; return 1; }
}

# 027-S7: sender-rules create with --app pager gives "created <id>", then "exists <id>" with the same ID. Each
# run ends in less than 120 s. The list for the app pager has the rule. The value differs from the rule of 022-S2.
test_cli_sender_rule_pager() {
  local out first second start took pager_value
  pager_value="smoke-cli-pager@example.test"
  start="$SECONDS"
  email_cli sender-rules create --timeout 60s --app pager --kind address --value "$pager_value" ||
    { echo "pager create failed: $(cat "$key_dir/cli-out" "$key_dir/cli-err")"; return 1; }
  took=$((SECONDS - start))
  [ "$took" -lt 120 ] || { echo "the first pager create took $took s"; return 1; }
  out="$(cat "$key_dir/cli-out")"
  case "$out" in "created "*) first="${out#created }" ;; *) echo "pager create gave '$out'"; return 1 ;; esac
  start="$SECONDS"
  email_cli sender-rules create --timeout 60s --app pager --kind address --value "$pager_value" ||
    { echo "the second pager create failed: $(cat "$key_dir/cli-out" "$key_dir/cli-err")"; return 1; }
  took=$((SECONDS - start))
  [ "$took" -lt 120 ] || { echo "the second pager create took $took s"; return 1; }
  second="$(cat "$key_dir/cli-out")"
  [ "$second" = "exists $first" ] || { echo "the second pager create gave '$second', not 'exists $first'"; return 1; }
  email_cli sender-rules list --timeout 60s --app pager || { echo "pager list failed: $(cat "$key_dir/cli-err")"; return 1; }
  grep -qxF "$first pager address $pager_value" "$key_dir/cli-out" || { echo "pager list gave: $(cat "$key_dir/cli-out")"; return 1; }
}

# Checks of plan 034 (test IDs 068-S1 to 068-S8): the command "identity invite" sends the invite email through the
# email service. They run after 027-S7 and use the user $cli_role_email of 027-S1. The invite token is a
# credential, so the checks write it only to files in $key_dir and never to the output.
# The sender address of the invite emails. The smoke env file sets it. The default of compose.yaml is the same.
identity_from() {
  local from
  from="$(envval IDENTITY_EMAIL_FROM | tr -d '\r')"
  printf '%s' "${from:-no-reply@example.com}"
}

# The IDs of the Mailpit messages to an address from the invite sender. Argument: the address.
invite_message_ids() {
  mailpit_get /api/v1/messages | jq -r --arg to "$1" --arg from "$(identity_from)" \
    '.messages[]? | select((any(.To[]?; .Address == $to)) and .From.Address == $from) | .ID' 2>/dev/null
}

# Wait up to 120 s until Mailpit has the number of messages to an address. Arguments: the address and the number.
wait_invite_messages() {
  local end
  end=$((SECONDS + 120))
  until [ "$(invite_message_ids "$1" | wc -l | tr -d ' ')" = "$2" ]; do
    if [ "$SECONDS" -ge "$end" ]; then
      echo "Mailpit has not $2 invite email(s) to $1 in 120 seconds"
      dc logs --tail 20 identity email
      return 1
    fi
    sleep 2
  done
}

# Check one invite email and save its token. Arguments: the address and the message ID. It checks the sender and
# the link in the body. It checks that the subject has no token. It appends the token to $key_dir/invite-tokens.
check_invite_message() {
  local msg subject text token link issuer
  issuer="$(envval IDENTITY_ISSUER | tr -d '\r')"
  msg="$(mailpit_get "/api/v1/message/$2")" || { echo "Mailpit gave no message $2"; return 1; }
  subject="$(printf '%s' "$msg" | jq -r '.Subject')"
  text="$(printf '%s' "$msg" | jq -r '[.Text, .HTML] | join("\n")')"
  link="$(printf '%s' "$text" | grep -oF "$issuer/invite?token=" | head -n 1)" || true
  [ -n "$link" ] || { echo "the invite email to $1 has no link $issuer/invite?token="; return 1; }
  token="$(printf '%s' "$text" | grep -oE "${issuer}/invite\?token=[A-Za-z0-9._~%-]{20,}" | head -n 1 | sed 's/^[^=]*=//')" || true
  [ -n "$token" ] || { echo "the invite email to $1 has no token of 20 or more characters"; return 1; }
  case "$subject" in *"$token"*) echo "the subject of the invite email has the token"; return 1 ;; esac
  printf '%s\n' "$token" >>"$key_dir/invite-tokens"
}

# 068-S1: the email admin makes the sender rule of the app identity. The output is created or exists.
test_invite_sender_rule() {
  email_cli sender-rules create --timeout 60s --app identity --kind address --value "$(identity_from)" ||
    { echo "create failed: $(cat "$key_dir/cli-out" "$key_dir/cli-err")"; return 1; }
  grep -qE '^(created|exists) ' "$key_dir/cli-out" || { echo "create gave: $(cat "$key_dir/cli-out")"; return 1; }
}

# 068-S2: invite gives exit 0 and the output invited. The stdout and stderr go to files.
test_invite_new() {
  local invite_email
  invite_email="smoke-invite-$(random_hex 6)@example.com"
  printf '%s' "$invite_email" >"$key_dir/invite-email"
  : >"$key_dir/invite-tokens"
  dc exec -T identity /identity invite "$invite_email" helpdesk:support_agent >"$key_dir/invite-out" 2>"$key_dir/invite-err" ||
    { echo "invite failed with exit code $?: $(cat "$key_dir/invite-err")"; return 1; }
  [ "$(cat "$key_dir/invite-out")" = "invited" ] || { echo "invite gave '$(cat "$key_dir/invite-out")', not 'invited'"; return 1; }
}

# 068-S3: Mailpit has one email to the address from the invite sender. The body has the invite link.
test_invite_email() {
  local email id
  require_jq || return 1
  email="$(cat "$key_dir/invite-email" 2>/dev/null)"
  [ -n "$email" ] || { echo "no address from 068-S2"; return 1; }
  wait_invite_messages "$email" 1 || return 1
  id="$(invite_message_ids "$email" | head -n 1)"
  check_invite_message "$email" "$id"
}

# 068-S4: list-roles for the invited user has the role helpdesk:support_agent.
test_invite_role() {
  local email out
  email="$(cat "$key_dir/invite-email" 2>/dev/null)"
  [ -n "$email" ] || { echo "no address from 068-S2"; return 1; }
  out="$(dc exec -T identity /identity list-roles "$email" 2>/dev/null)" || { echo "list-roles failed"; return 1; }
  printf '%s\n' "$out" | grep -q '^helpdesk:support_agent' || { echo "list-roles gave: $out"; return 1; }
}

# 068-S5: a second invite gives exit 0 and the output invited again. A second email arrives. The stdout and stderr
# go to the same files, so 068-S8 searches both runs.
test_invite_again() {
  local email id first
  email="$(cat "$key_dir/invite-email" 2>/dev/null)"
  [ -n "$email" ] || { echo "no address from 068-S2"; return 1; }
  first="$(invite_message_ids "$email" | head -n 1)"
  dc exec -T identity /identity invite "$email" helpdesk:support_agent >>"$key_dir/invite-out" 2>>"$key_dir/invite-err" ||
    { echo "the second invite failed with exit code $?: $(cat "$key_dir/invite-err")"; return 1; }
  [ "$(tail -n 1 "$key_dir/invite-out")" = "invited again" ] ||
    { echo "the second invite gave '$(tail -n 1 "$key_dir/invite-out")', not 'invited again'"; return 1; }
  wait_invite_messages "$email" 2 || return 1
  id="$(invite_message_ids "$email" | grep -vxF "$first" | head -n 1)"
  [ -n "$id" ] || { echo "no new invite email"; return 1; }
  check_invite_message "$email" "$id"
}

# 068-S6: invite for the active user of 027-S1 gives exit 1, no stdout, and stderr with assign-role. No email.
test_invite_active() {
  local code=0 before after
  before="$(invite_message_ids "$cli_role_email" | wc -l | tr -d ' ')"
  dc exec -T identity /identity invite "$cli_role_email" helpdesk:support_agent >"$key_dir/invite-active-out" 2>"$key_dir/invite-active-err" || code=$?
  [ "$code" = "1" ] || { echo "invite of an active user gave exit code $code"; return 1; }
  [ ! -s "$key_dir/invite-active-out" ] || { echo "invite of an active user wrote to stdout"; return 1; }
  grep -qF 'assign-role' "$key_dir/invite-active-err" || { echo "stderr has no assign-role: $(cat "$key_dir/invite-active-err")"; return 1; }
  sleep 10
  after="$(invite_message_ids "$cli_role_email" | wc -l | tr -d ' ')"
  [ "$before" = "$after" ] || { echo "the invite of an active user sent an email"; return 1; }
}

# 068-S7: invite --print-link gives exit 0 and only the link on stdout. No email.
test_invite_print_link() {
  local email out issuer
  issuer="$(envval IDENTITY_ISSUER | tr -d '\r')"
  email="smoke-link-$(random_hex 6)@example.com"
  dc exec -T identity /identity invite --print-link "$email" helpdesk:support_agent >"$key_dir/invite-link-out" 2>"$key_dir/invite-link-err" ||
    { echo "invite --print-link failed with exit code $?: $(cat "$key_dir/invite-link-err")"; return 1; }
  [ "$(wc -l <"$key_dir/invite-link-out" | tr -d ' ')" -le 1 ] || { echo "invite --print-link wrote more than one line"; return 1; }
  out="$(tr -d '\r\n' <"$key_dir/invite-link-out")"
  case "$out" in "$issuer/invite?token="?*) ;; *) echo "invite --print-link wrote a text that is not the link"; return 1 ;; esac
  printf '%s\n' "${out#*token=}" >>"$key_dir/invite-tokens"
  sleep 10
  [ "$(invite_message_ids "$email" | wc -l | tr -d ' ')" = "0" ] || { echo "invite --print-link sent an email"; return 1; }
}

# 068-S8: no invite token is in the stderr of the invite runs, in the stdout of 068-S2 and 068-S5, or in the logs
# of identity and email. The stdout of 068-S7 is the link, so the check does not search it. The command
# "docker compose exec" gives the log of the command on its own stderr, so the captured files are necessary.
test_invite_no_token_in_logs() {
  local f
  [ "$(grep -c . "$key_dir/invite-tokens" 2>/dev/null)" -ge 3 ] || { echo "the token file has less than 3 tokens"; return 1; }
  for f in "$key_dir/invite-err" "$key_dir/invite-out" "$key_dir/invite-active-err" "$key_dir/invite-link-err"; do
    ! grep -qF -f "$key_dir/invite-tokens" "$f" || { echo "an invite token is in $(basename "$f")"; return 1; }
  done
  ! dc logs --no-color identity | grep -qF -f "$key_dir/invite-tokens" || { echo "an invite token is in the identity log"; return 1; }
  ! dc logs --no-color email | grep -qF -f "$key_dir/invite-tokens" || { echo "an invite token is in the email log"; return 1; }
}

# 049-S5: a token with the scope helpdesk:ticket:write only cannot reply. The result is 403 insufficient_scope,
# and the audit database has one new denied entry of the action helpdesk:ticket:reply.
test_helpdesk_reply_denied() {
  local token out ticket before cond end
  cond="service = 'helpdesk' AND action = 'helpdesk:ticket:reply' AND result = 'denied' AND actor = 'smoke_helpdesk'"
  ticket="$(cat "$key_dir/reply-ticket-id" 2>/dev/null)"
  [ -n "$ticket" ] || { echo "no ticket ID from 049-S2"; return 1; }
  before="$(audit_count "$cond")"
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:ticket:write")" || { echo "$token"; return 1; }
  out="$(net_http helpdesk 8080 POST "/v1/tickets/$ticket/replies" "$token" application/json '{"text":"Not allowed"}')"
  if [ "$(printf '%s\n' "$out" | http_status_of)" != "403" ] || ! printf '%s' "$out" | grep -qF 'insufficient_scope'; then
    echo "a reply with a write scope gave: $out"
    return 1
  fi
  end=$((SECONDS + 90))
  until [ "$(audit_count "$cond")" = "$((before + 1))" ]; do
    if [ "$SECONDS" -ge "$end" ]; then
      echo "the audit database has $(audit_count "$cond") denied entries, not $((before + 1))"
      return 1
    fi
    sleep 3
  done
}

# 049-S3: the smoke test cannot make a real inbound email (no SES). The Valkey admin adds the event
# email.inbound.received with an ID that the email service does not have. The helpdesk reads the event with
# its own token (stream ACL, group, role email:inbound_reader), gets 404, and records the outcome expired.
# The email service writes the audit entry with the result invalid and the detail not_found.
test_helpdesk_inbound_event() {
  local id event_id end outcome pending
  id="$(openssl rand -hex 16 | sed -E 's/^(.{8})(.{4})(.{3})(.{3})(.{12}).*/\1-\2-4\3-8\4-\5/')"
  event_id="$(openssl rand -hex 16 | sed -E 's/^(.{8})(.{4})(.{3})(.{3})(.{12}).*/\1-\2-4\3-8\4-\5/')"
  vk_admin XADD events.stream:email '*' event \
    "{\"specversion\":\"1.0\",\"id\":\"$event_id\",\"source\":\"/email\",\"type\":\"email.inbound.received\",\"subject\":\"inbound-messages/$id\",\"time\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"datacontenttype\":\"application/json\",\"data\":{\"inboundMessageId\":\"$id\",\"recipientCount\":1,\"sizeBytes\":100,\"attachmentCount\":0,\"hasText\":true,\"hasHtml\":false,\"isReply\":false,\"autoSubmitted\":false,\"verdicts\":{\"spam\":\"pass\",\"virus\":\"pass\",\"spf\":\"pass\",\"dkim\":\"pass\",\"dmarc\":\"pass\"}}}" >/dev/null ||
    { echo "XADD to events.stream:email failed"; return 1; }
  end=$((SECONDS + 90))
  while :; do
    outcome="$(pg helpdesk "$(envval HELPDESK_DB_PASSWORD)" helpdesk -c "SELECT outcome FROM inbound_emails WHERE inbound_message_id = '$id'" | tr -d '\r')"
    [ "$outcome" = "expired" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "inbound_emails has the outcome '$outcome' for $id, not expired, after 90 seconds"
      dc logs --tail 20 helpdesk
      return 1
    fi
    sleep 3
  done
  pending="$(vk_admin XPENDING events.stream:email helpdesk | tr -d '\r' | head -n 1)"
  [ "$pending" = "0" ] || { echo "the group helpdesk has $pending pending entries on events.stream:email, not 0"; return 1; }
  wait_audit_rows 90 "service = 'email' AND action = 'email:inbound_message:read' AND result = 'invalid' AND details->>'result' = 'not_found' AND target_id = '$id' AND actor = 'helpdesk'" ||
    return 1
}

# UI6: the UI does not change the API. A request with no token gets 401.
test_ui_api_unchanged() {
  local out
  out="$(net_http helpdesk 8080 GET /v1/tickets "" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "401" ] || { echo "GET /v1/tickets gave: $out"; return 1; }
  printf '%s\n' "$out" | header_value Content-Type | grep -qi 'problem+json' || { echo "not a Problem: $out"; return 1; }
}

# UI7: the well-known paths of the authorization server and the protected resource give 404 with a
# body that is not HTML. The metadata path of the MCP endpoint still gives 200.
test_ui_well_known() {
  local out path
  for path in /.well-known/oauth-authorization-server /.well-known/oauth-protected-resource; do
    out="$(net_http helpdesk 8080 GET "$path" "" application/json)"
    [ "$(printf '%s\n' "$out" | http_status_of)" = "404" ] || { echo "GET $path gave: $out"; return 1; }
    if printf '%s\n' "$out" | http_body_of | grep -qi '<html\|<!doctype'; then
      echo "GET $path gave an HTML body: $out"
      return 1
    fi
  done
  out="$(net_http helpdesk 8080 GET /.well-known/oauth-protected-resource/mcp "" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "the MCP metadata gave: $out"; return 1; }
}

# UI8: GET /v1 gives 404 and no redirect. The body is not the HTML of the UI. The helpdesk image 0.5.0
# gives the plain text 404 of the Go router here, not a Problem.
test_ui_v1_root() {
  local out
  out="$(net_http helpdesk 8080 GET /v1 "" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "404" ] || { echo "GET /v1 gave: $out"; return 1; }
  if [ -n "$(printf '%s\n' "$out" | header_value Location)" ]; then
    echo "GET /v1 gave a redirect: $out"
    return 1
  fi
  if printf '%s\n' "$out" | header_value Content-Type | grep -qi 'text/html'; then
    echo "GET /v1 gave the type text/html: $out"
    return 1
  fi
  if printf '%s\n' "$out" | http_body_of | grep -qi '<html\|<!doctype'; then
    echo "GET /v1 gave an HTML body: $out"
    return 1
  fi
}

# A stateless request has the protocol version and the client capabilities in params._meta.
mcp_meta='"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}'

# A raw MCP request to the helpdesk from the container postgres, which is in the network "services".
# The output has the status line, the headers, and the body. BusyBox wget does not print the headers
# of an error response, so the request goes through nc. The server is stateless, so the request needs
# no handshake. The headers Mcp-Method and Mcp-Name must agree with the body.
# Arguments: the token (can be empty), the method, the name (the tool name or the resource URI, can be
# empty), the params without the braces (the _meta field is added).
mcp_raw() {
  local token="$1" method="$2" name="$3" params="$4" auth="" namehdr="" body
  if [ -n "$token" ]; then
    auth="Authorization: Bearer $token"$'\r\n'
  fi
  if [ -n "$name" ]; then
    namehdr="Mcp-Name: $name"$'\r\n'
  fi
  body="{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$method\",\"params\":{$mcp_meta${params:+,$params}}}"
  printf 'POST /mcp HTTP/1.0\r\nHost: helpdesk:8080\r\n%sContent-Type: application/json\r\nAccept: application/json, text/event-stream\r\nMCP-Protocol-Version: 2026-07-28\r\nMcp-Method: %s\r\n%sContent-Length: %s\r\n\r\n%s' \
    "$auth" "$method" "$namehdr" "${#body}" "$body" |
    dc exec -T postgres sh -c "(cat; sleep 2) | nc -w 5 helpdesk 8080" 2>&1 | tr -d '\r'
}

# A tools/call request. Arguments: the token, the tool name, the arguments as JSON.
mcp_call() {
  mcp_raw "$1" tools/call "$2" "\"name\":\"$2\",\"arguments\":$3"
}

# Succeed if the output of mcp_call is HTTP 200 with a tool result that is not an error.
mcp_ok() {
  [ "$(printf '%s\n' "$1" | http_status_of)" = "200" ] &&
    ! printf '%s' "$1" | grep -q '"isError" *: *true'
}

# The ticket ID of M1 is in a file for M2 and M3, because run_check runs a check in a subshell.
# The file is "$key_dir/mcp-ticket-id".

# M1: an MCP client creates a customer and a ticket with a scoped token.
test_mcp_create() {
  local token out customer
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:customer:write helpdesk:ticket:write helpdesk:ticket:read")" ||
    { echo "$token"; return 1; }
  out="$(mcp_call "$token" create_customer '{"name":"Smoke MCP Customer","email":"smoke-mcp@example.com"}')"
  mcp_ok "$out" || { echo "create_customer gave: $out"; return 1; }
  customer="$(printf '%s\n' "$out" | http_body_of | json_string id)"
  [ -n "$customer" ] || { echo "create_customer gave no customer ID: $out"; return 1; }
  out="$(mcp_call "$token" create_ticket "{\"subject\":\"Smoke MCP ticket\",\"customerId\":\"$customer\"}")"
  mcp_ok "$out" || { echo "create_ticket gave: $out"; return 1; }
  mcp_ticket_id="$(printf '%s\n' "$out" | http_body_of | json_string id)"
  printf '%s\n' "$mcp_ticket_id" >"$key_dir/mcp-ticket-id"
  [ -n "$mcp_ticket_id" ] || { echo "create_ticket gave no ticket ID: $out"; return 1; }
}

# M2: the audit database has the entry of the MCP ticket with the channel mcp.
test_mcp_audit() {
  mcp_ticket_id="$(cat "$key_dir/mcp-ticket-id" 2>/dev/null)"
  [ -n "$mcp_ticket_id" ] || { echo "M1 made no ticket"; return 1; }
  wait_audit_rows 90 "service = 'helpdesk' AND action = 'helpdesk:ticket:create' AND result = 'success' AND actor = 'smoke_helpdesk' AND target_id = '$mcp_ticket_id' AND details->>'channel' = 'mcp'" ||
    { dc logs --tail 20 helpdesk; return 1; }
}

mcp_event_in_stream() {
  # One entry is one line with the type and the subject, so both must be on the same line.
  vk_admin XRANGE events.stream:helpdesk - + 2>&1 | tr -d '\r' |
    grep -F "\"type\": \"helpdesk.ticket.created\"" | grep -qF "\"subject\": \"tickets/$mcp_ticket_id\""
}

# M3: the event stream of the helpdesk has the event of the MCP ticket.
test_mcp_event() {
  mcp_ticket_id="$(cat "$key_dir/mcp-ticket-id" 2>/dev/null)"
  [ -n "$mcp_ticket_id" ] || { echo "M1 made no ticket"; return 1; }
  if ! poll 90 mcp_event_in_stream; then
    echo "no event of the type helpdesk.ticket.created with the subject tickets/$mcp_ticket_id in events.stream:helpdesk"
    vk_admin XRANGE events.stream:helpdesk - + 2>&1 | tr -d '\r' | tail -n 12
    return 1
  fi
}

# M4: the event catalog has the type helpdesk.ticket.created with a data schema.
test_mcp_catalog() {
  local token out item
  token="$(client_token smoke_helpdesk events "events:catalog:read")" || { echo "$token"; return 1; }
  # The maximum of pageSize is 10 and the helpdesk has 9 event types (plan 026 D8), so one page of 10 still has all types.
  out="$(net_http events 8080 GET "/v1/event-types?app=helpdesk&pageSize=10" "$token" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "the event catalog gave: $out"; return 1; }
  # Put each item of the catalog on its own line, then take the item of the type. The data schema
  # must be in the same item as the type.
  item="$(printf '%s\n' "$out" | http_body_of | sed 's/{"app":"helpdesk"/\n&/g' | grep -F '"type":"helpdesk.ticket.created"')"
  [ -n "$item" ] || { echo "the catalog has no helpdesk.ticket.created: $out"; return 1; }
  printf '%s' "$item" | grep -q '"dataSchema":{' || { echo "the item helpdesk.ticket.created has no dataSchema: $item"; return 1; }
}

# The header lines of the output of mcp_raw (up to the empty line).
http_headers_of() {
  sed '/^$/q'
}

# M5: a token with the scope helpdesk:ticket:read only gets 403 with insufficient_scope in the header
# WWW-Authenticate on each write tool. The audit database has the denied entry of create_ticket with
# the channel mcp.
test_mcp_denied() {
  local token out zero="00000000-0000-4000-8000-000000000000" tool args
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:ticket:read")" || { echo "$token"; return 1; }
  for tool in create_ticket update_ticket create_customer update_customer; do
    case "$tool" in
      create_ticket) args="{\"subject\":\"Denied MCP ticket\",\"customerId\":\"$zero\"}" ;;
      update_ticket) args="{\"ticketId\":\"$zero\",\"subject\":\"Denied\"}" ;;
      create_customer) args='{"name":"Denied MCP Customer","email":"smoke-mcp-denied@example.com"}' ;;
      update_customer) args="{\"customerId\":\"$zero\",\"name\":\"Denied\"}" ;;
    esac
    out="$(mcp_call "$token" "$tool" "$args")"
    [ "$(printf '%s\n' "$out" | http_status_of)" = "403" ] || { echo "$tool with a read scope gave: $out"; return 1; }
    printf '%s\n' "$out" | http_headers_of | grep -qi '^www-authenticate:.*insufficient_scope' ||
      { echo "$tool: no insufficient_scope in the header WWW-Authenticate: $out"; return 1; }
  done
  wait_audit_rows 90 "service = 'helpdesk' AND action = 'helpdesk:ticket:create' AND result = 'denied' AND actor = 'smoke_helpdesk' AND details->>'channel' = 'mcp'"
}

# M6: tools/list has 22 tools (9 of helpdesk 0.7, 2 of helpdesk 0.8, the 2 SLA tools of helpdesk 0.12.0, and the 9 team and assignment tools of helpdesk 0.16.0). Each tool has its scope of the tools table of helpdesk#3 in _meta.
test_mcp_tools() {
  local token out count pair tool scope items
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:customer:write helpdesk:ticket:write helpdesk:ticket:read")" ||
    { echo "$token"; return 1; }
  out="$(mcp_raw "$token" tools/list "" "")"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "tools/list gave: $out"; return 1; }
  count="$(printf '%s' "$out" | grep -o '"name" *: *"[a-z_]*"' | grep -c -E '"(list|get|lookup|create|update)_(customers?|tickets?)"')"
  [ "$count" = "9" ] || { echo "tools/list has $count customer and ticket tools, not 9: $out"; return 1; }
  count="$(printf '%s' "$out" | grep -o '"name" *: *"[a-z_]*"' | grep -c -E '"(list_ticket_messages|reply_to_ticket)"')"
  [ "$count" = "2" ] || { echo "tools/list has $count message tools, not 2: $out"; return 1; }
  count="$(printf '%s' "$out" | grep -o 'ai\.techorion\.constellation/requiredScopes' | wc -l | tr -d ' ')"
  [ "$count" = "22" ] || { echo "$count tools have requiredScopes, not 22: $out"; return 1; }
  # Put each tool on its own line. The _meta field is the first field of a tool.
  items="$(printf '%s' "$out" | sed 's/{"_meta":{"ai\.techorion/\n&/g')"
  for pair in list_customers:helpdesk:customer:read get_customer:helpdesk:customer:read \
    lookup_customer:helpdesk:customer:read create_customer:helpdesk:customer:write \
    update_customer:helpdesk:customer:write list_tickets:helpdesk:ticket:read \
    get_ticket:helpdesk:ticket:read create_ticket:helpdesk:ticket:write update_ticket:helpdesk:ticket:write \
    list_ticket_messages:helpdesk:ticket:read reply_to_ticket:helpdesk:ticket:reply \
    list_sla_policies:helpdesk:ticket:read update_sla_policy:helpdesk:sla_policy:write \
    list_teams:helpdesk:ticket:read get_team:helpdesk:ticket:read create_team:helpdesk:team:write \
    update_team:helpdesk:team:write delete_team:helpdesk:team:write list_team_members:helpdesk:ticket:read \
    add_team_member:helpdesk:team:write remove_team_member:helpdesk:team:write assign_ticket:helpdesk:ticket:write; do
    tool="${pair%%:*}"
    scope="${pair#*:}"
    printf '%s\n' "$items" | grep -F "/requiredScopes\":[\"$scope\"]" | grep -qF "\"name\":\"$tool\"" ||
      { echo "the tool $tool has not the only scope $scope: $out"; return 1; }
  done
}

# M7: the link templates resource has the base URL and the two templates.
test_mcp_link_templates() {
  local token out want
  token="$(client_token smoke_helpdesk helpdesk "helpdesk:customer:write helpdesk:ticket:write helpdesk:ticket:read")" ||
    { echo "$token"; return 1; }
  out="$(mcp_raw "$token" resources/read "constellation://helpdesk/link-templates" "\"uri\":\"constellation://helpdesk/link-templates\"")"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "resources/read gave: $out"; return 1; }
  # The resource content is a JSON text in a string, so each quote has a backslash.
  out="${out//\\\"/\"}"
  for want in '"app":"helpdesk"' "\"baseUrl\":\"$(envval HELPDESK_PUBLIC_BASE_URL)\"" \
    '{base_url}/tickets/{id}' '{base_url}/customers/{id}'; do
    printf '%s' "$out" | tr -d ' ' | grep -qF -- "$want" || { echo "no $want in: $out"; return 1; }
  done
}

# M8: a request with no token gets 401 with resource_metadata. The metadata document is public.
test_mcp_no_token() {
  local out base
  base="$(envval HELPDESK_PUBLIC_BASE_URL)"
  out="$(mcp_raw "" tools/list "" "")"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "401" ] || { echo "no token gave: $out"; return 1; }
  printf '%s' "$out" | grep -qi 'www-authenticate:.*resource_metadata' || { echo "no resource_metadata in: $out"; return 1; }
  out="$(net_http helpdesk 8080 GET /.well-known/oauth-protected-resource/mcp "" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "metadata gave: $out"; return 1; }
  printf '%s' "$out" | tr -d ' ' | grep -qF "\"resource\":\"$base/mcp\"" || { echo "wrong resource in: $out"; return 1; }
  printf '%s' "$out" | tr -d ' ' | grep -qF "\"$(envval IDENTITY_ISSUER)\"" || { echo "wrong authorization_servers in: $out"; return 1; }
}

# M9: /mcp refuses a token for another audience. The audit database gets no new MCP entry for the call.
test_mcp_audience() {
  local token out before after cond
  cond="service = 'helpdesk' AND action = 'helpdesk:ticket:create' AND details->>'channel' = 'mcp'"
  token="$(client_token smoke_helpdesk events "events:catalog:read")" || { echo "$token"; return 1; }
  before="$(audit_count "$cond")"
  out="$(mcp_call "$token" create_ticket '{"subject":"Wrong audience MCP ticket","customerId":"00000000-0000-4000-8000-000000000000"}')"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "401" ] || { echo "a token for the audience events gave: $out"; return 1; }
  sleep 5
  after="$(audit_count "$cond")"
  [ "$before" = "$after" ] || { echo "the audit entries of the MCP channel changed from $before to $after"; return 1; }
}

# The email service and Mailpit. The checks E1 to E16 use the clients smoke_email (role sender),
# smoke_email_admin (role admin), and smoke_helpdesk. The state of one check for a later check
# is in files in $key_dir, because run_check runs each check in a subshell.

email_healthy() {
  [ "$(dc ps --format '{{.Service}} {{.Health}}' | awk '$1 == "email" { print $2 }')" = "healthy" ] &&
    [ "$(dc ps --format '{{.Service}} {{.Health}}' | awk '$1 == "mailpit" { print $2 }')" = "healthy" ]
}

email_ready() {
  svc_get http://email:9090/readyz >/dev/null
}

# E1: the email service and Mailpit are healthy and the readiness endpoint of the email service
# gives 200. It is ready only after it published its event types and its manifest.
test_email_healthy() {
  if ! poll 120 email_healthy; then
    echo "email or mailpit is not healthy in 120 seconds"
    dc logs --tail 30 email mailpit
    return 1
  fi
  poll 120 email_ready || { echo "email /readyz is not 200"; dc logs --tail 30 email; return 1; }
}

# E2: the Valkey user email can run the commands of the send queue on its own keys. It cannot run
# a command on a key of another service, and it cannot run FUNCTION. Only the email user can run
# EVAL. A script of the email user cannot change a key of another service.
test_email_acl() {
  acl_allowed email ZADD email:sendq 1 x || return 1
  acl_allowed email ZRANGEBYSCORE email:sendq 0 1 || return 1
  acl_allowed email EVAL "return 1" 1 email:sendq || return 1
  acl_allowed email EVALSHA 0000000000000000000000000000000000000000 1 email:sendq || return 1
  acl_refused email ZADD helpdesk:x 1 x || return 1
  acl_refused email FUNCTION LIST || return 1
  acl_refused helpdesk EVAL "return 1" 0 || return 1
  # Valkey runs each command of the script with the ACL of the caller. The script gets no access to the key.
  expect_output "No permissions" vk email "$(envval EMAIL_VALKEY_PASSWORD)" EVAL "return redis.call('SET','helpdesk:x','1')" 0 || return 1
  [ "$(vk_admin EXISTS helpdesk:x | tr -d '\r')" = "0" ] || { echo "the script of the email user made the key helpdesk:x"; return 1; }
  expect_registered email 1
}

# A GET request to the Mailpit API through the host port on 127.0.0.1. Mailpit is on the network
# "mail" only, so the container postgres cannot reach it. Argument: the path.
mailpit_get() {
  local mapping
  mapping="$(dc port mailpit 8025 | tr -d '\r' | head -n 1)" || return 1
  curl -fsS --max-time 10 "http://127.0.0.1:${mapping##*:}$1"
}

# The number of messages in Mailpit with the subject. Argument: the subject.
mailpit_count() {
  mailpit_get /api/v1/messages | grep -oF "\"Subject\":\"$1\"" | wc -l | tr -d ' '
}

# The number of messages in Mailpit.
mailpit_total() {
  mailpit_get /api/v1/messages | grep -o '"total":[0-9]*' | head -n 1 | cut -d: -f2
}

# E3: the admin client makes the sender rule and the template.
test_email_rules() {
  local token out status
  token="$(client_token smoke_email_admin email "email:sender:write email:template:write")" ||
    { echo "$token"; return 1; }
  out="$(net_http email 8080 POST /v1/sender-rules "$token" application/json \
    '{"app":"smoke_email","kind":"domain","value":"smoke.example"}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "201" ] || { echo "POST /v1/sender-rules gave: $out"; return 1; }
  out="$(net_http email 8080 POST /v1/templates "$token" application/json \
    '{"key":"smoke_hello","subject":"Smoke {{.Name}}","text":"Hello {{.Name}}","variables":[{"name":"Name","required":true}]}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "201" ] || { echo "POST /v1/templates gave: $out"; return 1; }
}

# E4: the sender sends the template. The message arrives in Mailpit once. A second send with the
# same Idempotency-Key gives the same ID and no second message.
test_email_send() {
  local token out status id id2 name subject end body
  token="$(client_token smoke_email email "email:message:send")" || { echo "$token"; return 1; }
  name="$(openssl rand -hex 6)"
  subject="Smoke $name"
  body="{\"from\":\"noreply@smoke.example\",\"to\":[\"to@smoke.example\"],\"template\":{\"key\":\"smoke_hello\",\"variables\":{\"Name\":\"$name\"}}}"
  out="$(net_http email 8080 POST /v1/messages "$token" application/json "$body" "Idempotency-Key: smoke-$name")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  id="$(printf '%s\n' "$out" | http_body_of | json_string id)"
  if [ "$status" != "202" ] || [ -z "$id" ]; then
    echo "POST /v1/messages gave: $out"
    return 1
  fi
  printf '%s\n' "$id" >"$key_dir/email-message-id"
  printf '%s\n' "$name" >"$key_dir/email-message-name"
  end=$((SECONDS + 90))
  until [ "$(mailpit_count "$subject")" = "1" ]; do
    if [ "$SECONDS" -ge "$end" ]; then
      echo "Mailpit has no message with the subject $subject in 90 seconds"
      dc logs --tail 20 email
      return 1
    fi
    sleep 3
  done
  out="$(net_http email 8080 POST /v1/messages "$token" application/json "$body" "Idempotency-Key: smoke-$name")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  id2="$(printf '%s\n' "$out" | http_body_of | json_string id)"
  if [ "$status" != "202" ] || [ "$id2" != "$id" ]; then
    echo "the second send gave: $out"
    return 1
  fi
  sleep 10
  [ "$(mailpit_count "$subject")" = "1" ] || { echo "Mailpit has $(mailpit_count "$subject") messages with the subject, not 1"; return 1; }
}

# E5: the sender reads the message. The status is sent.
test_email_status() {
  local token out id
  id="$(cat "$key_dir/email-message-id" 2>/dev/null)"
  [ -n "$id" ] || { echo "E4 made no message"; return 1; }
  token="$(client_token smoke_email email "email:message:read")" || { echo "$token"; return 1; }
  out="$(net_http email 8080 GET "/v1/messages/$id" "$token" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "GET /v1/messages/$id gave: $out"; return 1; }
  [ "$(printf '%s\n' "$out" | http_body_of | json_string status)" = "sent" ] || { echo "the status is not sent: $out"; return 1; }
}

# E6: the audit database has the send entry of smoke_email. The details have no address.
test_email_audit() {
  local id cond
  id="$(cat "$key_dir/email-message-id" 2>/dev/null)"
  [ -n "$id" ] || { echo "E4 made no message"; return 1; }
  cond="service = 'email' AND action = 'email:message:send' AND result = 'success' AND actor = 'smoke_email'"
  wait_audit_rows 90 "$cond" || { dc logs --tail 20 email; return 1; }
  [ "$(audit_count "$cond AND details::text LIKE '%smoke.example%'")" = "0" ] ||
    { echo "an audit entry of email:message:send has an address"; return 1; }
}

email_event_in_stream() {
  # One entry is one line with the type and the subject, so both must be on the same line.
  vk_admin XRANGE events.stream:email - + 2>&1 | tr -d '\r' |
    grep -F "\"type\": \"email.message.sent\"" | grep -qF "\"subject\": \"messages/$email_message_id\""
}

# E7: the event catalog has the 7 types of the email service. The event stream of the email service
# has the sent event of the message of E4.
test_email_events() {
  local token out type
  token="$(client_token smoke_helpdesk events "events:catalog:read")" || { echo "$token"; return 1; }
  out="$(net_http events 8080 GET "/v1/event-types?app=email&pageSize=10" "$token" application/json)"
  for type in email.message.sent email.message.failed email.message.suppressed \
    email.message.delivered email.message.bounced email.message.complained email.inbound.received; do
    if ! printf '%s' "$out" | grep -qF "\"$type\""; then
      echo "the event catalog has no type $type: $out"
      return 1
    fi
  done
  email_message_id="$(cat "$key_dir/email-message-id" 2>/dev/null)"
  [ -n "$email_message_id" ] || { echo "E4 made no message"; return 1; }
  if ! poll 90 email_event_in_stream; then
    echo "no event of the type email.message.sent with the subject messages/$email_message_id in events.stream:email"
    vk_admin XRANGE events.stream:email - + 2>&1 | tr -d '\r' | tail -n 12
    return 1
  fi
}

# E8: a send with a sender address that no sender rule allows gives 422 sender_not_allowed.
test_email_sender_not_allowed() {
  local token out
  token="$(client_token smoke_email email "email:message:send")" || { echo "$token"; return 1; }
  out="$(net_http email 8080 POST /v1/messages "$token" application/json \
    '{"from":"a@other.example","to":["to@smoke.example"],"content":{"subject":"Not allowed","text":"x"}}')"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "422" ] || { echo "the send gave: $out"; return 1; }
  printf '%s' "$out" | grep -qF 'sender_not_allowed' || { echo "no sender_not_allowed in: $out"; return 1; }
}

# E9: a token with the scope email:template:read only cannot create a template. The refusal is in
# the audit database with the result denied.
test_email_denied() {
  local token out
  token="$(client_token smoke_email email "email:template:read")" || { echo "$token"; return 1; }
  out="$(net_http email 8080 POST /v1/templates "$token" application/json \
    '{"key":"smoke_denied","subject":"Denied","text":"x"}')"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "403" ] || { echo "POST /v1/templates with a read scope gave: $out"; return 1; }
  wait_audit_rows 90 "service = 'email' AND result = 'denied' AND actor = 'smoke_email'"
}

# E10: the email service refuses a token for another audience. No message goes to Mailpit and the
# audit database gets no new send entry.
test_email_audience() {
  local token out before after mail_before mail_after cond
  cond="service = 'email' AND action = 'email:message:send'"
  token="$(client_token smoke_helpdesk events "events:catalog:read")" || { echo "$token"; return 1; }
  before="$(audit_count "$cond")"
  mail_before="$(mailpit_total)"
  out="$(net_http email 8080 POST /v1/messages "$token" application/json \
    '{"from":"noreply@smoke.example","to":["to@smoke.example"],"content":{"subject":"Wrong audience","text":"x"}}')"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "401" ] || { echo "a token for the audience events gave: $out"; return 1; }
  sleep 10
  after="$(audit_count "$cond")"
  mail_after="$(mailpit_total)"
  [ "$before" = "$after" ] || { echo "the send entries of the audit database changed from $before to $after"; return 1; }
  [ "$mail_before" = "$mail_after" ] || { echo "Mailpit messages changed from $mail_before to $mail_after"; return 1; }
}

email_run_secret_put() {
  printf '%s' "$1" | email_dc_run --rm -T email secrets put --timeout 60s smtp/password
}

# E11: the command "secrets put" stores the SMTP password. The database has no plain value. The
# audit database has the entry. The email service is healthy after a restart.
test_email_secret() {
  local value rows
  value="smoke-smtp-$(openssl rand -hex 12)"
  printf '%s\n' "$value" >"$key_dir/email-smtp-secret"
  email_run_secret_put "$value" || { echo "secrets put failed"; return 1; }
  rows="$(pg email "$(envval EMAIL_DB_PASSWORD)" email -c "SELECT t::text FROM platform_secrets t")" || return 1
  [ -n "$rows" ] || { echo "platform_secrets has no row"; return 1; }
  if printf '%s' "$rows" | grep -qF -- "$value"; then
    echo "platform_secrets has the plain value"
    return 1
  fi
  wait_audit_rows 90 "service = 'email' AND action = 'email:secret:put'" || return 1
  dc restart email >/dev/null || return 1
  poll 120 email_healthy || { echo "email is not healthy after the restart"; dc logs --tail 30 email; return 1; }
  poll 120 email_ready || { echo "email /readyz is not 200 after the restart"; return 1; }
}

# E12: the base install publishes no email port. The override file compose.ses.yaml publishes the
# port on 127.0.0.1 by default. The Mailpit port is on 127.0.0.1. Mailpit is on the network "mail"
# only, so the container postgres on the network "services" cannot reach it.
test_email_ports() {
  local mapping cid
  # Read the bindings from the container. The output of `dc port` for a port that is not
  # published changes between Docker Compose versions (for example "invalid IP:0").
  cid="$(dc ps -q email | tr -d '\r' | head -n 1)"
  if [ -z "$cid" ]; then
    echo "the email container does not exist"
    return 1
  fi
  mapping="$(docker inspect -f '{{range $p, $b := .NetworkSettings.Ports}}{{range $b}}{{$p}}={{.HostIp}}:{{.HostPort}} {{end}}{{end}}' "$cid" | tr -d '\r')"
  if [ -n "${mapping// /}" ]; then
    echo "the base install publishes the email port: $mapping"
    return 1
  fi
  if ! dc -f compose.yaml -f compose.ses.yaml config 2>/dev/null | tr -d '\r' | awk '
    /^  email:/ { in_email = 1; next }
    /^  [a-z]/ { in_email = 0 }
    in_email && /host_ip: 127\.0\.0\.1/ { found = 1 }
    END { exit !found }'; then
    echo "compose.ses.yaml does not publish the email port on 127.0.0.1"
    return 1
  fi
  mapping="$(dc port mailpit 8025 | tr -d '\r' | head -n 1)"
  case "$mapping" in
    127.0.0.1:*) ;;
    *) echo "the Mailpit port mapping is: $mapping"; return 1 ;;
  esac
  if dc exec -T postgres sh -c 'nc -z -w 3 mailpit 8025' >/dev/null 2>&1; then
    echo "a container on the network services reaches mailpit:8025"
    return 1
  fi
}

# E14: with EMAIL_PROVIDER=smtp, the notification endpoint gives 403 notification_refused for the
# provider ses and for the provider smtp. The request has no token. The problem does not say which
# check failed, so it gives the same answer as a request with a bad signature.
test_email_notification_endpoint() {
  local provider out
  for provider in ses smtp; do
    out="$(net_http email 8080 POST "/v1/provider-notifications/$provider" "" text/plain '{}')"
    [ "$(printf '%s\n' "$out" | http_status_of)" = "403" ] || { echo "the provider $provider gave: $out"; return 1; }
    printf '%s' "$out" | grep -qF 'notification_refused' || { echo "no notification_refused for $provider in: $out"; return 1; }
  done
}

# E15: the read API of inbound messages refuses the token of smoke_email (role sender). The role sender
# has no email:inbound:read, so the token has only the scope email:message:read and the call gives 403.
test_email_inbound_refused() {
  local token out
  # The token request for the scope email:inbound:read must fail, because the role sender lacks it.
  if out="$(client_token smoke_email email "email:inbound:read")"; then
    echo "identity gave a token with email:inbound:read to smoke_email"
    return 1
  fi
  printf '%s' "$out" | grep -qF 'invalid_scope' || { echo "the scope request gave no invalid_scope: $out"; return 1; }
  token="$(client_token smoke_email email "email:message:read")" || { echo "$token"; return 1; }
  out="$(net_http email 8080 GET "/v1/inbound-messages" "$token" application/json)"
  [ "$(printf '%s
' "$out" | http_status_of)" = "403" ] || { echo "GET /v1/inbound-messages with a sender token gave: $out"; return 1; }
}

# E16: the read API of inbound messages gives 401 for a request with no token.
test_email_inbound_no_token() {
  local out
  out="$(net_http email 8080 GET "/v1/inbound-messages" "" application/json)"
  [ "$(printf '%s
' "$out" | http_status_of)" = "401" ] || { echo "GET /v1/inbound-messages with no token gave: $out"; return 1; }
}

# E13: the log of the email service has no address, no subject, no key, no token, and no password.
test_email_no_secret_in_logs() {
  local logs key_body name want
  check_password_encoding EMAIL || return 1
  logs="$(dc logs email 2>&1)" || return 1
  key_body="$(sed -n 2p "$key_dir/email-client-key.pem")"
  for name in EMAIL_DB_PASSWORD EMAIL_DB_PASSWORD_URLENCODED EMAIL_VALKEY_PASSWORD; do
    if printf '%s' "$logs" | grep -qF -- "$(envval "$name")"; then
      echo "the email log has the value of $name"
      return 1
    fi
  done
  if printf '%s' "$logs" | grep -qF -e 'PRIVATE KEY' -e "$key_body" -e 'eyJ'; then
    echo "the email log has a private key or a token"
    return 1
  fi
  if printf '%s' "$logs" | grep -qF -- "$(cat "$key_dir/email-master-key")"; then
    echo "the email log has the master key"
    return 1
  fi
  for want in "$(cat "$key_dir/email-smtp-secret" 2>/dev/null)" "smoke.example" \
    "Smoke $(cat "$key_dir/email-message-name" 2>/dev/null)"; do
    [ -n "${want#Smoke }" ] || continue
    if printf '%s' "$logs" | grep -qF -- "$want"; then
      echo "the email log has a secret, an address, or a subject"
      return 1
    fi
  done
}

# Webhook checks of the events service (plan 018, test IDs 018-I1 to 018-I7). The receiver is the
# container webhook-receiver on the internal network webhooks. The checks never print the response
# of a create, because it has the signing secret. The checks need jq on the host.
require_jq() {
  command -v jq >/dev/null 2>&1 || { echo "jq is not installed on the host"; return 1; }
}

# A token of the client smoke_webhooks with the scopes that the checks use.
webhook_token() {
  client_token smoke_webhooks events \
    "events:webhook_endpoint:write events:webhook_endpoint:read events:webhook_delivery:read events:catalog:read"
}

# The requests of the receiver that have a signature header, as JSON lines.
receiver_requests() {
  dc logs --no-log-prefix webhook-receiver 2>&1 | tr -d '\r' | grep '^{' |
    jq -c 'select(.headers["webhook-signature"] != null)' 2>/dev/null
}

# 018-I1: the events service is healthy with the master key. The catalog has the 6 event types of the app events.
test_webhook_events_catalog() {
  local token out type
  require_jq || return 1
  events_healthy || { echo "events is not healthy"; dc logs --tail 20 events; return 1; }
  token="$(webhook_token)" || { echo "$token"; return 1; }
  out="$(net_http events 8080 GET "/v1/event-types?app=events&pageSize=50" "$token" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] || { echo "GET /v1/event-types gave status $(printf '%s\n' "$out" | http_status_of)"; return 1; }
  for type in events.webhook_endpoint.created events.webhook_endpoint.updated events.webhook_endpoint.deleted \
    events.webhook_endpoint.enabled events.webhook_endpoint.disabled events.webhook_endpoint.secret_rotated; do
    if ! printf '%s' "$out" | grep -qF "\"$type\""; then
      echo "the event catalog has no type $type"
      return 1
    fi
  done
}

# 018-I2: smoke_webhooks creates an endpoint and updates its description. The receiver gets one signed
# request. The script checks the HMAC of the request with the secret of the create response.
test_webhook_delivery() {
  local token out status id secret line wid wts wsig key_hex expected end
  require_jq || return 1
  token="$(webhook_token)" || { echo "$token"; return 1; }
  out="$(net_http events 8080 POST /v1/webhook-endpoints "$token" application/json \
    '{"url":"http://webhook-receiver:8080/hook","description":"smoke","eventTypes":["events.webhook_endpoint.updated"]}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "201" ] || { echo "the create gave status $status"; return 1; }
  id="$(printf '%s\n' "$out" | http_body_of | jq -r .id)"
  secret="$(printf '%s\n' "$out" | http_body_of | jq -r .secret)"
  case "$secret" in whsec_*) ;; *) echo "the create response has no secret"; return 1 ;; esac
  { [ -n "$id" ] && [ "$id" != "null" ]; } || { echo "the create response has no id"; return 1; }
  printf '%s\n' "$id" >"$key_dir/webhook-endpoint-id"
  out="$(net_http events 8080 PATCH "/v1/webhook-endpoints/$id" "$token" application/json '{"description":"smoke updated"}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "200" ] || { echo "the update gave status $status"; return 1; }
  end=$((SECONDS + 90))
  line=""
  while [ -z "$line" ]; do
    line="$(receiver_requests | head -n 1)"
    [ -n "$line" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "no webhook delivery in 90 seconds"
      dc logs --tail 20 events
      return 1
    fi
    sleep 3
  done
  wid="$(printf '%s' "$line" | jq -r '.headers["webhook-id"]')"
  wts="$(printf '%s' "$line" | jq -r '.headers["webhook-timestamp"]')"
  wsig="$(printf '%s' "$line" | jq -r '.headers["webhook-signature"]')"
  { [ -n "$wid" ] && [ "$wid" != "null" ] && [ -n "$wts" ] && [ "$wts" != "null" ]; } ||
    { echo "the request has no webhook-id or no webhook-timestamp"; return 1; }
  # The key is the 32 bytes after the prefix whsec_. The signed text is id.timestamp.body, with the body bytes as sent.
  key_hex="$(printf '%s' "${secret#whsec_}" | openssl base64 -d -A | od -An -tx1 | tr -d ' \n')"
  expected="$({ printf '%s.%s.' "$wid" "$wts"; printf '%s' "$line" | jq -j .body; } |
    openssl dgst -sha256 -mac HMAC -macopt "hexkey:$key_hex" -binary | openssl base64 -A)"
  if ! printf '%s\n' "$wsig" | tr ' ' '\n' | grep -qxF "v1,$expected"; then
    echo "the signature of the request does not match the HMAC of the secret"
    return 1
  fi
}

# 018-I3: the delivery log of the endpoint has one delivery with the status succeeded.
test_webhook_delivery_log() {
  local token id out count end
  require_jq || return 1
  id="$(cat "$key_dir/webhook-endpoint-id" 2>/dev/null)"
  [ -n "$id" ] || { echo "018-I2 made no endpoint"; return 1; }
  token="$(webhook_token)" || { echo "$token"; return 1; }
  end=$((SECONDS + 60))
  while :; do
    out="$(net_http events 8080 GET "/v1/webhook-endpoints/$id/deliveries" "$token" application/json)"
    count="$(printf '%s\n' "$out" | http_body_of | jq '[.items[]? | select(.status == "succeeded")] | length' 2>/dev/null)"
    [ "$count" = "1" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "the delivery log has $count deliveries with the status succeeded, not 1"
      return 1
    fi
    sleep 3
  done
  [ "$(printf '%s\n' "$out" | http_body_of | jq '.items | length')" = "1" ] ||
    { echo "the delivery log has more than one delivery"; return 1; }
}

# 018-I4: the logs have no signing secret and no master key.
test_webhook_no_secret_in_logs() {
  local logs key
  logs="$(dc logs events webhook-receiver 2>&1)" || return 1
  if printf '%s' "$logs" | grep -qF 'whsec_'; then
    echo "a log has a signing secret"
    return 1
  fi
  key="$(tr -d '\r\n' < "$key_dir/events-master-key")"
  if printf '%s' "$logs" | grep -qF -- "$key"; then
    echo "the events log has the master key"
    return 1
  fi
}

# 018-I5: the create of 018-I2 is in the audit database with the result success and the actor smoke_webhooks.
test_webhook_audit() {
  wait_audit_rows 90 \
    "service = 'events' AND action = 'events:webhook_endpoint:create' AND result = 'success' AND actor = 'smoke_webhooks'" ||
    { dc logs --tail 20 events; return 1; }
}

# The number of endpoints in the list. Argument: the token.
webhook_endpoint_count() {
  net_http events 8080 GET /v1/webhook-endpoints "$1" application/json | http_body_of | jq '.items | length'
}

# 018-I6: a token with a read scope only cannot create an endpoint. The answer is 403, no endpoint is made,
# and the audit database has a denied entry.
test_webhook_denied() {
  local token wtoken out status
  require_jq || return 1
  token="$(client_token smoke_helpdesk events "events:catalog:read")" || { echo "$token"; return 1; }
  out="$(net_http events 8080 POST /v1/webhook-endpoints "$token" application/json \
    '{"url":"http://webhook-receiver:8080/denied","eventTypes":["events.webhook_endpoint.updated"]}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "403" ] || { echo "the create with a read scope gave status $status"; return 1; }
  wtoken="$(webhook_token)" || { echo "$wtoken"; return 1; }
  [ "$(webhook_endpoint_count "$wtoken")" = "1" ] || { echo "the refused create made an endpoint"; return 1; }
  wait_audit_rows 90 \
    "service = 'events' AND action = 'events:webhook_endpoint:create' AND result = 'denied' AND actor = 'smoke_helpdesk'" ||
    { dc logs --tail 20 events; return 1; }
}

# 018-I7: a URL with a metadata address is refused, also when the smoke install allows private targets and HTTP.
test_webhook_metadata_refused() {
  local token out status
  require_jq || return 1
  token="$(webhook_token)" || { echo "$token"; return 1; }
  out="$(net_http events 8080 POST /v1/webhook-endpoints "$token" application/json \
    '{"url":"http://169.254.169.254/latest/meta-data/","eventTypes":["events.webhook_endpoint.updated"]}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "422" ] || { echo "the create with a metadata address gave status $status"; return 1; }
  printf '%s' "$out" | grep -qF 'webhook_url_refused' || { echo "the answer has no webhook_url_refused"; return 1; }
  [ "$(webhook_endpoint_count "$token")" = "1" ] || { echo "the refused create made an endpoint"; return 1; }
}

# Checks of plan 019 (test IDs 019-S2 to 019-S6): the revocation of a personal API token and the
# Valkey ACL of the event streams. The smoke install has no user login, so the checks write the
# user and the token in the identity database. The token value never goes to a log or to an
# argument of a command. The checks print the HTTP status and never the token.

# Make one token. Arguments: file name prefix, user e-mail, role app, role, token scope. The function
# writes the token value to $key_dir/<prefix>-token (mode 0600) and the token ID to
# $key_dir/<prefix>-token-id. The scope must be a permission of the role.
api_token_make() {
  local prefix="$1" email="$2" app="$3" role="$4" scope="$5" secret value hash uid tid hex
  secret="$(openssl rand 32 | base64 | tr '+/' '-_' | tr -d '=\r\n')"
  [ "${#secret}" = "43" ] || { echo "the token secret has the wrong length"; return 1; }
  value="cpat_$secret"
  hash="$(printf '%s' "$value" | sha256sum | cut -d' ' -f1)"
  hex="$(openssl rand -hex 32 | tr -d '\r\n')"
  uid="${hex:0:8}-${hex:8:4}-4${hex:13:3}-8${hex:17:3}-${hex:20:12}"
  tid="${hex:32:8}-${hex:40:4}-4${hex:45:3}-8${hex:49:3}-${hex:52:12}"
  pg identity "$(envval IDENTITY_DB_PASSWORD)" identity -c "
    INSERT INTO users (id, email, name, status, created_at, updated_at)
      VALUES ('$uid', '$email', 'Smoke $prefix', 'active', now(), now());
    INSERT INTO user_roles (user_id, app, role, source) VALUES ('$uid', '$app', '$role', 'api');
    INSERT INTO api_tokens (id, token_hash, user_id, name, scope, created_at, expires_at)
      VALUES ('$tid', '$hash', '$uid', 'smoke', '$scope', now(), now() + interval '1 day');" >/dev/null ||
    { echo "the insert of the user and the token failed"; return 1; }
  (umask 077 && printf '%s' "$value" >"$key_dir/$prefix-token") || return 1
  printf '%s' "$tid" >"$key_dir/$prefix-token-id"
}

# The status of a GET request with the token in the file. Arguments: host, path, token file.
# One request takes about 2 seconds (the wait of net_http).
api_token_status() {
  local token
  token="$(cat "$3")"
  net_http "$1" 8080 GET "$2" "$token" application/json | http_status_of
}

# Read with the token until the status is 200, for at most 5 tries. A slow first check at identity
# can give 503, because net_http closes the connection after 2 seconds. Arguments: host, path, token file.
api_token_read_ok() {
  local status
  for _ in 1 2 3 4 5; do
    status="$(api_token_status "$1" "$2" "$3")"
    [ "$status" = "200" ] && return 0
  done
  echo "the read gave status $status after 5 tries"
  return 1
}

# Revoke a token with the client smoke_identity_admin. Argument: the token ID.
api_token_revoke() {
  local admin out
  admin="$(client_token smoke_identity_admin identity "identity:api_token:revoke")" || { echo "$admin"; return 1; }
  out="$(net_http identity 8080 DELETE "/v1/api-tokens/$1" "$admin" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "204" ] ||
    { echo "DELETE /v1/api-tokens gave status $(printf '%s\n' "$out" | http_status_of)"; return 1; }
}

# The entry identity.api_token.revoked with the token ID and the reason admin is in the stream.
api_token_revoked_in_stream() {
  vk_admin XRANGE events.stream:identity - + 2>&1 | tr -d '\r' |
    grep -F '"type": "identity.api_token.revoked"' | grep -E "\"tokenId\": *\"$1\"" | grep -qE '"reason": *"admin"'
}

# The steps of 019-S3 and 019-S4. Arguments: service host, path, token prefix. The cache time of
# the service is 30 s (the image default). The 401 must come in 5 s after the revoke and in less than
# 15 s after the first read. Thus the end of the cache time cannot cause the 401. The check takes the
# time at the start of the request that gets the 401. A request has a wait of 2 s in net_http, and
# a status 503 (slow check at identity) is tried again.
api_token_revocation() {
  local host="$1" path="$2" prefix="$3" tid status t0 t_rev t_start
  tid="$(cat "$key_dir/$prefix-token-id")"
  api_token_read_ok "$host" "$path" "$key_dir/$prefix-token" || { dc logs --tail 15 "$host"; return 1; }
  t0="$(date +%s%3N)"
  status="$(api_token_status "$host" "$path" "$key_dir/$prefix-token")"
  [ "$status" = "200" ] || { echo "the second read gave status $status"; return 1; }
  api_token_revoke "$tid" || return 1
  t_rev="$(date +%s%3N)"
  while :; do
    t_start="$(date +%s%3N)"
    status="$(api_token_status "$host" "$path" "$key_dir/$prefix-token")"
    [ "$status" = "401" ] && break
    if [ $((t_start - t0)) -ge 15000 ] || { [ "$status" != "200" ] && [ "$status" != "503" ]; }; then
      echo "no 401 after the revoke. The last status is $status after $((t_start - t_rev)) ms"
      return 1
    fi
  done
  if [ $((t_start - t_rev)) -gt 5000 ] || [ $((t_start - t0)) -ge 15000 ]; then
    echo "the request with the 401 started $((t_start - t_rev)) ms after the revoke and $((t_start - t0)) ms after the first read"
    return 1
  fi
  poll 30 api_token_revoked_in_stream "$tid" ||
    { echo "events.stream:identity has no entry identity.api_token.revoked with the reason admin"; return 1; }
}

# 019-S2: the event catalog has the type identity.api_token.revoked. Identity registers its event
# types in the background with a retry wait of up to 1 minute, so the check reads again until 120 s.
api_token_catalog_has_type() {
  local token out
  token="$(client_token smoke_helpdesk events "events:catalog:read")" || return 1
  out="$(net_http events 8080 GET "/v1/event-types?app=identity&pageSize=50" "$token" application/json)"
  [ "$(printf '%s\n' "$out" | http_status_of)" = "200" ] &&
    printf '%s' "$out" | grep -qF '"identity.api_token.revoked"'
}
test_api_token_event_type() {
  if ! poll 120 api_token_catalog_has_type; then
    echo "the event catalog has no type identity.api_token.revoked in 120 seconds"
    dc logs --tail 40 identity | grep 'identity.event_types'
    return 1
  fi
}

# 019-S3: the helpdesk refuses a revoked API token within seconds.
test_api_token_helpdesk() {
  api_token_make helpdesk-api smoke-helpdesk-api@example.test helpdesk support_agent "helpdesk:ticket:read" || return 1
  api_token_revocation helpdesk "/v1/tickets?pageSize=1" helpdesk-api
}

# 019-S4: the email service refuses a revoked API token within seconds.
test_api_token_email() {
  api_token_make email-api smoke-email-api@example.test email viewer "email:template:read" || return 1
  api_token_revocation email "/v1/templates" email-api
}

# 019-S5: the Valkey users helpdesk and email read the stream of identity for the revocation
# listener. They cannot write or trim it. A listener that gets NOPERM logs only a warning and
# stays ready, so only this check shows the access.
test_api_token_listener_acl() {
  local user
  for user in helpdesk email; do
    acl_allowed "$user" XRANGE events.stream:identity - + || return 1
    acl_allowed "$user" XINFO STREAM events.stream:identity || return 1
    acl_refused "$user" XADD events.stream:identity '*' k v || return 1
    acl_refused "$user" XTRIM events.stream:identity MAXLEN 0 || return 1
    acl_refused "$user" DEL events.stream:identity || return 1
  done
}

# The numbers after "consumers" and "pending" in the output of XINFO GROUPS for one group.
# Arguments: stream, group. The output is "<consumers> <pending>".
group_state() {
  vk_admin XINFO GROUPS "$1" 2>&1 | tr -d '\r' | awk -v g="$2" '
    $0 == "name" { getline; in_group = ($0 == g) }
    in_group && $0 == "consumers" { getline; c = $0 }
    in_group && $0 == "pending" { getline; p = $0 }
    END { print c " " p }'
}

# 019-S6: the exploit of R8. With a shared selector, the email user could take and acknowledge the
# entries of the group of another service. Now the email user has only a reader selector on
# events.stream:identity. The admin makes the group helpdesk and one entry. The commands of the
# email user give NOPERM and the group does not change.
test_api_token_group_isolation() {
  local pw id state result=0 stream=events.stream:identity
  pw="$(envval EMAIL_VALKEY_PASSWORD)"
  vk_admin XGROUP DESTROY "$stream" helpdesk >/dev/null 2>&1
  id="$(vk_admin XADD "$stream" '*' smoke group-isolation | tr -d '\r')"
  case "$id" in
    [0-9]*-[0-9]*) ;;
    *)
      echo "XADD on $stream gave no entry ID: $id"
      return 1
      ;;
  esac
  expect_exact OK vk_admin XGROUP CREATE "$stream" helpdesk 0 || return 1
  expect_output NOPERM vk email "$pw" XREADGROUP GROUP helpdesk evil COUNT 10 STREAMS "$stream" '>' || result=1
  expect_output NOPERM vk email "$pw" XACK "$stream" helpdesk "$id" || result=1
  expect_output NOPERM vk email "$pw" XGROUP CREATE "$stream" evil_group 0 || result=1
  expect_output NOPERM vk email "$pw" XGROUP DELCONSUMER "$stream" helpdesk evil || result=1
  expect_output NOPERM vk email "$pw" XAUTOCLAIM "$stream" helpdesk evil 0 0 || result=1
  expect_output NOPERM vk email "$pw" XPENDING "$stream" helpdesk || result=1
  expect_output NOPERM vk email "$pw" XINFO CONSUMERS "$stream" helpdesk || result=1
  state="$(group_state "$stream" helpdesk)"
  vk_admin XGROUP DESTROY "$stream" helpdesk >/dev/null 2>&1
  vk_admin XGROUP DESTROY "$stream" evil_group >/dev/null 2>&1
  if [ "$state" != "0 0" ]; then
    echo "the group helpdesk has consumers and pending entries (consumers pending): $state"
    result=1
  fi
  return "$result"
}

# 021: the pager service and the Grafana contact point.
# The token of the intake is in $key_dir/pager-grafana-token. The host makes it as docs/pager.md says, section "Intake token of Grafana".

pager_healthy() {
  [ "$(dc ps --format '{{.Service}} {{.Health}}' | awk '$1 == "pager" { print $2 }')" = "healthy" ]
}

pager_ready() {
  svc_get http://pager:9090/readyz >/dev/null
}

# 021-S1: the pager is healthy and its readiness endpoint gives 200. The import container exited with 0.
test_pager_healthy() {
  local state code
  if ! poll 120 pager_healthy; then
    echo "pager is not healthy in 120 seconds"
    dc logs --tail 30 pager pager-import-grafana-source
    return 1
  fi
  poll 120 pager_ready || { echo "pager /readyz is not 200"; dc logs --tail 30 pager; return 1; }
  state="$(dc ps -a --format '{{.Service}} {{.State}} {{.ExitCode}}' | awk '$1 == "pager-import-grafana-source" { print $2 }')"
  code="$(dc ps -a --format '{{.Service}} {{.State}} {{.ExitCode}}' | awk '$1 == "pager-import-grafana-source" { print $NF }')"
  if [ "$state" != "exited" ] || [ "$code" != "0" ]; then
    echo "pager-import-grafana-source did not exit with code 0: $state $code"
    dc logs --tail 30 pager-import-grafana-source
    return 1
  fi
}

# 021-S2: the Valkey user pager consumes the events stream, reads the identity stream, and writes its
# own stream. It cannot write the stream of another service, and it cannot run EVAL.
test_pager_acl() {
  acl_allowed pager XREADGROUP GROUP pager_check c1 COUNT 1 STREAMS events.stream:events '>' || return 1
  acl_allowed pager XRANGE events.stream:identity - + || return 1
  acl_allowed pager XADD events.stream:pager '*' k v || return 1
  acl_refused pager XADD events.stream:email '*' k v || return 1
  acl_refused pager EVAL "return 1" 0 || return 1
  expect_registered pager 1
}

# 021-S3: the contact point pager exists in Grafana. It has the URL of the pager intake.
test_pager_contact_point() {
  local out
  out="$(gcurl -fsS -u "admin:$(envval GRAFANA_ADMIN_PASSWORD)" http://localhost:3000/api/v1/provisioning/contact-points 2>&1)" ||
    { echo "contact point request failed: $out"; return 1; }
  if ! printf '%s' "$out" | grep -qF 'http://pager:8080/v1/intake/grafana' || ! printf '%s' "$out" | grep -qF '"name":"pager"'; then
    echo "the contact point pager is not in the list: $out"
    return 1
  fi
  # The token is not in the API output. Grafana shows a redacted value for the credentials.
  if printf '%s' "$out" | grep -qF -- "$(cat "$key_dir/pager-grafana-token")"; then
    echo "the contact point list has the intake token"
    return 1
  fi
}

# The ID of the alert with a summary, from the alert list of the pager. Arguments: token, summary.
pager_alert_id() {
  net_http pager 8080 GET "/v1/alerts?originKind=grafana&pageSize=200" "$1" application/json |
    http_body_of | jq -r --arg s "$2" '.items[] | select(.summary == $s) | .id' 2>/dev/null | head -n 1
}

# 021-S4: Grafana sends an alert to the pager. The test sends a test notification of a new webhook
# receiver to the intake of the pager with the token of Grafana. Grafana 13 removed the old endpoints.
test_pager_grafana_alert() {
  local token summary end id gtoken test_body reply
  summary="Smoke alert $(openssl rand -hex 6)"
  token="$(client_token smoke_pager_responder pager "pager:alert:read pager:alert:manage")" || { echo "$token"; return 1; }
  # Grafana 13 removed the Alertmanager alert post and the old receiver test endpoints for this use.
  # The test notification of a new receiver ("-" in the path) sends one alert to the intake of the
  # pager with the token of Grafana, as the UI button "Test" does.
  gtoken="$(cat "$key_dir/pager-grafana-token")"
  test_body="{\"integration\":{\"type\":\"webhook\",\"version\":\"v1\",\"settings\":{\"url\":\"http://pager:8080/v1/intake/grafana\",\"httpMethod\":\"POST\",\"authorization_scheme\":\"Bearer\",\"authorization_credentials\":\"$gtoken\",\"maxAlerts\":\"100\"}},\"alert\":{\"labels\":{\"alertname\":\"SmokePager021\",\"severity\":\"warning\"},\"annotations\":{\"summary\":\"$summary\"}}}"
  reply="$(gcurl -sS -w ' HTTP %{http_code}' -u "admin:$(envval GRAFANA_ADMIN_PASSWORD)" -X POST -H 'Content-Type: application/json' -d "$test_body"     http://localhost:3000/apis/notifications.alerting.grafana.app/v1beta1/namespaces/default/receivers/-/test 2>&1)"
  case "$reply" in
    *'"status":"success"'*) ;;
    *)
      echo "the test notification of Grafana failed: ${reply//$gtoken/***}"
      dc logs --tail 20 grafana pager
      return 1
      ;;
  esac
  end=$((SECONDS + 150))
  while :; do
    id="$(pager_alert_id "$token" "$summary")"
    [ -n "$id" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "no alert with the summary in the pager in 150 seconds"
      dc logs --tail 30 pager grafana
      return 1
    fi
    sleep 5
  done
  printf '%s' "$id" > "$key_dir/pager-alert-id"
}

# 021-S5: a service client triggers a dedupKey 2 times, then resolves it.
test_pager_service_intake() {
  local token key body out status
  token="$(client_token smoke_pager_reporter pager "pager:alert:create")" || { echo "$token"; return 1; }
  key="smoke-$(openssl rand -hex 6)"
  body="{\"action\":\"trigger\",\"dedupKey\":\"$key\",\"severity\":\"info\",\"summary\":\"Smoke trigger\"}"
  out="$(net_http pager 8080 POST /v1/alerts "$token" application/json "$body")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  if [ "$status" != "201" ] || ! printf '%s' "$out" | grep -qF '"created"'; then
    echo "the first trigger gave: $out"
    return 1
  fi
  out="$(net_http pager 8080 POST /v1/alerts "$token" application/json "$body")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  if [ "$status" != "200" ] || ! printf '%s' "$out" | grep -qF '"grouped"'; then
    echo "the second trigger gave: $out"
    return 1
  fi
  out="$(net_http pager 8080 POST /v1/alerts "$token" application/json "{\"action\":\"resolve\",\"dedupKey\":\"$key\"}")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  if [ "$status" != "200" ] || ! printf '%s' "$out" | grep -qF '"resolved"'; then
    echo "the resolve gave: $out"
    return 1
  fi
}

# 021-S6: a responder acknowledges and resolves the alert of 021-S4. The audit database has 2 entries.
test_pager_responder() {
  local token id out status
  id="$(cat "$key_dir/pager-alert-id" 2>/dev/null)"
  [ -n "$id" ] || { echo "no alert ID from 021-S4"; return 1; }
  token="$(client_token smoke_pager_responder pager "pager:alert:read pager:alert:manage")" || { echo "$token"; return 1; }
  out="$(net_http pager 8080 POST "/v1/alerts/$id/acknowledge" "$token" application/json "")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  if [ "$status" != "200" ] || ! printf '%s' "$out" | grep -qF '"acknowledged"'; then
    echo "acknowledge gave: $out"
    return 1
  fi
  out="$(net_http pager 8080 POST "/v1/alerts/$id/resolve" "$token" application/json "")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  if [ "$status" != "200" ] || ! printf '%s' "$out" | grep -qF '"resolved"'; then
    echo "resolve gave: $out"
    return 1
  fi
  wait_audit_rows 90 "service = 'pager' AND action = 'pager:alert:acknowledge' AND result = 'success' AND actor = 'smoke_pager_responder' AND target_id = '$id'" ||
    { dc logs --tail 20 pager; return 1; }
  wait_audit_rows 90 "service = 'pager' AND action = 'pager:alert:resolve' AND result = 'success' AND actor = 'smoke_pager_responder' AND target_id = '$id'" ||
    { dc logs --tail 20 pager; return 1; }
}

# 021-S7: the event catalog has the 3 event types of the pager.
test_pager_event_types() {
  local token out type
  token="$(client_token smoke_pager_responder events "events:catalog:read")" || { echo "$token"; return 1; }
  out="$(net_http events 8080 GET "/v1/event-types?app=pager&pageSize=10" "$token" application/json)"
  for type in pager.alert.triggered pager.alert.acknowledged pager.alert.resolved; do
    if ! printf '%s' "$out" | grep -qF "\"$type\""; then
      echo "the event catalog has no type $type: $out"
      return 1
    fi
  done
}

# 021-S8: the intake refuses a wrong token with 401. The request comes from the Grafana container.
# The right token gives 204 for an empty list of alerts.
test_pager_wrong_token() {
  local code
  code="$(gcurl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' \
    -H "Authorization: Bearer pgi_$(printf 'B%.0s' $(seq 1 43))" -d '{"version":"1","alerts":[]}' \
    http://pager:8080/v1/intake/grafana)"
  if [ "$code" != "401" ]; then
    echo "the intake gave $code for a wrong token"
    return 1
  fi
  code="$(gcurl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' \
    -H "Authorization: Bearer $(cat "$key_dir/pager-grafana-token")" -d '{"version":"1","alerts":[]}' \
    http://pager:8080/v1/intake/grafana)"
  if [ "$code" != "204" ]; then
    echo "the intake gave $code for the right token"
    return 1
  fi
}

# 021-S9: a container on the network "services" other than the pager cannot reach Grafana. Grafana
# is not on this network.
test_pager_grafana_isolation() {
  # Positive control: nc reaches the pager (same network), so a missing nc or a stopped
  # container does not pass the check.
  if ! dc exec -T postgres sh -c 'nc -z -w 3 pager 8080' >/dev/null 2>&1; then
    echo "the positive control failed: nc does not reach pager:8080 from the postgres container"
    return 1
  fi
  if dc exec -T postgres sh -c 'nc -z -w 3 grafana 3000' >/dev/null 2>&1; then
    echo "a container on the network services reaches grafana:3000"
    return 1
  fi
}

# 021-S10: the logs of the pager, Grafana, and the import container have no intake token, no client key, and no password.
test_pager_no_secret_in_logs() {
  local logs token key_body name
  check_password_encoding PAGER || return 1
  logs="$(dc logs pager grafana pager-import-grafana-source 2>&1)" || return 1
  token="$(cat "$key_dir/pager-grafana-token")"
  key_body="$(sed -n 2p "$key_dir/pager-client-key.pem")"
  if printf '%s' "$logs" | grep -qF -- "$token"; then
    echo "a log has the intake token"
    return 1
  fi
  if printf '%s' "$logs" | grep -qF -e 'PRIVATE KEY' -e "$key_body"; then
    echo "a log has a private key"
    return 1
  fi
  for name in PAGER_DB_PASSWORD PAGER_DB_PASSWORD_URLENCODED PAGER_VALKEY_PASSWORD; do
    if printf '%s' "$logs" | grep -qF -- "$(envval "$name")"; then
      echo "a log has the value of $name"
      return 1
    fi
  done
}

# Notification channels of the pager (plan 022, test IDs 022-S1 to 022-S9). The pager sends email
# through the email service to Mailpit, and webhooks to the receiver on the internal network
# "pager-webhooks". The checks never print a create response, because it can have the signing secret.
# Each channel has its own receiver path, so the checks do not count the requests of the events checks.
# The pager checks run after the events webhook checks, because both send to the same receiver.

# The requests of the receiver for one path, as JSON lines. Argument: the path.
receiver_requests_path() {
  dc logs --no-log-prefix webhook-receiver 2>&1 | tr -d '\r' | grep '^{' |
    jq -c --arg p "$1" 'select(.path == $p)' 2>/dev/null
}

# The number of different webhook-id values of the requests on one receiver path. A retry of the pager
# repeats the same webhook-id, so a retry does not change this number. Argument: the path.
receiver_unique_ids() {
  receiver_requests_path "$1" | jq -r '.headers["webhook-id"] // empty' 2>/dev/null | sort -u | grep -c . | tr -d ' '
}

# A token of the client smoke_pager_admin with the channel scopes and the scope to read alerts.
pager_admin_token() {
  client_token smoke_pager_admin pager "pager:channel:write pager:channel:read pager:alert:read"
}

# The number of Mailpit messages with a summary in the subject and the sender address of the pager.
# Argument: the summary.
mailpit_pager_count() {
  mailpit_get /api/v1/messages | jq --arg s "$1" --arg f "$(pager_from)" \
    '[.messages[]? | select((.Subject | contains($s)) and .From.Address == $f)] | length' 2>/dev/null
}

# The sender address of the pager. The smoke env file does not set it, so the default of compose.yaml applies.
pager_from() {
  local from
  from="$(envval PAGER_EMAIL_FROM)"
  printf '%s' "${from:-pager@example.com}"
}

# The ID of the alert with a summary. Arguments: token, summary.
pager_alert_id_any() {
  net_http pager 8080 GET "/v1/alerts?pageSize=200" "$1" application/json |
    http_body_of | jq -r --arg s "$2" '.items[]? | select(.summary == $s) | .id' 2>/dev/null | head -n 1
}

# 022-S1: the pager is healthy with the image 0.2.0 and the email URL. The import container exited with 0.
test_pager_outputs_healthy() {
  local image code
  poll 120 pager_healthy || { echo "pager is not healthy in 120 seconds"; dc logs --tail 30 pager; return 1; }
  image="$(dc ps --format '{{.Service}} {{.Image}}' | awk '$1 == "pager" { print $2 }')"
  case "$image" in
    *constellation-pager:0.2.0) ;;
    *) echo "the pager image is $image, not 0.2.0"; return 1 ;;
  esac
  code="$(dc ps -a --format '{{.Service}} {{.State}} {{.ExitCode}}' | awk '$1 == "pager-import-grafana-source" { print $NF }')"
  [ "$code" = "0" ] || { echo "pager-import-grafana-source did not exit with code 0: $code"; return 1; }
  # The pager image has no shell, so the check reads the config of Compose.
  dc config 2>/dev/null | grep -q 'PAGER_EMAIL__URL: http://email:8080' ||
    { echo "the pager has no PAGER_EMAIL__URL with the value http://email:8080"; return 1; }
}

# 022-S2: the email admin makes the sender rule of the app pager. The pager admin makes an email channel, a generic
# webhook channel, and a Slack webhook channel. No response has the URL. The generic response has a signing secret.
test_pager_channels_create() {
  local etoken ptoken out status from domain body name
  require_jq || return 1
  etoken="$(client_token smoke_email_admin email "email:sender:write")" || { echo "$etoken"; return 1; }
  from="$(pager_from)"
  domain="${from#*@}"
  # The rule is of the kind address, not domain. The pager can send from one address only.
  out="$(net_http email 8080 POST /v1/sender-rules "$etoken" application/json \
    "{\"app\":\"pager\",\"kind\":\"address\",\"value\":\"$from\"}")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "201" ] || { echo "POST /v1/sender-rules gave status $status"; return 1; }
  # Exploit check of R8: another address of the same domain must be refused for the pager.
  ptoken="$(client_token pager email "email:message:send")" || { echo "$ptoken"; return 1; }
  out="$(net_http email 8080 POST /v1/messages "$ptoken" application/json \
    "{\"from\":\"ceo@$domain\",\"to\":[\"to@smoke.example\"],\"content\":{\"subject\":\"Not allowed\",\"text\":\"x\"}}")"
  if [ "$(printf '%s\n' "$out" | http_status_of)" != "422" ] || ! printf '%s' "$out" | grep -qF 'sender_not_allowed'; then
    echo "the pager sent from another address of the domain: $out"
    return 1
  fi
  ptoken="$(pager_admin_token)" || { echo "$ptoken"; return 1; }
  for name in email generic slack; do
    case "$name" in
      email) body='{"name":"smoke-email","kind":"email","addresses":["oncall@smoke.example"],"minSeverity":"info"}' ;;
      generic) body='{"name":"smoke-generic","kind":"webhook","format":"generic","url":"http://webhook-receiver:8080/pager/generic","minSeverity":"info"}' ;;
      slack) body='{"name":"smoke-slack","kind":"webhook","format":"slack","url":"http://webhook-receiver:8080/pager/slack","minSeverity":"info"}' ;;
    esac
    out="$(net_http pager 8080 POST /v1/notification-channels "$ptoken" application/json "$body")"
    status="$(printf '%s\n' "$out" | http_status_of)"
    [ "$status" = "201" ] || { echo "the create of the $name channel gave status $status"; return 1; }
    # The response shows the host of a webhook channel (urlHost) and the addresses of an email channel. It never shows the URL.
    if printf '%s' "$out" | grep -qF -e '/pager/' -e 'http://webhook-receiver' ||
      { [ "$name" != "email" ] && printf '%s' "$out" | grep -qF 'oncall@smoke.example'; }; then
      echo "the response of the $name channel has the receiver URL or address"
      return 1
    fi
    printf '%s\n' "$(printf '%s\n' "$out" | http_body_of | jq -r '(.channel.id // .id)')" >"$key_dir/pager-channel-$name-id"
    if [ "$name" = "generic" ]; then
      printf '%s\n' "$out" | http_body_of | jq -r '.signingSecret // empty' >"$key_dir/pager-channel-secret"
      case "$(cat "$key_dir/pager-channel-secret")" in
        whsec_*) ;;
        *) echo "the response of the generic channel has no signing secret"; return 1 ;;
      esac
    fi
  done
}

# 022-S3: the reporter triggers a critical alert. Mailpit gets one email from the sender address within 60 seconds.
# The receiver gets one request on /pager/generic with the Standard Webhooks headers and a valid HMAC.
test_pager_notify_triggered() {
  local token summary out status end line wid wts wsig secret key_hex expected id
  require_jq || return 1
  token="$(client_token smoke_pager_reporter pager "pager:alert:create")" || { echo "$token"; return 1; }
  summary="Smoke outputs $(openssl rand -hex 6)"
  out="$(net_http pager 8080 POST /v1/alerts "$token" application/json \
    "{\"action\":\"trigger\",\"dedupKey\":\"smoke-out-$(openssl rand -hex 6)\",\"severity\":\"critical\",\"summary\":\"$summary\"}")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "201" ] || { echo "the trigger gave status $status"; return 1; }
  printf '%s\n' "$summary" >"$key_dir/pager-outputs-summary"
  end=$((SECONDS + 60))
  until [ "$(mailpit_pager_count "$summary")" = "1" ]; do
    if [ "$SECONDS" -ge "$end" ]; then
      echo "Mailpit has no email from the pager for the alert in 60 seconds"
      dc logs --tail 20 pager email
      return 1
    fi
    sleep 3
  done
  line=""
  until [ -n "$line" ]; do
    line="$(receiver_requests_path /pager/generic | head -n 1)"
    [ -n "$line" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "no request on /pager/generic in 60 seconds"
      dc logs --tail 20 pager
      return 1
    fi
    sleep 3
  done
  [ "$(receiver_unique_ids /pager/generic)" = "1" ] || { echo "/pager/generic has more than one different webhook-id"; return 1; }
  wid="$(printf '%s' "$line" | jq -r '.headers["webhook-id"]')"
  wts="$(printf '%s' "$line" | jq -r '.headers["webhook-timestamp"]')"
  wsig="$(printf '%s' "$line" | jq -r '.headers["webhook-signature"]')"
  { [ -n "$wid" ] && [ "$wid" != "null" ] && [ -n "$wts" ] && [ "$wts" != "null" ] && [ -n "$wsig" ] && [ "$wsig" != "null" ]; } ||
    { echo "the request has no Standard Webhooks headers"; return 1; }
  secret="$(cat "$key_dir/pager-channel-secret")"
  key_hex="$(printf '%s' "${secret#whsec_}" | openssl base64 -d -A | od -An -tx1 | tr -d ' \n')"
  expected="$({ printf '%s.%s.' "$wid" "$wts"; printf '%s' "$line" | jq -j .body; } |
    openssl dgst -sha256 -mac HMAC -macopt "hexkey:$key_hex" -binary | openssl base64 -A)"
  if ! printf '%s\n' "$wsig" | tr ' ' '\n' | grep -qxF "v1,$expected"; then
    echo "the signature of the request does not match the HMAC of the secret"
    return 1
  fi
  token="$(pager_admin_token)" || { echo "$token"; return 1; }
  id="$(pager_alert_id_any "$token" "$summary")"
  [ -n "$id" ] || { echo "the alert is not in the list"; return 1; }
  printf '%s\n' "$id" >"$key_dir/pager-outputs-alert-id"
}

# The number of notifications of an alert with the status sent. Arguments: token, alert ID.
pager_sent_count() {
  net_http pager 8080 GET "/v1/alerts/$2/notifications" "$1" application/json |
    http_body_of | jq '[.items[]? | select(.status == "sent")] | length' 2>/dev/null
}

# 022-S4: the notification log of the alert has 3 rows with the status sent.
test_pager_notification_log() {
  local token id end count
  require_jq || return 1
  id="$(cat "$key_dir/pager-outputs-alert-id" 2>/dev/null)"
  [ -n "$id" ] || { echo "022-S3 made no alert"; return 1; }
  token="$(pager_admin_token)" || { echo "$token"; return 1; }
  end=$((SECONDS + 60))
  while :; do
    count="$(pager_sent_count "$token" "$id")"
    [ "$count" = "3" ] && break
    if [ "$SECONDS" -ge "$end" ]; then
      echo "the notification log has $count rows with the status sent, not 3"
      return 1
    fi
    sleep 3
  done
}

# 022-S5: the responder resolves the alert. Mailpit gets one more email and /pager/generic gets one more request.
test_pager_notify_resolved() {
  local token summary id out status end
  require_jq || return 1
  id="$(cat "$key_dir/pager-outputs-alert-id" 2>/dev/null)"
  summary="$(cat "$key_dir/pager-outputs-summary" 2>/dev/null)"
  { [ -n "$id" ] && [ -n "$summary" ]; } || { echo "022-S3 made no alert"; return 1; }
  token="$(client_token smoke_pager_responder pager "pager:alert:read pager:alert:manage")" || { echo "$token"; return 1; }
  out="$(net_http pager 8080 POST "/v1/alerts/$id/resolve" "$token" application/json "")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "200" ] || { echo "the resolve gave status $status"; return 1; }
  end=$((SECONDS + 60))
  until [ "$(mailpit_pager_count "$summary")" = "2" ] &&
    [ "$(receiver_unique_ids /pager/generic)" = "2" ]; do
    if [ "$SECONDS" -ge "$end" ]; then
      echo "after the resolve, Mailpit has $(mailpit_pager_count "$summary") emails and /pager/generic has $(receiver_unique_ids /pager/generic) different webhook-id values, not 2 and 2"
      dc logs --tail 20 pager
      return 1
    fi
    sleep 3
  done
}

# 022-S6: the channel test of the Slack channel gives 202. The receiver gets a body with the test text.
test_pager_channel_test() {
  local token id out status end
  require_jq || return 1
  id="$(cat "$key_dir/pager-channel-slack-id" 2>/dev/null)"
  [ -n "$id" ] || { echo "022-S2 made no Slack channel"; return 1; }
  token="$(pager_admin_token)" || { echo "$token"; return 1; }
  out="$(net_http pager 8080 POST "/v1/notification-channels/$id/test" "$token" application/json "")"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "202" ] || { echo "the channel test gave status $status"; return 1; }
  end=$((SECONDS + 60))
  until receiver_requests_path /pager/slack |
    jq -e 'select((.body | tostring) | contains("Test notification from Constellation Pager"))' >/dev/null 2>&1; do
    if [ "$SECONDS" -ge "$end" ]; then
      echo "no Slack request with the test text in 60 seconds"
      dc logs --tail 20 pager
      return 1
    fi
    sleep 3
  done
}

# 022-S7: the network pager-webhooks is internal. Only the pager and the receiver are on it.
test_pager_webhooks_network() {
  local internal members
  internal="$(docker network inspect "${project}_pager-webhooks" --format '{{.Internal}}' | tr -d '\r')" ||
    { echo "docker network inspect failed"; return 1; }
  [ "$internal" = "true" ] || { echo "the network pager-webhooks is not internal"; return 1; }
  members="$(dc ps --format '{{.Service}} {{.Networks}}' | tr -d '\r' |
    awk -v n="${project}_pager-webhooks" '{ split($2, a, ","); for (i in a) if (a[i] == n) print $1 }' | sort | tr '\n' ' ')"
  [ "$members" = "pager webhook-receiver " ] || { echo "the members of pager-webhooks are: $members"; return 1; }
}

# 022-S8: the logs of the pager have no master key, no receiver URL path, no address, and no signing secret.
test_pager_outputs_no_secret_in_logs() {
  local logs key secret
  logs="$(dc logs pager 2>&1)" || return 1
  key="$(tr -d '\r\n' < "$key_dir/pager-master-key")"
  if printf '%s' "$logs" | grep -qF -- "$key"; then
    echo "the pager log has the master key"
    return 1
  fi
  secret="$(cat "$key_dir/pager-channel-secret" 2>/dev/null)"
  if [ -n "$secret" ] && printf '%s' "$logs" | grep -qF -- "$secret"; then
    echo "the pager log has the signing secret"
    return 1
  fi
  if printf '%s' "$logs" | grep -qF -e '/pager/generic' -e '/pager/slack' -e 'oncall@smoke.example'; then
    echo "the pager log has a receiver URL path or an address"
    return 1
  fi
  if printf '%s' "$logs" | grep -qF 'whsec_'; then
    echo "the pager log has a signing secret"
    return 1
  fi
}

# 022-S9: a webhook URL with user info is refused with 422 invalid_webhook_url. The settings of the smoke install
# allow private targets and HTTP, but the URL check still refuses a bad URL.
test_pager_channel_bad_url() {
  local token out status
  require_jq || return 1
  token="$(pager_admin_token)" || { echo "$token"; return 1; }
  out="$(net_http pager 8080 POST /v1/notification-channels "$token" application/json \
    '{"name":"smoke-bad","kind":"webhook","format":"generic","url":"http://user:pw@webhook-receiver:8080/pager/x"}')"
  status="$(printf '%s\n' "$out" | http_status_of)"
  [ "$status" = "422" ] || { echo "the create gave status $status"; return 1; }
  printf '%s' "$out" | grep -qF 'invalid_webhook_url' || { echo "the answer has no invalid_webhook_url"; return 1; }
  printf '%s' "$out" | grep -qF '/url' || { echo "the answer has no field /url"; return 1; }
}

# ---- Plan 023: the backup job and the restore procedure ----

# The image of the backup job, from compose.yaml.
backup_image() {
  grep -E '^[[:space:]]+image:[[:space:]]*ghcr\.io/techorionai/constellation-backup:' compose.yaml \
    | head -n 1 | sed -E 's/^[[:space:]]+image:[[:space:]]*//' | tr -d '\r"'
}

# The Compose command for the restore job. Arguments: the arguments of docker compose.
dc_restore() {
  docker compose -p "$project" --env-file "$env_file" -f compose.yaml -f compose.backup-restore.yaml "$@"
}

# The role name of the admin and the password of the admin.
pg_admin() {
  pg "$(envval POSTGRES_USER)" "$(envval POSTGRES_PASSWORD)" "$@"
}

# The databases of the services: each name of CONSTELLATION_SERVICES.
service_databases() {
  envval CONSTELLATION_SERVICES | tr -d '\r' | tr ',' ' '
}

# 023-I1: the role backup is a member of pg_read_all_data and has CONNECT on postgres and on each service database.
test_backup_role() {
  local db
  expect_exact t pg_admin postgres \
    -c "SELECT pg_has_role('backup', 'pg_read_all_data', 'MEMBER')" || return 1
  for db in postgres $(service_databases); do
    expect_exact t pg_admin postgres \
      -c "SELECT has_database_privilege('backup', '$db', 'CONNECT')" || { echo "no CONNECT on $db"; return 1; }
  done
  expect_exact 5 pg_admin postgres -c "SELECT rolconnlimit FROM pg_roles WHERE rolname = 'backup'" || return 1
}

# 023-I2: the role backup cannot change data and cannot make a table.
test_backup_role_read_only() {
  local password table
  password="$(envval BACKUP_DB_PASSWORD)"
  table="$(pg backup "$password" helpdesk -c "SELECT quote_ident(table_name) FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE' LIMIT 1")" || return 1
  [ -n "$table" ] || { echo "the helpdesk database has no table"; return 1; }
  expect_refused "permission denied" pg backup "$password" helpdesk -c "INSERT INTO public.$table DEFAULT VALUES" || return 1
  expect_refused "permission denied" pg backup "$password" helpdesk -c 'CREATE TABLE public.smoke_backup_t (id int)' || return 1
  expect_refused "permission denied" pg backup "$password" helpdesk -c 'CREATE TEMP TABLE smoke_backup_tmp (id int)'
}

# 023-I3: the service backup is healthy within 60 seconds.
backup_is_healthy() {
  [ "$(dc ps -a --format '{{.Service}} {{.Health}}' | awk '$1 == "backup" { print $2 }')" = "healthy" ]
}
test_backup_healthy() {
  poll 60 backup_is_healthy || { echo "backup is not healthy in 60 seconds"; dc logs --tail 40 backup; return 1; }
}

# 023-I4: one backup set. Each service database has an encrypted dump file with the age header.
test_backup_create() {
  local db header out list
  out="$(dc exec -T backup /constellation-backup create --all 2>&1)" || { printf '%s\n' "$out" | tail -n 20; return 1; }
  for db in $(service_databases); do
    header="$(dc exec -T backup sh -c "head -c 21 /var/lib/constellation-backup/*/$db.dump.age" 2>&1 | tr -d '\r')"
    if [ "$header" != "age-encryption.org/v1" ]; then
      echo "the dump of $db has no age header: $header"
      return 1
    fi
  done
  list="$(dc exec -T backup /constellation-backup list --json 2>&1 | tr -d '\r')" || { echo "list --json failed: $list"; return 1; }
  for db in $(service_databases); do
    printf '%s\n' "$list" | tr -d ' \n' | grep -Eq "\"(name|database)\":\"$db\"[^{}]*\"status\":\"ok\"|\"status\":\"ok\"[^{}]*\"(name|database)\":\"$db\"" \
      || { echo "list --json has no ok entry for $db: $list"; return 1; }
  done
}

# 023-I6: a restore with the services running and no --terminate-connections stops with exit code 5. The data stays.
test_restore_busy() {
  local code out count
  pg_admin helpdesk -c 'DROP TABLE IF EXISTS smoke_busy_marker' -c 'CREATE TABLE smoke_busy_marker (v text)' -c "INSERT INTO smoke_busy_marker VALUES ('busy')" >/dev/null || return 1
  out="$(dc_restore run --rm --no-deps -T backup-restore --all 2>&1)"
  code=$?
  if [ "$code" -ne 5 ]; then
    echo "the restore gave exit code $code, not 5"
    printf '%s\n' "$out" | tail -n 20
    return 1
  fi
  count="$(pg_admin postgres -c "SELECT count(*) FROM pg_database WHERE position('__restore' in datname) > 0")" || return 1
  [ "$count" = "0" ] || { echo "a __restore database stays: $count"; return 1; }
  count="$(pg_admin helpdesk -c 'SELECT count(*) FROM smoke_busy_marker')" || return 1
  [ "$count" = "1" ] || { echo "the data changed: the marker row count is $count"; return 1; }
  pg_admin helpdesk -c 'DROP TABLE smoke_busy_marker' >/dev/null || return 1
}

# 023-I5: the restore procedure of docs/operations.md, section "Restore". A marker row is in the backup, then the row is deleted, the
# services stop, the restore runs, and the marker is back.
test_restore() {
  local out code count end
  pg_admin helpdesk -c 'DROP TABLE IF EXISTS smoke_marker' -c 'CREATE TABLE smoke_marker (v text)' -c "INSERT INTO smoke_marker VALUES ('before-backup')" >/dev/null || return 1
  dc exec -T backup /constellation-backup create --all >/dev/null 2>&1 || { echo "the backup failed"; return 1; }
  pg_admin helpdesk -c 'DELETE FROM smoke_marker' >/dev/null || return 1
  dc stop backup identity events audit helpdesk email pager >/dev/null 2>&1 || return 1
  out="$(dc_restore run --rm --no-deps -T --entrypoint sh backup-restore -c 'touch /var/lib/constellation-backup/smoke-write-test' 2>&1)" \
    && { echo "the volume backup-data is not read-only in backup-restore"; return 1; }
  printf '%s' "$out" | grep -qi 'read-only' || { echo "the write test failed for another reason: $out"; return 1; }
  out="$(dc_restore run --rm --no-deps -T backup-restore --all --terminate-connections --drop-previous 2>&1)"
  code=$?
  printf '%s\n' "$out" > "$key_dir/restore-output.txt"
  if [ "$code" -ne 0 ]; then
    echo "the restore gave exit code $code"
    printf '%s\n' "$out" | tail -n 30
    return 1
  fi
  count="$(pg_admin helpdesk -c 'SELECT count(*) FROM smoke_marker')" || return 1
  [ "$count" = "1" ] || { echo "the marker row is not back: $count"; return 1; }
  count="$(pg_admin postgres -c "SELECT count(*) FROM pg_database WHERE position('__pre_' in datname) > 0 OR position('__restore' in datname) > 0")" || return 1
  [ "$count" = "0" ] || { echo "a __pre_ or __restore database stays: $count"; return 1; }
  dc up -d >/dev/null 2>&1 || { echo "docker compose up -d failed after the restore"; return 1; }
  end=$((SECONDS + 300))
  until check_states >/dev/null 2>&1; do
    if [ "$SECONDS" -ge "$end" ]; then
      check_states
      dc ps -a
      return 1
    fi
    sleep 3
  done
}

# 023-I7: no password and no identity in the logs. The restore container has only the admin password.
test_backup_no_secret_in_logs() {
  local logs identity_body name
  logs="$(dc logs backup 2>&1)
$(cat "$key_dir/restore-output.txt" 2>/dev/null)"
  identity_body="$(grep -v '^#' "$key_dir/backup.agekey" | tr -d '\r\n')"
  for name in BACKUP_DB_PASSWORD POSTGRES_PASSWORD; do
    if printf '%s' "$logs" | grep -qF -- "$(envval "$name")"; then
      echo "a backup log has the value of $name"
      return 1
    fi
  done
  if printf '%s' "$logs" | grep -qF -e "$identity_body" -e 'AGE-SECRET-KEY'; then
    echo "a backup log has the age identity"
    return 1
  fi
  local variables
  variables="$(dc_restore run --rm --no-deps -T --entrypoint env backup-restore 2>&1 | tr -d '\r')"
  if ! printf '%s\n' "$variables" | grep -q '^BACKUP_DB_PASSWORD='; then
    echo "backup-restore has no BACKUP_DB_PASSWORD"
    return 1
  fi
  if printf '%s\n' "$variables" | grep -E 'PASSWORD' | grep -vq '^BACKUP_DB_PASSWORD=' ; then
    echo "backup-restore has another password variable"
    return 1
  fi
}

# 023-I8: a weak BACKUP_DB_PASSWORD stops provision-postgres. The role backup does not change.
test_backup_weak_password() {
  local weak msg
  for weak in change-me short-pw; do
    msg=placeholder
    [ "$weak" = short-pw ] && msg="too short"
    expect_refused "$msg" dc run --rm --no-deps -T -e "BACKUP_DB_PASSWORD=$weak" provision-postgres || return 1
  done
  expect_exact 1 pg backup "$(envval BACKUP_DB_PASSWORD)" postgres -c 'SELECT 1'
}

# 023-I9: keygen with the user of the host in a folder with mode 0700. config check with a cron that starts with *.
test_backup_keygen() {
  local dir host_dir out image code
  image="$(backup_image)"
  dir="$(mktemp -d)" || return 1
  chmod 0700 "$dir"
  host_dir="$dir"
  if command -v cygpath >/dev/null 2>&1; then
    host_dir="$(cygpath -m "$dir")"
  fi
  out="$(docker run --rm --user "$(id -u)" -v "$host_dir:/out" "$image" keygen --out /out/test.agekey 2>/dev/null)"
  code=$?
  if [ "$code" -ne 0 ] || [ ! -f "$dir/test.agekey" ] || [[ "$out" != age1* ]]; then
    echo "keygen gave exit code $code: $out"
    rm -rf "$dir"
    return 1
  fi
  rm -rf "$dir"
  out="$(dc run --rm --no-deps -T -e 'BACKUP_CRON=*/30 * * * *' backup config check 2>&1)"
  code=$?
  if [ "$code" -ne 0 ]; then
    echo "config check gave exit code $code"
    printf '%s\n' "$out" | tail -n 20
    return 1
  fi
}

# 023-I10: the service backup waits for the run that is active, so stop_grace_period is 31m.
test_backup_grace_period() {
  dc config 2>&1 | tr -d '\r' | awk '/^  backup:/ { inb = 1; next } /^  [a-z]/ { inb = 0 } inb && /stop_grace_period:/ { print $2 }' \
    | grep -Eq '^31m(0s)?$' || { echo "stop_grace_period of backup is not 31m"; return 1; }
}

# 035-I2: the Grafana healthcheck has a start period of 15 minutes (900000000000 ns).
test_grafana_start_period() {
  local id value
  id="$(dc ps -q grafana | head -n 1 | tr -d "[:cntrl:]")"
  [ -n "$id" ] || { echo "no grafana container"; return 1; }
  value="$(docker inspect --format "{{json .Config.Healthcheck.StartPeriod}}" "$id" | tr -d "[:cntrl:]")"
  [ "$value" = "900000000000" ] || { echo "StartPeriod is $value, expected 900000000000"; return 1; }
}

make_keys || { echo "FAIL: the keys of identity, events, audit, helpdesk, email, and pager"; exit 1; }

# Remove a project of an earlier run.
dc down -v --remove-orphans >/dev/null 2>&1

run_check "I1: docker compose up -d and wait" test_up

if [ "${#failures[@]}" -ne 0 ]; then
  exit 1
fi

run_check "035-I2: Grafana healthcheck start period" test_grafana_start_period
run_check "I17: ready endpoints of the collector, Loki, and Tempo" test_ready_endpoints
run_check "I2: own database, table, and advisory locks" \
  test_postgres_own smoke_a "$(envval SMOKE_A_DB_PASSWORD)"
run_check "I3: other database is refused" \
  expect_refused CONNECT pg smoke_a "$(envval SMOKE_A_DB_PASSWORD)" smoke_b -c 'SELECT 1'
run_check "I3: database postgres is refused" \
  expect_refused CONNECT pg smoke_a "$(envval SMOKE_A_DB_PASSWORD)" postgres -c 'SELECT 1'
run_check "I3: database template1 is refused" \
  expect_refused CONNECT pg smoke_a "$(envval SMOKE_A_DB_PASSWORD)" template1 -c 'SELECT 1'
run_check "I3: role has a connection limit" \
  expect_exact 50 pg smoke_a "$(envval SMOKE_A_DB_PASSWORD)" smoke_a \
  -c "SELECT rolconnlimit FROM pg_roles WHERE rolname = current_user"
run_check "I4: wrong password is refused" \
  expect_refused "password authentication failed" pg smoke_a wrong-password smoke_a -c 'SELECT 1'
run_check "I5: Valkey own prefix" \
  test_valkey_own smoke_a "$(envval SMOKE_A_VALKEY_PASSWORD)"
run_check "I6: Valkey other prefix is refused" \
  expect_output NOPERM vk smoke_a "$(envval SMOKE_A_VALKEY_PASSWORD)" SET smoke_b:k v
run_check "I7a: Valkey FLUSHALL is refused" \
  expect_output NOPERM vk smoke_a "$(envval SMOKE_A_VALKEY_PASSWORD)" FLUSHALL
run_check "I7b: Valkey CONFIG is refused" \
  expect_output NOPERM vk smoke_a "$(envval SMOKE_A_VALKEY_PASSWORD)" CONFIG GET maxmemory-policy
run_check "I20: Valkey SCAN, RANDOMKEY, DBSIZE, and MEMORY are refused" test_valkey_unfiltered_commands
run_check "I21: Valkey EVAL is refused" \
  expect_output NOPERM vk smoke_a "$(envval SMOKE_A_VALKEY_PASSWORD)" EVAL "return 1" 0
run_check "I8: Valkey appendonly and noeviction" test_valkey_settings
run_check "I18: password with a single quote" \
  test_postgres_own smoke_b "$(envval SMOKE_B_DB_PASSWORD)"
run_check "I9: provisioning again" test_reprovision
run_check "I10: Valkey restart" test_valkey_restart
run_check "I19: valkey-server is not root" test_valkey_not_root
run_check "I62: rate limit store latency" test_valkey_latency
run_check "I63: identity has the default Valkey call limit" test_identity_valkey_call_timeout
run_check "I11: new service" test_new_service
run_check "I22: network isolation of the stores" test_network_isolation
run_check "I23: weak passwords are refused" test_weak_passwords
run_check "I12: telemetry through the collector" test_telemetry
run_check "I13: Grafana health and data sources" test_grafana
run_check "I14: Grafana without credentials" test_grafana_anonymous
run_check "I15: no password in provisioning logs" test_no_password_in_logs

run_check "I30: identity database password encoding" test_identity_password_encoding
run_check "I48: events database password encoding" test_events_password_encoding
run_check "I25: identity JWKS" test_identity_jwks
run_check "I26: identity discovery document" test_identity_discovery
run_check "I27: identity setup link record" test_identity_setup_log
run_check "I28a: identity database role cannot connect to another database" \
  expect_refused CONNECT pg identity "$(envval IDENTITY_DB_PASSWORD)" smoke_a -c 'SELECT 1'
run_check "I28b: identity Valkey user cannot read another prefix" \
  expect_output NOPERM vk identity "$(envval IDENTITY_VALKEY_PASSWORD)" GET smoke_a:k
run_check "I28c: identity Valkey user can write its prefix" \
  expect_exact OK vk identity "$(envval IDENTITY_VALKEY_PASSWORD)" SET identity:smoke 1
run_check "I32: identity login page has no upstream link with no provider" test_identity_login_no_provider
run_check "I33: identity login page has the CSP script-src 'self'" test_identity_login_csp
run_check "I34: identity unlock-login" test_identity_unlock_login
run_check "I35: identity set-idp-secret" test_identity_set_idp_secret
run_check "I29: no secret in the identity log" test_identity_no_secret_in_logs
run_check "I31: identity rate limit of GET /setup" test_identity_setup_rate_limit
run_check "I36: identity with a Google client ID" test_identity_google_enabled
run_check "I37: events is healthy" test_events_healthy
run_check "I38: events readiness endpoint" test_events_ready
run_check "I40: stream write on the own stream only" test_stream_write_own
run_check "I41: stream consume on the stream of another app" test_stream_consume smoke_a
run_check "I42: the user events has the same selectors" test_stream_events_user
run_check "I45: events database and Valkey isolation" test_events_isolation
run_check "I43: stream selectors after a Valkey restart" test_stream_after_restart
run_check "I44: stream selectors after a provisioning run" test_stream_after_reprovision
run_check "I60: bad member in audit.apps" test_audit_apps_bad_member
run_check "I47: identity with a missing clients file" test_identity_missing_clients_file
run_check "I39: events with a wrong key ID" test_events_wrong_key_id
run_check "I46: no secret in the events log" test_events_no_secret_in_logs
run_check "I49: audit is healthy and ready" test_audit_healthy
run_check "I50: audit producer selectors" test_audit_producer
run_check "I51: no audit read for a producer" test_audit_no_reader
run_check "I52: audit reader selectors" test_audit_reader
run_check "I53: audit entry from a service to the audit database" test_audit_end_to_end
run_check "I58: identity limits denied token entries" test_identity_denied_limit
run_check "I59: identity entry in the audit database" test_identity_entry_in_audit
run_check "I55: audit database and Valkey isolation" test_audit_isolation
run_check "I56: no secret in the audit log, password encoding" test_audit_no_secret_in_logs
run_check "I57: audit API refuses a request with no token" test_audit_no_token
run_check "I54: AUDIT_STREAM_READER names another user" test_audit_reader_variable
run_check "I61: no user can use audit.streams" test_no_audit_streams_access
run_check "S1: helpdesk is healthy and ready" test_helpdesk_healthy
run_check "026-S1: the web form is off with the base files" test_webform_off
run_check "026-S2: the web form with compose.webform.yaml, 202, replay gives 422, ticket with channel web and sla" test_webform_submit
run_check "026-S3: SlaPolicies_list gives 4 policies" test_sla_policies_list
run_check "026-S4: the audit entry of the web ticket" test_webform_audit
run_check "026-S5: the support agent has no helpdesk:sla_policy:write" test_sla_write_scope_refused
run_check "078-S1: the support agent has no helpdesk:team:write" test_team_write_scope_refused
run_check "S2: helpdesk Valkey ACL" test_helpdesk_acl
run_check "S3, S4: helpdesk customer and ticket, audit entry" test_helpdesk_create
run_check "S5: helpdesk event types in the catalog" test_helpdesk_event_types
run_check "S6: helpdesk refuses a token with a read scope" test_helpdesk_denied
run_check "S7: no secret in the helpdesk log" test_helpdesk_no_secret_in_logs
run_check "S8: helpdesk port is on 127.0.0.1" test_helpdesk_port
run_check "S9: a scope that the client does not have" test_helpdesk_invalid_scope
run_check "049-S2: sender rule, ticket, reply in Mailpit, delivery status sent" test_helpdesk_reply
run_check "027-S1: assign-role gives assigned, then already assigned" test_cli_assign_role
run_check "027-S2: list-roles has the role with the source api" test_cli_list_roles
run_check "027-S3: sender-rules create gives created, then exists, also for the rule of 049-S2" test_cli_sender_rule_create
run_check "027-S4: sender-rules list has the new rule" test_cli_sender_rule_list
run_check "027-S5: assign-role with an unknown role gives exit 1 and the manifest text" test_cli_unknown_role
run_check "027-S6: sender-rules create with an invalid value gives exit 1" test_cli_sender_rule_invalid
run_check "027-S7: sender-rules create with --app pager gives created, then exists" test_cli_sender_rule_pager
run_check "068-S1: sender rule of the app identity for the invite sender" test_invite_sender_rule
run_check "068-S2: invite gives invited" test_invite_new
run_check "068-S3: the invite email is in Mailpit with the link" test_invite_email
run_check "068-S4: the invited user has the role helpdesk:support_agent" test_invite_role
run_check "068-S5: a second invite gives invited again and a second email" test_invite_again
run_check "068-S6: invite of an active user gives exit 1 and no email" test_invite_active
run_check "068-S7: invite --print-link gives only the link and no email" test_invite_print_link
run_check "068-S8: no invite token in the logs or in the command output" test_invite_no_token_in_logs
run_check "049-S5: a reply with no helpdesk:ticket:reply gives 403 and a denied entry" test_helpdesk_reply_denied
run_check "049-S3: an inbound event with an unknown ID gives the outcome expired" test_helpdesk_inbound_event
run_check "UI1: helpdesk serves the UI with the security headers" test_ui_root
run_check "UI2: helpdesk config.json has the issuer and the client ID" test_ui_config
run_check "UI3: helpdesk serves the UI on a link template URL" test_ui_link_template
run_check "UI4: identity gives the CORS header to the helpdesk origin" test_ui_cors
run_check "UI5: identity accepts the authorization request of the UI" test_ui_authorize
run_check "UI6: helpdesk API refuses a request with no token" test_ui_api_unchanged
run_check "UI7: helpdesk well-known paths of identity give 404" test_ui_well_known
run_check "UI8: helpdesk GET /v1 gives 404 and no redirect" test_ui_v1_root
run_check "M1: MCP client creates a customer and a ticket" test_mcp_create
run_check "M2: MCP ticket in the audit database" test_mcp_audit
run_check "M3: MCP ticket event in the event stream" test_mcp_event
run_check "M4: ticket event type in the event catalog" test_mcp_catalog
run_check "M5: MCP refuses a token with a read scope" test_mcp_denied
run_check "M6: MCP tools and required scopes" test_mcp_tools
run_check "M7: MCP link templates resource" test_mcp_link_templates
run_check "M8: MCP refuses no token, metadata is public" test_mcp_no_token
run_check "M9: MCP refuses a token for another audience" test_mcp_audience
run_check "M10: no secret in the helpdesk log after the MCP checks" test_helpdesk_no_secret_in_logs
run_check "E1: email and Mailpit are healthy, email is ready" test_email_healthy
run_check "E2: email Valkey ACL, EVAL on own keys only" test_email_acl
run_check "E3: sender rule and template" test_email_rules
run_check "E4: send arrives in Mailpit once, idempotency key" test_email_send
run_check "E5: message status is sent" test_email_status
run_check "E6: send entry in the audit database, no address" test_email_audit
run_check "E7: email event types in the catalog, sent event in the stream" test_email_events
run_check "E8: a sender address with no rule is refused" test_email_sender_not_allowed
run_check "E9: email refuses a token with a read scope" test_email_denied
run_check "E10: email refuses a token for another audience" test_email_audience
run_check "E11: SMTP password in the secrets store" test_email_secret
run_check "E12: ports of email and Mailpit" test_email_ports
run_check "E14: notification endpoint refuses a provider that is not configured" test_email_notification_endpoint
run_check "E15: inbound read API refuses a sender token" test_email_inbound_refused
run_check "E16: inbound read API needs a token" test_email_inbound_no_token
run_check "E13: no secret, address, or subject in the email log" test_email_no_secret_in_logs

run_check "021-S1: pager is healthy and ready, import container exited with 0" test_pager_healthy
run_check "021-S2: pager Valkey ACL" test_pager_acl
run_check "021-S3: Grafana has the contact point pager" test_pager_contact_point
run_check "021-S4: a Grafana alert gets to the pager" test_pager_grafana_alert
run_check "021-S5: service intake, trigger twice, resolve" test_pager_service_intake
run_check "021-S6: responder acknowledges and resolves, audit entries" test_pager_responder
run_check "021-S7: pager event types in the catalog" test_pager_event_types
run_check "021-S8: intake refuses a wrong token" test_pager_wrong_token
run_check "021-S9: network services cannot reach Grafana" test_pager_grafana_isolation
run_check "021-S10: no secret in the pager, Grafana, and import logs" test_pager_no_secret_in_logs

run_check "018-I1: events catalog has the 6 webhook endpoint types" test_webhook_events_catalog
run_check "018-I2: signed webhook delivery to the receiver" test_webhook_delivery
run_check "018-I3: delivery log has one succeeded delivery" test_webhook_delivery_log
run_check "018-I5: endpoint create entry in the audit database" test_webhook_audit
run_check "018-I6: a read scope cannot create an endpoint, denied entry" test_webhook_denied
run_check "018-I7: a metadata address is refused" test_webhook_metadata_refused
run_check "018-I4: no signing secret and no master key in the logs" test_webhook_no_secret_in_logs

run_check "022-S1: pager 0.2.0 is healthy with the email URL, import container exited with 0" test_pager_outputs_healthy
run_check "022-S2: sender rule and 3 channels, no URL in the responses, signing secret" test_pager_channels_create
run_check "022-S3: a critical alert gives an email and a signed generic webhook" test_pager_notify_triggered
run_check "022-S4: the notification log has 3 rows with the status sent" test_pager_notification_log
run_check "022-S5: a resolve gives one more email and one more webhook" test_pager_notify_resolved
run_check "022-S6: the channel test of the Slack channel" test_pager_channel_test
run_check "022-S7: the network pager-webhooks is internal with 2 members" test_pager_webhooks_network
run_check "022-S8: no master key, URL path, address, or signing secret in the pager log" test_pager_outputs_no_secret_in_logs
run_check "022-S9: a webhook URL with user info is refused" test_pager_channel_bad_url

run_check "019-S2: the event catalog has identity.api_token.revoked" test_api_token_event_type
run_check "019-S5: Valkey ACL of the revocation listener" test_api_token_listener_acl
run_check "019-S3: helpdesk refuses a revoked API token" test_api_token_helpdesk
run_check "019-S4: email refuses a revoked API token" test_api_token_email
run_check "019-S6: the email user has no group command on events.stream:identity" test_api_token_group_isolation

# Plan 023. These checks run last, because the restore replaces the data of all databases.
run_check "023-I1: the role backup has the read rights and CONNECT on each database" test_backup_role
run_check "023-I2: the role backup cannot change data or make a table" test_backup_role_read_only
run_check "023-I3: backup is healthy" test_backup_healthy
run_check "023-I8: a weak BACKUP_DB_PASSWORD stops provision-postgres" test_backup_weak_password
run_check "023-I9: keygen with the user of the host, config check with a cron that starts with *" test_backup_keygen
run_check "023-I10: stop_grace_period of backup is 31m" test_backup_grace_period
run_check "023-I4: an encrypted backup set of each service database" test_backup_create
run_check "023-I6: a restore with running services and no --terminate-connections gives exit code 5" test_restore_busy
run_check "023-I5: restore of all databases from one set" test_restore
run_check "023-I7: no password and no identity in the logs, one password in the restore container" test_backup_no_secret_in_logs

if [ "${#failures[@]}" -ne 0 ]; then
  echo "smoke-test: ${#failures[@]} check(s) failed: ${failures[*]}"
  exit 1
fi
echo "smoke-test: all checks passed"
