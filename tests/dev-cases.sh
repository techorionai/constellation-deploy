#!/usr/bin/env bash
# Unit cases of scripts/dev.sh and compose.dev.yaml (plan 042, U1 to U15).
#
# The cases run the file generation (the command "init") in temporary copies of the repository. No stack starts.
# A docker stub on PATH handles only "docker run ... keygen" and passes all other calls to the real docker.
# The cases U2, U8, and U11 need the real docker (docker compose config and docker ps). They need no running stack.
set -u
export LC_ALL=C

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
failed=0
work=""
listener_pid=""
real_docker="$(command -v docker || true)"

# shellcheck disable=SC2329
cleanup() {
  if [ -n "$listener_pid" ]; then
    kill "$listener_pid" 2>/dev/null
  fi
  if [ -n "$work" ]; then
    chmod -R u+w "$work" 2>/dev/null
    rm -rf "$work"
  fi
}
trap cleanup EXIT
work="$(mktemp -d)"

pass() { echo "ok: $1"; }
fail() { echo "FAIL: $1: $2"; failed=1; }

# The docker stub. It writes a fake age key and prints a fake recipient for "docker run ... keygen".
mkdir -p "$work/stub"
cat > "$work/stub/docker" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = "run" ]; then
  keygen=0
  mount=""
  prev=""
  for arg in "$@"; do
    [ "$arg" = "keygen" ] && keygen=1
    [ "$prev" = "-v" ] && mount="$arg"
    prev="$arg"
  done
  if [ "$keygen" -eq 1 ]; then
    host="${mount%:/out}"
    printf 'AGE-SECRET-KEY-STUB\n' > "$host/backup.agekey"
    printf 'Public key: age1stubstubstubstubstubstubstubstubstubstubstubstubstubstubstub00\n'
    exit 0
  fi
fi
exec "$DEV_CASES_REAL_DOCKER" "$@"
STUB
chmod +x "$work/stub/docker"
export DEV_CASES_REAL_DOCKER="$real_docker"

# A temporary git repository with a copy of the repository files. The files are committed, so that git status
# shows each new file.
new_repo() {
  local dir
  dir="$(mktemp -d "$work/repo.XXXXXX")"
  (cd "$repo_root" && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | tar xf - -C "$dir"
  (
    cd "$dir" &&
      git init -q . &&
      git add -A &&
      git -c user.name=test -c user.email=test@example.com commit -q -m base
  ) >/dev/null 2>&1
  echo "$dir"
}

# Run scripts/dev.sh in a repository copy with the docker stub. Arguments: the folder, then the arguments of dev.sh.
dev() {
  local dir="$1"
  shift
  (cd "$dir" && PATH="$work/stub:$PATH" bash scripts/dev.sh "$@")
}

# The checksums of all files in .dev/ of a folder.
sums() {
  (cd "$1" && find .dev -type f -exec md5sum {} + | sort)
}

mode_of() {
  stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"
}

# A value of .dev/.env.dev. Arguments: the folder, the name.
envv() {
  grep -E "^$2=" "$1/.dev/.env.dev" | head -n 1 | cut -d= -f2-
}

# On Windows, Git Bash does not enforce the file modes.
modes_work=1
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) modes_work=0 ;;
esac

if [ -z "$real_docker" ]; then
  fail "setup" "docker is not installed. The cases U2, U8, and U11 need it"
fi

# One repository for the first generation. Its output goes to $work/first.out.
repo_a="$(new_repo)"
dev "$repo_a" init > "$work/first.out" 2>&1
first_code=$?

# U1: each generated path is ignored by git.
u_ok=1
[ "$first_code" -eq 0 ] || { fail "U1" "the first generation gave exit code $first_code: $(tail -n 5 "$work/first.out")"; u_ok=0; }
while IFS= read -r path; do
  (cd "$repo_a" && git check-ignore -q "$path") || { fail "U1" "$path is not ignored by git"; u_ok=0; }
done < <(cd "$repo_a" && find .dev -type f)
if [ -n "$(cd "$repo_a" && git status --porcelain)" ]; then
  fail "U1" "git status shows a new file: $(cd "$repo_a" && git status --porcelain | head -n 3)"
  u_ok=0
fi
[ "$u_ok" -eq 1 ] && pass "U1: the generated files are ignored by git"

# U2: check 21 passes. A compose.dev.yaml with another database path fails.
u_ok=1
out="$(cd "$repo_root" && bash scripts/check-compose.sh 2>&1)" || { fail "U2" "check-compose.sh fails: $out"; u_ok=0; }
repo_b="$(new_repo)"
sed -i.bak 's|/data/mailpit.db|/data/other.db|' "$repo_b/compose.dev.yaml"
rm -f "$repo_b/compose.dev.yaml.bak"
out="$(cd "$repo_b" && bash scripts/check-compose.sh . 2>&1)" && { fail "U2" "no failure for another MP_DATABASE"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'ERROR: compose-dev' || { fail "U2" "no compose-dev error for another MP_DATABASE: $out"; u_ok=0; }
repo_b="$(new_repo)"
sed -i.bak 's|mailpit-data:/data|mailpit-other:/data|;s|^  mailpit-data:|  mailpit-other:|' "$repo_b/compose.dev.yaml"
rm -f "$repo_b/compose.dev.yaml.bak"
out="$(cd "$repo_b" && bash scripts/check-compose.sh . 2>&1)" && { fail "U2" "no failure for another volume name"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'ERROR: compose-dev' || { fail "U2" "no compose-dev error for another volume name: $out"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U2: check 21 examines compose.dev.yaml"

# U3: the env file has random passwords.
u_ok=1
[ -f "$repo_a/.dev/.env.dev" ] || { fail "U3" ".dev/.env.dev does not exist"; u_ok=0; }
if [ "$modes_work" -eq 1 ] && [ "$(mode_of "$repo_a/.dev/.env.dev")" != "600" ]; then
  fail "U3" ".dev/.env.dev has the mode $(mode_of "$repo_a/.dev/.env.dev"), not 600"
  u_ok=0
fi
count=0
while IFS= read -r name; do
  count=$((count + 1))
  value="$(envv "$repo_a" "$name")"
  [[ "$value" =~ ^[0-9a-f]{48}$ ]] || { fail "U3" "$name is not 48 hex characters"; u_ok=0; }
  if grep -q "^${name}_URLENCODED=" "$repo_a/.dev/.env.dev" && [ "$(envv "$repo_a" "${name}_URLENCODED")" != "$value" ]; then
    fail "U3" "${name}_URLENCODED is not equal to $name"
    u_ok=0
  fi
done < <(grep -oE '^([A-Z_]*PASSWORD|GRAFANA_SECRET_KEY)=' "$repo_a/.dev/.env.dev" | tr -d '=')
[ "$count" -ge 10 ] || { fail "U3" "only $count password variables"; u_ok=0; }
if grep -qE '^[A-Z_]*(PASSWORD|GRAFANA_SECRET_KEY)(_URLENCODED)?=change-me' "$repo_a/.dev/.env.dev"; then
  fail "U3" "a password is still change-me"
  u_ok=0
fi
[ "$u_ok" -eq 1 ] && pass "U3: the env file has random passwords with mode 0600"

# U4: ports and URLs.
u_ok=1
for pair in IDENTITY_PORT=18080 HELPDESK_PORT=18081 GRAFANA_PORT=13000 MAILPIT_PORT=18025 \
  IDENTITY_ISSUER=http://localhost:18080 HELPDESK_PUBLIC_BASE_URL=http://localhost:18081 COMPOSE_PROFILES=mailpit \
  EMAIL_SMTP_HOST=mailpit EMAIL_SMTP_PORT=1025 EMAIL_SMTP_TLS=none EMAIL_SMTP_ALLOW_INSECURE=true \
  HELPDESK_WEBFORM_KEY_FILE=./.dev/secrets/helpdesk-webform-key DEV_ONCALL_EMAIL=oncall@example.com; do
  [ "$(envv "$repo_a" "${pair%%=*}")" = "${pair#*=}" ] || { fail "U4" "${pair%%=*} is not ${pair#*=}: '$(envv "$repo_a" "${pair%%=*}")'"; u_ok=0; }
done
[ "$u_ok" -eq 1 ] && pass "U4: ports, URLs, and SMTP values"

# U5: the secrets.
u_ok=1
for name in identity events email pager; do
  [ -s "$repo_a/.dev/secrets/$name-master-key" ] || { fail "U5" "no master key of $name"; u_ok=0; }
done
for name in events audit helpdesk email pager dev_pager_admin; do
  [ -s "$repo_a/.dev/secrets/$name-client-key.pem" ] || { fail "U5" "no client key of $name"; u_ok=0; }
done
token="$(cat "$repo_a/.dev/secrets/pager-grafana-token" 2>/dev/null)"
[[ "$token" =~ ^pgi_[A-Za-z0-9_-]{43}$ ]] || { fail "U5" "the Grafana token has a wrong form"; u_ok=0; }
[ -s "$repo_a/.dev/secrets/helpdesk-webform-key" ] || { fail "U5" "no web form key"; u_ok=0; }
[ -s "$repo_a/.dev/backup-keys/backup.agekey" ] || { fail "U5" "no age key"; u_ok=0; }
case "$(envv "$repo_a" BACKUP_AGE_RECIPIENT)" in
  age1*) ;;
  *) fail "U5" "BACKUP_AGE_RECIPIENT has no age recipient"; u_ok=0 ;;
esac
clients="$repo_a/.dev/secrets/identity-clients.yaml"
client_roles() {
  awk -v id="$1" '$0 == "  - id: " id { on = 1; next } on && /^  - id:/ { on = 0 } on && /roles:/ { sub(/^ *roles: */, ""); print }' "$clients"
}
for pair in "events|[]" "audit|[]" "helpdesk|[events:producer, email:sender, email:inbound_reader]" \
  "email|[events:producer]" "pager|[events:producer, email:sender]" "dev_pager_admin|[pager:admin]"; do
  roles="$(client_roles "${pair%%|*}")"
  [ "$roles" = "${pair#*|}" ] || { fail "U5" "the roles of ${pair%%|*} are '$roles', not '${pair#*|}'"; u_ok=0; }
done
grep -q '^  - id: helpdesk-ui$' "$clients" || { fail "U5" "no client helpdesk-ui"; u_ok=0; }
grep -q 'http://localhost:18081/auth/callback' "$clients" || { fail "U5" "helpdesk-ui has no redirect URI of the helpdesk port"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U5: the secrets and the clients exist"

# U6: a second generation changes no file and calls no client script.
u_ok=1
before="$(sums "$repo_a")"
out="$(dev "$repo_a" init 2>&1)" || { fail "U6" "the second generation failed: $out"; u_ok=0; }
[ "$(sums "$repo_a")" = "$before" ] || { fail "U6" "a file changed"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'made' && { fail "U6" "the second generation made something: $out"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U6: a second generation changes no file"

# U7: a client with an entry and no key file stops the generation.
u_ok=1
repo_c="$(new_repo)"
dev "$repo_c" init >/dev/null 2>&1
rm -f "$repo_c/.dev/secrets/events-client-key.pem"
before="$(sums "$repo_c")"
out="$(dev "$repo_c" init 2>&1)"
code=$?
[ "$code" -eq 1 ] || { fail "U7" "the exit code is $code, not 1"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'events' || { fail "U7" "the message does not name the client: $out"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'events-client-key.pem' || { fail "U7" "the message does not name the file: $out"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'has no key file' || { fail "U7" "the message does not say has no key file: $out"; u_ok=0; }
[ "$(sums "$repo_c")" = "$before" ] || { fail "U7" "a file changed"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U7: a client with one missing part stops the generation"

# U14: a key file with no entry stops the generation.
u_ok=1
repo_d="$(new_repo)"
dev "$repo_d" init >/dev/null 2>&1
awk '$0 == "  - id: pager" { skip = 1; next } skip && /^  - id:/ { skip = 0 } !skip { print }' \
  "$repo_d/.dev/secrets/identity-clients.yaml" > "$work/clients.new"
cp "$work/clients.new" "$repo_d/.dev/secrets/identity-clients.yaml"
before="$(sums "$repo_d")"
out="$(dev "$repo_d" init 2>&1)"
code=$?
[ "$code" -eq 1 ] || { fail "U14" "the exit code is $code, not 1"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'pager' || { fail "U14" "the message does not name pager: $out"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'clients file' || { fail "U14" "the message does not name the clients file: $out"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'has no entry' || { fail "U14" "the message does not say has no entry: $out"; u_ok=0; }
[ "$(sums "$repo_d")" = "$before" ] || { fail "U14" "a file changed"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U14: a key file with no entry stops the generation"

# U8: the shell variable IDENTITY_PORT does not change the published port.
u_ok=1
out="$(cd "$repo_a" && IDENTITY_PORT=9999 PATH="$work/stub:$PATH" bash scripts/dev.sh compose config 2>&1)" ||
  { fail "U8" "compose config failed: $(printf '%s\n' "$out" | head -n 5)"; u_ok=0; }
printf '%s\n' "$out" | grep -q 'published: "18080"' || { fail "U8" "identity is not published on 18080"; u_ok=0; }
printf '%s\n' "$out" | grep -Eq '^[[:space:]]*(published|target):[[:space:]]*"?9999"?[[:space:]]*$' && { fail "U8" "a port line has the value 9999"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U8: the env file has priority over the shell"

# U9: usage text and exit code 2.
u_ok=1
for args in "" "bogus"; do
  # shellcheck disable=SC2086
  out="$(dev "$repo_a" $args 2>&1)"
  code=$?
  [ "$code" -eq 2 ] || { fail "U9" "the exit code of '$args' is $code, not 2"; u_ok=0; }
  printf '%s\n' "$out" | grep -q '^Usage:' || { fail "U9" "no usage text for '$args'"; u_ok=0; }
done
[ "$u_ok" -eq 1 ] && pass "U9: no command and an unknown command give usage and exit code 2"

# U10: the output of the first generation has no secret value.
u_ok=1
while IFS= read -r value; do
  [ "${#value}" -ge 8 ] || continue
  grep -qF -- "$value" "$work/first.out" && { fail "U10" "the output has a secret value"; u_ok=0; }
done < <(grep -E '^[A-Z_]*(PASSWORD|SECRET|KEY)[A-Z_]*=' "$repo_a/.dev/.env.dev" | cut -d= -f2- | grep -vE '^(\./|[a-z])' )
for file in "$repo_a"/.dev/secrets/*-master-key "$repo_a"/.dev/secrets/helpdesk-webform-key "$repo_a"/.dev/secrets/pager-grafana-token; do
  value="$(tr -d '\r\n' < "$file")"
  grep -qF -- "$value" "$work/first.out" && { fail "U10" "the output has the content of $(basename "$file")"; u_ok=0; }
done
grep -q 'PRIVATE KEY' "$work/first.out" && { fail "U10" "the output has a private key"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U10: the output has no secret"

# U11: a host port in use stops "up" before docker compose up.
u_ok=1
python_cmd=""
for candidate in python3 python; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import socket' >/dev/null 2>&1; then
    python_cmd="$candidate"
    break
  fi
done
port=""
if [ -z "$python_cmd" ]; then
  fail "U11" "python is not installed. The case needs a test listener"
  u_ok=0
else
  "$python_cmd" -c '
import socket, time
s = socket.socket()
s.bind(("127.0.0.1", 0))
s.listen(5)
print(s.getsockname()[1], flush=True)
time.sleep(120)
' > "$work/listener.port" 2>/dev/null &
  listener_pid=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ -s "$work/listener.port" ] && break
    sleep 1
  done
  port="$(tr -d '\r\n' < "$work/listener.port")"
  # Do not start a stack when the test listener does not work.
  if ! [[ "$port" =~ ^[0-9]+$ ]] || ! (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
    fail "U11" "the test listener does not work (port '$port')"
    u_ok=0
    port=""
  fi
fi
if [ -n "$port" ]; then
  repo_e="$(new_repo)"
  out="$(cd "$repo_e" && DEV_PROJECT=constellation-dev-unit DEV_IDENTITY_PORT="$port" PATH="$work/stub:$PATH" bash scripts/dev.sh up 2>&1)"
  code=$?
  [ "$code" -eq 1 ] || { fail "U11" "the exit code is $code, not 1"; u_ok=0; }
  printf '%s\n' "$out" | grep -q 'IDENTITY_PORT' || { fail "U11" "the message does not name IDENTITY_PORT: $(printf '%s\n' "$out" | tail -n 3)"; u_ok=0; }
  if [ -n "$("$real_docker" ps -aq --filter "label=com.docker.compose.project=constellation-dev-unit")" ]; then
    fail "U11" "a container of the project exists"
    u_ok=0
  fi
fi
if [ -n "$listener_pid" ]; then
  kill "$listener_pid" 2>/dev/null
  wait "$listener_pid" 2>/dev/null
  listener_pid=""
fi
[ "$u_ok" -eq 1 ] && pass "U11: a port in use stops up before docker compose up"

# U12: down --purge with the answer no removes nothing.
u_ok=1
out="$(printf 'no\n' | dev "$repo_a" down --purge 2>&1)"
code=$?
[ "$code" -eq 1 ] || { fail "U12" "the exit code is $code, not 1: $out"; u_ok=0; }
[ -f "$repo_a/.dev/.env.dev" ] || { fail "U12" ".dev/ was removed"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U12: down --purge needs a yes"

# Print the heading of each section of a page that has a "compose exec" line and no "Git Bash" note in the same section.
exec_sections_without_note() {
  tr -d '\r' < "$1" | awk '
    function flush() { if (has_exec && !has_note) print heading }
    /^## / { flush(); heading = $0; has_exec = 0; has_note = 0; next }
    /compose exec/ { has_exec = 1 }
    /Git Bash/ { has_note = 1 }
    END { flush() }'
}

# U13: the page docs/dev.md is linked and each exec block has the Git Bash note. The structural checks of all pages
# (036-U2, 036-U5, 037-U4, 037-U7, 037-U8) run in tests/check-compose-cases.sh and read docs/dev.md as well.
u_ok=1
page="$repo_root/docs/dev.md"
[ -f "$page" ] || { fail "U13" "docs/dev.md does not exist"; u_ok=0; }
if [ -f "$page" ]; then
  for linker in docs/compose.md docs/tests.md README.md; do
    tr -d '\r' < "$repo_root/$linker" | grep -qE '\]\((docs/)?dev\.md' || { fail "U13" "$linker has no link to dev.md"; u_ok=0; }
  done
  tr -d '\r' < "$page" | grep -q 'dev.sh compose exec' || { fail "U13" "docs/dev.md has no dev.sh compose exec block"; u_ok=0; }
  missing="$(exec_sections_without_note "$page")"
  [ -z "$missing" ] || { fail "U13" "a section with an exec block has no Git Bash note: $missing"; u_ok=0; }
  # Negative fixture: a page with an exec block and no Git Bash note must fail.
  # shellcheck disable=SC2016
  printf '## Contents\n\n## Run\n\n```sh\nbash scripts/dev.sh compose exec identity /identity setup-link\n```\n\n## Other\n\nGit Bash note.\n' > "$work/fixture.md"
  [ "$(exec_sections_without_note "$work/fixture.md")" = "## Run" ] || { fail "U13" "the negative fixture is not found"; u_ok=0; }
  tr -d '\r' < "$page" | grep -qE '^## Contents$' || { fail "U13" "docs/dev.md has no Contents section"; u_ok=0; }
  if tr -d '\r' < "$page" | grep -qE '^[[:space:]]*(docker compose exec|identity |/identity )'; then
    fail "U13" "docs/dev.md has a bare service command"
    u_ok=0
  fi
fi
[ "$u_ok" -eq 1 ] && pass "U13: docs/dev.md is linked and has the command forms"

# U15: the port overrides apply to the first generation only.
u_ok=1
repo_f="$(new_repo)"
out="$(cd "$repo_f" && DEV_IDENTITY_PORT=28080 DEV_MAILPIT_PORT=28025 PATH="$work/stub:$PATH" bash scripts/dev.sh init 2>&1)" ||
  { fail "U15" "the generation with the overrides failed: $out"; u_ok=0; }
for pair in IDENTITY_PORT=28080 IDENTITY_ISSUER=http://localhost:28080 MAILPIT_PORT=28025 HELPDESK_PORT=18081 GRAFANA_PORT=13000 \
  HELPDESK_PUBLIC_BASE_URL=http://localhost:18081; do
  [ "$(envv "$repo_f" "${pair%%=*}")" = "${pair#*=}" ] || { fail "U15" "${pair%%=*} is not ${pair#*=}"; u_ok=0; }
done
before="$(sums "$repo_f")"
(cd "$repo_f" && DEV_IDENTITY_PORT=38080 PATH="$work/stub:$PATH" bash scripts/dev.sh init) >/dev/null 2>&1
[ "$(sums "$repo_f")" = "$before" ] || { fail "U15" "the second generation with another override changed a file"; u_ok=0; }
repo_g="$(new_repo)"
(cd "$repo_g" && DEV_IDENTITY_PORT=abc PATH="$work/stub:$PATH" bash scripts/dev.sh init) >/dev/null 2>&1
code=$?
[ "$code" -eq 2 ] || { fail "U15" "the exit code for DEV_IDENTITY_PORT=abc is $code, not 2"; u_ok=0; }
[ -e "$repo_g/.dev" ] && { fail "U15" "a bad port made files"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U15: the port overrides apply to the first generation only"

# U16: a BIND variable in the shell does not change the bind address.
u_ok=1
repo_h="$(new_repo)"
out="$(cd "$repo_h" && MAILPIT_BIND=0.0.0.0 GRAFANA_BIND=0.0.0.0 IDENTITY_BIND=0.0.0.0 HELPDESK_BIND=0.0.0.0 PATH="$work/stub:$PATH" bash scripts/dev.sh init 2>&1)" ||
  { fail "U16" "the generation failed: $out"; u_ok=0; }
for name in GRAFANA_BIND IDENTITY_BIND HELPDESK_BIND MAILPIT_BIND; do
  [ "$(envv "$repo_h" "$name")" = "127.0.0.1" ] || { fail "U16" "$name is not 127.0.0.1 in the env file"; u_ok=0; }
done
out="$(cd "$repo_h" && MAILPIT_BIND=0.0.0.0 IDENTITY_BIND=0.0.0.0 PATH="$work/stub:$PATH" bash scripts/dev.sh compose config 2>&1)" ||
  { fail "U16" "compose config failed: $(printf '%s\n' "$out" | head -n 5)"; u_ok=0; }
printf '%s\n' "$out" | grep -q '0\.0\.0\.0' && { fail "U16" "the config has the address 0.0.0.0"; u_ok=0; }
[ "$u_ok" -eq 1 ] && pass "U16: a BIND variable in the shell does not change the bind address"

if [ "$failed" -ne 0 ]; then
  echo "dev-cases: some cases failed"
  exit 1
fi
echo "dev-cases: all cases passed"
