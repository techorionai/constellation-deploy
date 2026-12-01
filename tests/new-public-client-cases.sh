#!/usr/bin/env bash
# Tests of scripts/new-public-client.sh (U1 to U9). The tests need no Docker.
# Each case runs the script in a new temporary folder outside the repository.
set -u
export LC_ALL=C

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$repo_root/scripts/new-public-client.sh"
failed=0
work=""

# shellcheck disable=SC2329
cleanup() {
  if [ -n "$work" ]; then
    chmod -R u+w "$work" 2>/dev/null
    rm -rf "$work"
  fi
}
trap cleanup EXIT
work="$(mktemp -d)"

pass() { echo "ok: $1"; }
fail() { echo "FAIL: $1: $2"; failed=1; }

# Run the script in the folder $1 with the remaining arguments. Use the umask 000.
run() {
  local dir="$1"
  shift
  (umask 000 && cd "$dir" && bash "$script" "$@") 2>&1
}

fresh() {
  mktemp -d "$work/case.XXXXXX"
}

mode_of() {
  stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"
}

entry_text() {
  printf '  - id: %s\n    app: %s\n    type: public\n    name: %s UI\n    redirect_uris:\n      - %s/auth/callback\n    post_logout_redirect_uris:\n      - %s/\n' \
    "$1" "$2" "$2" "$3" "$3"
}

url=http://localhost:8081

# U1: no clients file. The file has the header and the entry. Mode 0644.
d="$(fresh)"
out="$(run "$d" --clients-file c.yaml helpdesk-ui helpdesk "$url")" || fail "U1" "$out"
want="$(printf 'clients:\n'; entry_text helpdesk-ui helpdesk "$url")"
if [ "$(cat "$d/c.yaml")" = "$want" ]; then pass "U1: entry"; else fail "U1: entry" "$(cat "$d/c.yaml")"; fi
if [ "$(mode_of "$d/c.yaml")" = "644" ]; then pass "U1: mode"; else fail "U1: mode" "$(mode_of "$d/c.yaml")"; fi
d="$(fresh)"
mkdir "$d/secrets"
out="$(run "$d" helpdesk-ui helpdesk "$url")" || fail "U1: default file" "$out"
if [ -f "$d/secrets/identity-clients.yaml" ]; then pass "U1: default file"; else fail "U1: default file" "no file"; fi

# U2: the file "clients: []".
d="$(fresh)"
echo 'clients: []' > "$d/c.yaml"
out="$(run "$d" --clients-file c.yaml helpdesk-ui helpdesk "$url")" || fail "U2" "$out"
want="$(printf 'clients:\n'; entry_text helpdesk-ui helpdesk "$url")"
if [ "$(cat "$d/c.yaml")" = "$want" ]; then pass "U2"; else fail "U2" "$(cat "$d/c.yaml")"; fi

# U3: a file with a service client. The service client stays. The new entry follows it.
d="$(fresh)"
printf 'clients:\n  - id: events\n    app: events\n    name: events\n    roles: []\n' > "$d/c.yaml"
before="$(cat "$d/c.yaml")"
out="$(run "$d" --clients-file c.yaml helpdesk-ui helpdesk "$url")" || fail "U3" "$out"
want="$before
$(entry_text helpdesk-ui helpdesk "$url")"
if [ "$(cat "$d/c.yaml")" = "$want" ]; then pass "U3"; else fail "U3" "$(cat "$d/c.yaml")"; fi

# U4: an ID that exists. The exit code is not 0. The file does not change.
before="$(cat "$d/c.yaml")"
if ! run "$d" --clients-file c.yaml helpdesk-ui helpdesk "$url" >/dev/null && [ "$(cat "$d/c.yaml")" = "$before" ]; then
  pass "U4"
else
  fail "U4" "the script accepted the ID or changed the file"
fi

# U5: a flow list in the file.
d="$(fresh)"
printf 'clients: [{id: a}]\n' > "$d/c.yaml"
before="$(cat "$d/c.yaml")"
if ! run "$d" --clients-file c.yaml helpdesk-ui helpdesk "$url" >/dev/null && [ "$(cat "$d/c.yaml")" = "$before" ]; then
  pass "U5"
else
  fail "U5" "the script accepted the form or changed the file"
fi

# U6: bad base URLs. The exit code is not 0. The file does not change.
d="$(fresh)"
echo 'clients: []' > "$d/c.yaml"
ok=1
for bad in http://helpdesk.example.com https://h.example.com/ https://h.example.com/x https://u@h.example.com \
  ftp://h.example.com "https://h.example.com?x=1" "https://h.example.com#x" "" "localhost:8081"   http://localhost.example.com http://127.0.0.1.evil.com http://localhost:0 http://localhost:99999   https://h.example.com:0 https://h.example.com:65536 https://a..b https://.a.com https://a.com. https://-a.com; do
  if run "$d" --clients-file c.yaml helpdesk-ui helpdesk "$bad" >/dev/null; then
    ok=0
    echo "accepted: $bad"
  fi
done
if [ "$ok" -eq 1 ] && [ "$(cat "$d/c.yaml")" = "clients: []" ]; then pass "U6"; else fail "U6" "a bad URL was accepted or the file changed"; fi

# U7: a port, an https URL, and the loopback hosts.
d="$(fresh)"
out="$(run "$d" --clients-file c.yaml helpdesk-ui helpdesk https://helpdesk.example.com:8443)" || fail "U7" "$out"
if grep -qxF '      - https://helpdesk.example.com:8443/auth/callback' "$d/c.yaml"; then pass "U7"; else fail "U7" "$(cat "$d/c.yaml")"; fi
for good in http://127.0.0.1:8081 'http://[::1]:8081' http://localhost; do
  d="$(fresh)"
  run "$d" --clients-file c.yaml helpdesk-ui helpdesk "$good" >/dev/null || fail "U7: $good" "refused"
  if grep -qxF "      - $good/auth/callback" "$d/c.yaml"; then pass "U7: $good"; else fail "U7: $good" "$(cat "$d/c.yaml")"; fi
done
# The port limits 1 and 65535 are valid.
for good in https://h.example.com:1 https://h.example.com:65535; do
  d="$(fresh)"
  run "$d" --clients-file c.yaml helpdesk-ui helpdesk "$good" >/dev/null || fail "U7: $good" "refused"
done
# R9: a loopback URL gives a warning. An https host gives none.
d="$(fresh)"
out="$(run "$d" --clients-file c.yaml helpdesk-ui helpdesk http://localhost:8081)"
if printf '%s' "$out" | grep -q 'WARNING.*loopback'; then pass "U7: loopback warning"; else fail "U7: loopback warning" "$out"; fi
d="$(fresh)"
out="$(run "$d" --clients-file c.yaml helpdesk-ui helpdesk https://h.example.com)"
if printf '%s' "$out" | grep -q WARNING; then fail "U7: no warning" "$out"; else pass "U7: no warning"; fi

# U8: a bad ID and a bad app.
d="$(fresh)"
ok=1
if run "$d" --clients-file c.yaml 'Helpdesk UI' helpdesk "$url" >/dev/null; then ok=0; fi
if run "$d" --clients-file c.yaml helpdesk-ui 'help-desk!' "$url" >/dev/null; then ok=0; fi
if [ "$ok" -eq 1 ] && [ ! -e "$d/c.yaml" ]; then pass "U8"; else fail "U8" "a bad name was accepted"; fi

# U9: missing arguments and an unknown option. The usage text and the exit code 2.
d="$(fresh)"
for args in "" "a b" "--bad a b c" "a b c d"; do
  # shellcheck disable=SC2086
  out="$(run "$d" $args)"
  code=$?
  if [ "$code" -eq 2 ] && printf '%s' "$out" | grep -q '^Usage:'; then pass "U9: '$args'"; else fail "U9: '$args'" "code $code: $out"; fi
done

exit "$failed"
