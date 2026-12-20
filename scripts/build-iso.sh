#!/bin/sh
set -eu
cd /workspace
# Build from a snapshot, leaving the original checkout and local files untouched.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
revision=$(git -c safe.directory=/workspace rev-parse HEAD)
ref=$(git -c safe.directory=/workspace symbolic-ref --short HEAD)
git -c safe.directory=/workspace archive "$revision" > "$work/source.tar"
tar -xf "$work/source.tar" -C "$work"
rm "$work/source.tar"
# Restrict inputs to characters safe in generated Nix strings.
for nic in "$GW0_UPLINK" "$GW0_DOWNLINK"; do
  case "$nic" in ''|*[!a-zA-Z0-9_.-]*) echo "Invalid NIC name" >&2; exit 1;; esac
done
[ "$GW0_UPLINK" != "$GW0_DOWNLINK" ] || exit 1
case "$GW0_SSID" in ''|*[!a-zA-Z0-9_.\ -]*) echo "Invalid SSID" >&2; exit 1;; esac
[ "${#GW0_SSID}" -le 32 ] || exit 1
case "$GW0_DISK" in /dev/*) ;; *) exit 1;; esac
case "$GW0_DISK" in *[!a-zA-Z0-9_./-]*) exit 1;; esac
# Validate string syntax before interpolating; the Nix module validates
# canonical addresses, subnet membership and overlap (also on later rebuilds).
for ip in "$GW0_UPLINK_ADDRESS" "$GW0_UPLINK_GATEWAY" "$GW0_DOWNLINK_ADDRESS"; do
  case "$ip" in ''|*[!0-9.]*) echo "Invalid IPv4 input" >&2; exit 1;; esac
done
for prefix in "$GW0_UPLINK_PREFIX_LENGTH" "$GW0_DOWNLINK_PREFIX_LENGTH"; do
  case "$prefix" in [1-9]|[12][0-9]|30) ;; *) echo "Invalid IPv4 prefix" >&2; exit 1;; esac
done
case "${GW0_NAMESERVERS:-}" in *[!0-9.\ ]*) echo "Invalid DNS input" >&2; exit 1;; esac
dns=""
for ip in ${GW0_NAMESERVERS:-$GW0_UPLINK_GATEWAY}; do
  dns="$dns \"$ip\""
done
[ -n "$dns" ] || { echo "Empty DNS list" >&2; exit 1; }
sh "$work/scripts/generate-access.sh" /workspace/authorized_keys "$work/access-local.nix" "$GW0_ALLOW_EMPTY_KEYS"
cat > "$work/network-local.nix" <<EOF
{ ... }: {
  myHost.uplinkInterface = "$GW0_UPLINK";
  myHost.downlinkInterface = "$GW0_DOWNLINK";
  myHost.ssid = "$GW0_SSID";
  myHost.uplinkAddress = "$GW0_UPLINK_ADDRESS";
  myHost.uplinkPrefixLength = $GW0_UPLINK_PREFIX_LENGTH;
  myHost.uplinkGateway = "$GW0_UPLINK_GATEWAY";
  myHost.nameservers = [$dns ];
  myHost.downlinkAddress = "$GW0_DOWNLINK_ADDRESS";
  myHost.downlinkPrefixLength = $GW0_DOWNLINK_PREFIX_LENGTH;
}
EOF
cat > "$work/boot-local.nix" <<EOF
{ ... }: { myHost.bootMode = "uefi"; myHost.bootDisk = "$GW0_DISK"; }
EOF
printf '{ ... }: { imports = [ ./gateway/hardware/liva.nix ]; }\n' > "$work/hardware-configuration.nix"
# Include only the committed history reachable from the build revision.
git -c safe.directory=/workspace bundle create "$work/gw0-source.bundle" HEAD
printf '%s\n' "$revision" > "$work/gw0-revision"
printf '%s\n' "$ref" > "$work/gw0-ref"
echo "Building gw0 installer ISO..."
out=$(nix build --no-write-lock-file --no-link --print-out-paths "path:$work#nixosConfigurations.gw0-installer.config.system.build.isoImage")
set -- "$out"/iso/*.iso
[ "$#" -eq 1 ] && [ -f "$1" ] || { echo "Expected one ISO" >&2; exit 1; }
mkdir -p /workspace/dist
cp "$1" /workspace/dist/gw-installer.iso.tmp
cd /workspace/dist
mv gw-installer.iso.tmp gw-installer.iso
sha256sum gw-installer.iso > gw-installer.iso.sha256
echo "ISO generated: dist/gw-installer.iso"
