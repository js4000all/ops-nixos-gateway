#!/bin/sh
set -eu
# No Nix interpolation from input, and never copy a private key to the snapshot.
# Raw ssh-ed25519 public keys only; ignore comments (including trailing labels).
input=$1
output=$2
allow_empty=$3
case "$allow_empty" in 0|1) ;; *) exit 1;; esac
umask 077
if [ ! -f "$input" ]; then
  if [ "$allow_empty" = 0 ]; then
    echo "Missing authorized_keys; supply administrator public keys." >&2
    exit 1
  fi
  input=/dev/null
fi
generate() {
  printf '%s\n' '{ ... }: { users.users.user1.openssh.authorizedKeys.keys = ['
  count=0
  cr=$(printf '\r')
  while read -r kind key comment || [ -n "$kind$key$comment" ]; do
    kind=${kind%"$cr"}
    key=${key%"$cr"}
    case "$kind" in ''|\#*) continue;; esac
    [ "$kind" = ssh-ed25519 ] && [ "${#key}" -eq 68 ] || return 1
    case "$key" in *[!A-Za-z0-9+/]*) return 1;; esac
    case "$key" in AAAAC3NzaC1lZDI1NTE5AAAAI*) ;; *) return 1;; esac
    printf '  "ssh-ed25519 %s"\n' "$key"
    count=$((count + 1))
  done < "$input"
  printf '%s\n' ']; }'
  [ "$count" -gt 0 ] || [ "$allow_empty" = 1 ]
}
if ! generate > "$output"; then
  rm -f "$output"
  echo "Invalid or empty authorized_keys: expected raw ssh-ed25519 public keys." >&2
  exit 1
fi
