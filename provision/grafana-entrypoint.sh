#!/bin/sh
# Entrypoint of the grafana service.
# Reject a weak admin password or secret key before Grafana starts. Read the intake token of the
# pager from its secret file into PAGER_GRAFANA_TOKEN for the provisioned contact point.
set -eu

# shellcheck source=/dev/null
. "$(dirname "$0")/check-password.sh"

check_password GRAFANA_ADMIN_PASSWORD "${GF_SECURITY_ADMIN_PASSWORD:-}" || exit 1
check_password GRAFANA_SECRET_KEY "${GF_SECURITY_SECRET_KEY:-}" || exit 1

# GRAFANA_RUN_SCRIPT and PAGER_GRAFANA_TOKEN_FILE_PATH exist for the tests in tests/check-compose-cases.sh.
# The token file has the token. The file can end with one LF or one CRLF. Delete this one line
# end, as the pager import command does. The messages name the file and never show the value.
token_file="${PAGER_GRAFANA_TOKEN_FILE_PATH:-/run/secrets/pager_grafana_token}"
if [ ! -f "$token_file" ] || [ ! -r "$token_file" ]; then
  echo "error: the token file $token_file is missing or not readable" >&2
  exit 1
fi
token="$(cat "$token_file")"
token="${token%"$(printf '\r')"}"
if [ -z "$token" ]; then
  echo "error: the token file $token_file is empty" >&2
  exit 1
fi
if ! printf '%s' "$token" | grep -Eq '^pgi_[A-Za-z0-9_-]{43}$'; then
  echo "error: the token in $token_file does not match the form pgi_ and 43 characters of A-Z, a-z, 0-9, - and _" >&2
  exit 1
fi
PAGER_GRAFANA_TOKEN="$token"
export PAGER_GRAFANA_TOKEN

exec "${GRAFANA_RUN_SCRIPT:-/run.sh}" "$@"
