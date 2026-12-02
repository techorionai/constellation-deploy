#!/bin/sh
# Make one Valkey ACL user for each name in CONSTELLATION_SERVICES.
# Also register each name in the trusted set "audit.apps", and delete the other names from it.
# The script is idempotent. The "reset" keyword gives the same result on a second run.
#
# Usage:
#   sh provision/valkey.sh                       Provision the services.
#   sh provision/valkey.sh --check-names <list>  Check the names. No server.
set -eu

# shellcheck source=/dev/null
. "$(dirname "$0")/check-password.sh"

# A service name is a PostgreSQL role and a Valkey user. Both scripts use the same rule.
# The name "default" is the Valkey admin user. A name check that accepts it
# would let "ACL SETUSER default reset ..." replace the admin password.
check_name() {
  case "$1" in
    '' | [!a-z]* | *[!a-z0-9_]*) return 1 ;;
    default | public | postgres | template0 | template1 | backup | pg_*) return 1 ;;
  esac
  [ "${#1}" -le 32 ]
}

# Check each name of a comma-separated list. An empty list is valid.
check_list() {
  [ -n "$1" ] || return 0
  rest="$1,"
  while [ -n "$rest" ]; do
    name="${rest%%,*}"
    rest="${rest#*,}"
    if ! check_name "$name"; then
      echo "ERROR: bad service name: $name" >&2
      return 1
    fi
  done
}

# The reader of the audit streams is the one user that AUDIT_STREAM_READER names. An unset or
# empty value gives "audit". The name must pass the name rule and be in the service list.
# An empty service list has no reader.
check_reader() {
  [ -n "$1" ] || return 0
  reader="${AUDIT_STREAM_READER:-audit}"
  if ! check_name "$reader"; then
    echo "ERROR: AUDIT_STREAM_READER has a bad service name: $reader" >&2
    return 1
  fi
  case ",$1," in
    *",$reader,"*) return 0 ;;
  esac
  echo "ERROR: AUDIT_STREAM_READER names $reader, which is not in the service list" >&2
  return 1
}

# The services in VALKEY_SCRIPTING_SERVICES can run EVAL and EVALSHA on their own keys. An unset or
# empty value gives no service. Each name must pass the name rule and be in the service list.
# The service email has a send queue that needs EVAL and EVALSHA. If email is in the service list,
# it must also be in VALKEY_SCRIPTING_SERVICES. Otherwise the service is healthy but each send fails.
check_scripting() {
  scripting="${VALKEY_SCRIPTING_SERVICES:-}"
  case ",$1," in
    *",email,"*)
      case ",$scripting," in
        *",email,"*) ;;
        *)
          echo "ERROR: the service list has email, so VALKEY_SCRIPTING_SERVICES must name email" >&2
          return 1
          ;;
      esac
      ;;
  esac
  [ -n "$scripting" ] || return 0
  rest="$scripting,"
  while [ -n "$rest" ]; do
    name="${rest%%,*}"
    rest="${rest#*,}"
    if ! check_name "$name"; then
      echo "ERROR: VALKEY_SCRIPTING_SERVICES has a bad service name: $name" >&2
      return 1
    fi
    case ",$1," in
      *",$name,"*) ;;
      *)
        echo "ERROR: VALKEY_SCRIPTING_SERVICES names $name, which is not in the service list" >&2
        return 1
        ;;
    esac
  done
}

# The event stream access of each service. EVENT_STREAM_CONSUMERS lists the consumers, and
# EVENT_STREAM_READERS lists the readers. Each item is <svc>:<app>. A comma separates the items.
# <app> can also be "*" for a consumer. An unset or empty value gives the default.
# A default item is skipped if its <svc> is not in the service list. For a value that the
# operator sets, each <svc> must be in the service list. A bad item is always an error.
default_consumers="events:*,pager:events,helpdesk:email"
default_readers="helpdesk:identity,email:identity,pager:identity"

# $1 = variable name. $2 = value. $3 = default value. $4 = "star" if <app> can be "*". $5 = service list.
check_stream_var() {
  csv_value="$2"
  csv_strict=1
  if [ -z "$csv_value" ]; then
    csv_value="$3"
    csv_strict=0
  fi
  csv_rest="$csv_value,"
  while [ -n "$csv_rest" ]; do
    csv_item="${csv_rest%%,*}"
    csv_rest="${csv_rest#*,}"
    case "$csv_item" in
      *:*) ;;
      *)
        echo "ERROR: $1 has a bad item, expected <svc>:<app>: $csv_item" >&2
        return 1
        ;;
    esac
    csv_svc="${csv_item%%:*}"
    csv_app="${csv_item#*:}"
    if ! check_name "$csv_svc"; then
      echo "ERROR: $1 has a bad service name: $csv_svc" >&2
      return 1
    fi
    if [ "$csv_app" = "*" ]; then
      if [ "$4" != "star" ]; then
        echo "ERROR: $1 does not allow * as an app name: $csv_item" >&2
        return 1
      fi
    elif ! check_name "$csv_app"; then
      echo "ERROR: $1 has a bad app name: $csv_app" >&2
      return 1
    fi
    if [ "$csv_strict" = 1 ]; then
      case ",$5," in
        *",$csv_svc,"*) ;;
        *)
          echo "ERROR: $1 names $csv_svc, which is not in the service list" >&2
          return 1
          ;;
      esac
    fi
  done
}

check_streams() {
  [ -n "$1" ] || return 0
  check_stream_var EVENT_STREAM_CONSUMERS "${EVENT_STREAM_CONSUMERS:-}" "$default_consumers" star "$1" &&
    check_stream_var EVENT_STREAM_READERS "${EVENT_STREAM_READERS:-}" "$default_readers" nostar "$1"
}

# Print the apps of one service in a list of <svc>:<app> items, sorted, with no duplicates.
# $1 = service. $2 = list. The list is already checked.
stream_apps() {
  sa_rest="$2,"
  sa_out=""
  while [ -n "$sa_rest" ]; do
    sa_item="${sa_rest%%,*}"
    sa_rest="${sa_rest#*,}"
    if [ "${sa_item%%:*}" = "$1" ]; then
      sa_out="$sa_out${sa_item#*:}
"
    fi
  done
  printf '%s' "$sa_out" | LC_ALL=C sort -u
}

# Print the ACL selectors of the event streams of one service. The text is the same as
# streams/valkey.ACLSelectors of platform-go v0.17.0: the order is producer, consumer, reader.
# A selector has all key patterns of its kind, sorted, with no duplicates. The pattern
# "~events.stream:*" replaces the other consumer patterns. A reader app that a consumer pattern
# covers is not in the reader selector. A selector with no pattern is not in the text.
# Each selector is in quotes, because valkey-cli splits the rule at spaces.
stream_selectors() {
  ss_consumers="${EVENT_STREAM_CONSUMERS:-}"
  [ -n "$ss_consumers" ] || ss_consumers="$default_consumers"
  ss_readers="${EVENT_STREAM_READERS:-}"
  [ -n "$ss_readers" ] || ss_readers="$default_readers"
  ss_cmds_consume="+xreadgroup +xack +xautoclaim +xpending +xinfo|groups +xinfo|stream +xinfo|consumers +xgroup|create +xgroup|createconsumer +xgroup|delconsumer +xrange"
  ss_cmds_read="+xrange +xinfo|stream"
  ss_out="\"(~events.stream:$1 +xadd +xtrim)\""
  ss_capps=$(stream_apps "$1" "$ss_consumers")
  ss_all=0
  ss_cpat=""
  ss_old_ifs="$IFS"
  IFS='
'
  set -f
  for ss_app in $ss_capps; do
    [ -n "$ss_app" ] || continue
    if [ "$ss_app" = "*" ]; then
      ss_all=1
    else
      ss_cpat="$ss_cpat ~events.stream:$ss_app"
    fi
  done
  if [ "$ss_all" = 1 ]; then
    ss_out="$ss_out \"(~events.stream:* $ss_cmds_consume)\""
  elif [ -n "$ss_cpat" ]; then
    ss_out="$ss_out \"($(printf '%s' "$ss_cpat" | sed 's/^ //') $ss_cmds_consume)\""
  fi
  if [ "$ss_all" = 0 ]; then
    ss_rpat=""
    for ss_app in $(stream_apps "$1" "$ss_readers"); do
      [ -n "$ss_app" ] || continue
      case "$ss_capps" in
        "$ss_app" | "$ss_app
"* | *"
$ss_app" | *"
$ss_app
"*) continue ;;
      esac
      ss_rpat="$ss_rpat %R~events.stream:$ss_app"
    done
    if [ -n "$ss_rpat" ]; then
      ss_out="$ss_out \"($(printf '%s' "$ss_rpat" | sed 's/^ //') $ss_cmds_read)\""
    fi
  fi
  set +f
  IFS="$ss_old_ifs"
  printf '%s' "$ss_out"
}

if [ "${1:-}" = "--check-names" ]; then
  check_list "${2:-}" && check_reader "${2:-}" && check_scripting "${2:-}" && check_streams "${2:-}"
  exit $?
fi

services="${CONSTELLATION_SERVICES:-}"
check_list "$services" || exit 1
check_reader "$services" || exit 1
check_scripting "$services" || exit 1
check_streams "$services" || exit 1
audit_reader="${AUDIT_STREAM_READER:-audit}"

# Examine each password before the script changes anything.
check_password VALKEY_ADMIN_PASSWORD "${VALKEY_ADMIN_PASSWORD:-}" || exit 1
check_no_whitespace VALKEY_ADMIN_PASSWORD "$VALKEY_ADMIN_PASSWORD" || exit 1
rest="$services,"
while [ -n "$services" ] && [ -n "$rest" ]; do
  name="${rest%%,*}"
  rest="${rest#*,}"
  upper=$(printf '%s' "$name" | tr '[:lower:]' '[:upper:]')
  pw=$(printenv "${upper}_VALKEY_PASSWORD" || true)
  check_password "${upper}_VALKEY_PASSWORD" "$pw" || exit 1
  check_no_whitespace "${upper}_VALKEY_PASSWORD" "$pw" || exit 1
done

# valkey-cli reads the admin password from this variable. The -a flag is not used.
export REDISCLI_AUTH="$VALKEY_ADMIN_PASSWORD"

# The commands go to valkey-cli through stdin, not as arguments.
cli() {
  printf '%s\n' "$1" | valkey-cli -h valkey
}

expect_ok() {
  if [ "$1" != "OK" ]; then
    echo "ERROR: valkey: unexpected reply: $1" >&2
    exit 1
  fi
}

# The ACL rule has the SHA-256 hash of the password, not the password. The rule is the
# ACL of the platform: own key prefix only, no admin or dangerous commands, no scripts,
# and no command that Valkey does not filter by key pattern (SCAN, RANDOMKEY, DBSIZE, MEMORY).
#
# Each user also gets the selectors for the event streams. They are the same as
# streams/valkey.ACLSelectors of platform-go v0.17.0. The stream prefix "events.stream:" has a ".".
# A service name cannot have a ".", so no root pattern "~<svc>:*" matches a stream key.
# The producer selector lets the service write and trim only its own stream. A consumer selector
# gives consumer group commands on the streams of the apps in EVENT_STREAM_CONSUMERS. A reader
# selector gives XRANGE and XINFO STREAM, with read-only keys, on the streams of the apps in
# EVENT_STREAM_READERS. The ACL cannot isolate consumer groups, because the group name is an
# argument. Thus only a service that must consume a stream gets consumer group commands on it.
#
# Each user also gets one selector to write audit entries. It is the same as
# AuditProducerSelectors(app) of platform-go v0.9.0. The user that AUDIT_STREAM_READER names
# also gets the selectors of AuditReaderSelectors() of v0.9.0. Only this user reads audit streams.
# The reader lists the set "audit.apps" with SSCAN, not SMEMBERS. No selector has +srem.
# No selector gives access to the old set audit.streams.
# A service in VALKEY_SCRIPTING_SERVICES also gets +eval +evalsha after -@scripting. Valkey checks
# each command and each key of a script against the ACL of the caller. A script cannot touch a key
# that the rule ~<svc>:* does not allow. The commands -function, SCRIPT, and FCALL stay refused.
# Each selector is in quotes, because valkey-cli splits the rule at spaces.
provision() {
  svc="$1"
  upper=$(printf '%s' "$svc" | tr '[:lower:]' '[:upper:]')
  pw=$(printenv "${upper}_VALKEY_PASSWORD" || true)
  hash=$(printf '%s' "$pw" | sha256sum | cut -d' ' -f1)
  audit_sel="\"(~audit.stream:$svc +xadd +xtrim)\""
  if [ "$svc" = "$audit_reader" ]; then
    audit_sel="$audit_sel \"(~audit.stream:* +xreadgroup +xack +xautoclaim +xpending +xinfo|groups +xinfo|stream +xinfo|consumers +xgroup|create +xgroup|createconsumer +xgroup|delconsumer +xrange)\" \"(~audit.apps +sscan)\""
  fi
  stream_sel=$(stream_selectors "$svc")
  script_perm=""
  case ",${VALKEY_SCRIPTING_SERVICES:-}," in
    *",$svc,"*) script_perm="+eval +evalsha" ;;
  esac
  reply=$(cli "ACL SETUSER $svc reset on #$hash ~$svc:* +@all -@admin -@dangerous -@scripting $script_perm -function -scan -randomkey -dbsize -memory $stream_sel $audit_sel")
  expect_ok "$reply"
  echo "valkey: provisioned $svc"
}

if [ -z "$services" ]; then
  echo "valkey: no services in CONSTELLATION_SERVICES"
else
  rest="$services,"
  while [ -n "$rest" ]; do
    name="${rest%%,*}"
    rest="${rest#*,}"
    provision "$name"
  done
fi

# Write the users to the ACL file in the valkey-data volume. The users stay after a restart.
# This also replaces an old ACL file that has the admin password in plain text.
reply=$(cli "ACL SAVE")
expect_ok "$reply"

# Register each service in the trusted set "audit.apps". Only the admin user writes this set.
# SADD is idempotent, so a second run gives the same result.
check_01() {
  case "$1" in
    0 | 1) ;;
    *)
      echo "ERROR: valkey: unexpected reply: $1" >&2
      exit 1
      ;;
  esac
}

if [ -n "$services" ]; then
  rest="$services,"
  while [ -n "$rest" ]; do
    name="${rest%%,*}"
    rest="${rest#*,}"
    reply=$(cli "SISMEMBER audit.apps $name")
    check_01 "$reply"
    if [ "$reply" = "0" ]; then
      reply=$(cli "SADD audit.apps $name")
      check_01 "$reply"
      echo "valkey: registered $name"
    fi
  done
fi

# Delete the names that are not in the service list. The script deletes no ACL user and no stream.
reply=$(cli "TYPE audit.apps")
case "$reply" in
  none) ;;
  set)
    members=$(cli "SMEMBERS audit.apps")
    old_ifs="$IFS"
    IFS='
'
    # Turn off pathname globbing. A member such as "*" must not expand to file names.
    set -f
    for member in $members; do
      [ -n "$member" ] || continue
      if ! check_name "$member"; then
        echo "WARNING: valkey: audit.apps has a bad name, not deleted" >&2
        continue
      fi
      case ",$services," in
        *",$member,"*) continue ;;
      esac
      reply=$(cli "SREM audit.apps $member")
      check_01 "$reply"
      if [ "$reply" = "1" ]; then
        echo "valkey: unregistered $member"
      fi
    done
    set +f
    IFS="$old_ifs"
    ;;
  *)
    echo "ERROR: valkey: unexpected reply: $reply" >&2
    exit 1
    ;;
esac
