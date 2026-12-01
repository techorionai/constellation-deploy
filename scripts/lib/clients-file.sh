#!/usr/bin/env bash
# Shared rules of the identity clients file. The scripts new-service-client.sh and
# new-public-client.sh load this file with "source". It does not run alone.
#
# The clients file can be:
#   - no file
#   - a file with the line "clients: []"
#   - a file with the line "clients:" and block list entries that start with "  - id: "
# Each other form is refused.
#
# The caller must define the function die.

cr=$'\r'
bad_form="the clients file has a form that this script does not change. Add the entry by hand."

# Examine the form of the clients file. Argument: the path.
# It sets the variable form to none, empty, or block. It calls die for a bad form.
clients_file_examine() {
  local file="$1" header="" line
  form=none
  [ -e "$file" ] || return 0
  [ -f "$file" ] || die "the clients path is not a file: $file"
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%"$cr"}"
    case "$line" in
      '' | '#'* | [[:space:]]*'#'*) continue ;;
    esac
    if [ -z "$header" ]; then
      header="$line"
      case "$header" in
        'clients: []') form=empty ;;
        'clients:') form=block ;;
        *) die "$bad_form" ;;
      esac
    elif [ "$form" = empty ]; then
      die "$bad_form"
    else
      case "$line" in
        ' '*) ;;
        *) die "$bad_form" ;;
      esac
    fi
  done < "$file"
  [ -n "$header" ] || die "the clients file has no clients line. Add the entry by hand."
}

# Return 0 if the clients file has a client with the ID. Arguments: the path, the ID.
clients_file_has_id() {
  [ -f "$1" ] && grep -Eq "^  - id: \"?$2\"?[[:space:]]*\$" "$1"
}

# Write the new content of the clients file to a temporary file in the folder of the clients file.
# The temporary file has the mode 0644. The caller moves it in place and removes it on failure.
# It uses the variable form from clients_file_examine. It sets the variable tmp_clients.
# Arguments: the path, the entry text.
clients_file_prepare() {
  local file="$1" entry="$2" dir line
  dir="$(dirname "$file")"
  mkdir -p "$dir"
  tmp_clients="$(mktemp "$dir/.clients.XXXXXX")"
  case "$form" in
    none)
      printf 'clients:\n%s\n' "$entry" > "$tmp_clients"
      ;;
    empty)
      while IFS= read -r line || [ -n "$line" ]; do
        line="${line%"$cr"}"
        if [ "$line" = 'clients: []' ]; then
          printf 'clients:\n'
        else
          printf '%s\n' "$line"
        fi
      done < "$file" > "$tmp_clients"
      printf '%s\n' "$entry" >> "$tmp_clients"
      ;;
    block)
      cp "$file" "$tmp_clients"
      if [ -s "$tmp_clients" ] && [ "$(tail -c 1 "$tmp_clients" | od -An -tx1 | tr -d ' ')" != "0a" ]; then
        printf '\n' >> "$tmp_clients"
      fi
      printf '%s\n' "$entry" >> "$tmp_clients"
      ;;
  esac
  chmod 0644 "$tmp_clients"
}
