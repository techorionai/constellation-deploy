#!/usr/bin/env bash
# Token and HTTP helpers of scripts/dev.sh. The script dev.sh loads this file with "source". It does not run alone.
# The helpers are copies of the helpers of scripts/smoke-test.sh with two parameters.
#
# The caller must define:
#   - the function dc: it runs "docker compose" for the dev environment.
#   - the variable dev_secrets_dir: the folder with the key files of the clients.
#   - the variable dev_issuer: the value of IDENTITY_ISSUER.

# shellcheck disable=SC2154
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
# Arguments: host, port, method, path, bearer token (can be empty), content type, body.
net_http() {
  local host="$1" port="$2" method="$3" path="$4" token="$5" ctype="$6" body="${7:-}" auth=""
  if [ -n "$token" ]; then
    auth="Authorization: Bearer $token"$'\r\n'
  fi
  printf '%s %s HTTP/1.0\r\nHost: %s:%s\r\n%sContent-Type: %s\r\nContent-Length: %s\r\n\r\n%s' \
    "$method" "$path" "$host" "$port" "$auth" "$ctype" "${#body}" "$body" |
    dc exec -T postgres sh -c "(cat; sleep 2) | nc -w 5 $host $port" 2>&1 | tr -d '\r' || true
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
# $dev_secrets_dir/<client>-client-key.pem and the key ID is <client>-1. The assertion has the audience
# $dev_issuer. The output is the access token. If the status is not 200, the output is the status and
# the error code, and the return code is 1. The output never has a key.
client_token() {
  local client="$1" audience="$2" scopes="$3" keyfile kid header claims input sig now jti form out status
  kid="$client-1"
  now="$(date +%s)"
  jti="$(openssl rand -hex 16)"
  header="$(printf '{"alg":"ES256","typ":"JWT","kid":"%s"}' "$kid" | b64url)"
  claims="$(printf '{"iss":"%s","sub":"%s","aud":"%s","jti":"%s","iat":%s,"exp":%s}' \
    "$client" "$client" "$dev_issuer" "$jti" "$now" "$((now + 240))" | b64url)"
  input="$header.$claims"
  # The openssl of Git Bash on Windows is a native build. It needs a Windows path.
  keyfile="$dev_secrets_dir/$client-client-key.pem"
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
