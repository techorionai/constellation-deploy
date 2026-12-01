#!/usr/bin/env bash
# Add a public client (a browser app that uses the login with PKCE) to the identity clients file.
#
# Usage:
#   bash scripts/new-public-client.sh [--clients-file FILE] <id> <app> <base-url>
#
# The base URL is the public base URL of the app, for example http://localhost:8081.
# The entry has the redirect URI <base-url>/auth/callback and the post-logout URI <base-url>/.
# The rules of the clients file are in scripts/lib/clients-file.sh. The script makes no key.
# The default clients file is ./secrets/identity-clients.yaml.
# The script does not read .env and does not use sudo.
set -euo pipefail

# The C locale makes the ranges a-z in the checks match lowercase letters only.
export LC_ALL=C

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$script_dir/lib/clients-file.sh"

clients_file="./secrets/identity-clients.yaml"
tmp_clients=""

die() {
  echo "ERROR: $*" >&2
  exit 1
}

usage() {
  echo "Usage: bash scripts/new-public-client.sh [--clients-file FILE] <id> <app> <base-url>" >&2
  exit 2
}

cleanup() {
  if [ -n "$tmp_clients" ]; then
    rm -f "$tmp_clients"
  fi
}
trap cleanup EXIT

while [ "$#" -gt 0 ]; do
  case "$1" in
    --clients-file) [ "$#" -ge 2 ] || usage; clients_file="$2"; shift 2 ;;
    --) shift; break ;;
    -*) usage ;;
    *) break ;;
  esac
done
[ "$#" -eq 3 ] || usage
id="$1"
app="$2"
base_url="$3"

# Check all input before the script changes anything.
[[ "$id" =~ ^[a-z0-9][a-z0-9_-]{0,63}$ ]] || die "bad client ID: $id"
[[ "$app" =~ ^[a-z][a-z0-9_]{0,31}$ ]] || die "bad app name: $app"
# The rule of HELPDESK_PUBLIC_BASE_URL: http or https, a host, an optional port, no path, no
# slash at the end, no query, no fragment, and no user info.
label='[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?'
[[ "$base_url" =~ ^(http|https)://(\[::1\]|$label(\.$label)*)(:[0-9]{1,5})?$ ]]   || die "bad base URL: $base_url. It must be http or https, with a host and no path, no slash at the end, no query, and no user info."
if [[ "$base_url" =~ :([0-9]+)$ ]]; then
  port="${BASH_REMATCH[1]}"
  { [ "$((10#$port))" -ge 1 ] && [ "$((10#$port))" -le 65535 ]; } || die "bad port in the base URL: $base_url. The port must be from 1 to 65535."
fi
scheme="${base_url%%://*}"
if [ "$scheme" = http ]; then
  host="${base_url#http://}"
  case "$host" in
    localhost | localhost:* | 127.0.0.1 | 127.0.0.1:* | '[::1]' | '[::1]:'*) ;;
    *) die "an http base URL is allowed for localhost, 127.0.0.1, and [::1] only: $base_url" ;;
  esac
fi

# A loopback client is for local use only. In production, the clients file must not keep it.
case "${base_url#*://}" in
  localhost | localhost:* | 127.0.0.1 | 127.0.0.1:* | '[::1]' | '[::1]:'*)
    echo "WARNING: $base_url is a loopback address. Use this client for local use only." >&2
    echo "WARNING: If the public base URL changes, replace the entry $id and restart identity." >&2
    ;;
esac

clients_file_examine "$clients_file"
if clients_file_has_id "$clients_file" "$id"; then
  die "the clients file has the client $id already."
fi

entry="  - id: $id
    app: $app
    type: public
    name: $app UI
    redirect_uris:
      - $base_url/auth/callback
    post_logout_redirect_uris:
      - $base_url/"
clients_file_prepare "$clients_file" "$entry"
mv "$tmp_clients" "$clients_file" || die "could not write the clients file $clients_file."
tmp_clients=""

echo "Clients file: $clients_file"
echo "Redirect URI: $base_url/auth/callback"
echo "Next step: restart identity. It reads the clients file only at the start."
