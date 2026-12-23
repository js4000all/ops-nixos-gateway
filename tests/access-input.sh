#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
output=$work/access-local.nix
generate() { sh scripts/generate-access.sh "$1" "$output" "$2"; }
# Use ephemeral keys; never put test private keys in the repository or build.
ssh-keygen -q -t ed25519 -N '' -f "$work/key"
ssh-keygen -q -t ed25519 -N '' -f "$work/other"
cat "$work/key.pub" "$work/other.pub" > "$work/keys"
generate "$work/keys" 0
for pub in "$work/key.pub" "$work/other.pub"; do
  key=$(cut -d ' ' -f 2 "$pub")
  grep -Fq "\"ssh-ed25519 $key\"" "$output"
done
[ "$(grep -c 'ssh-ed25519' "$output")" = 2 ]
printf '# comment\r\n\r\n' > "$work/keys"
awk '{ printf "%s\r\n", $0 }' "$work/key.pub" >> "$work/keys"
generate "$work/keys" 0
[ "$(grep -c 'ssh-ed25519' "$output")" = 1 ]
reject() {
  if generate "$1" 0; then echo "Unexpected acceptance" >&2; exit 1; fi
}
reject "$work/missing"
reject "$work/key"
: > "$work/empty"
reject "$work/empty"
printf 'ssh-ed25519 invalid\n' > "$work/bad"
reject "$work/bad"
cat "$work/key.pub" "$work/bad" > "$work/mixed"
reject "$work/mixed"
[ ! -e "$output" ]
generate "$work/missing" 1
! grep -q 'ssh-ed25519' "$output"
echo "PASS: public-key input"
