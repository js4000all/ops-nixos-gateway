#!/usr/bin/env bash
set -Eeuo pipefail
set +x
umask 077
die() { echo "ERROR: $*" >&2; exit 1; }
[[ $EUID == 0 && -t 0 ]] || die "Run sudo gw0-install in an interactive terminal."
[[ $# == 0 || ( $# == 1 && $1 == --check ) ]] || die "Usage: gw0-install [--check]"
exec 9>/run/gw0-install.lock
flock -n 9 || die "Another installer is running."
disk=$GW0_TARGET
system=$GW0_SYSTEM
build=/etc/gw0-build
secret=/run/gw0-secrets/wifi

# Hardware and network prerequisites.
[[ $GW0_HAS_ADMIN_KEYS == 1 ]] || die "No administrator public keys; rebuild a deployment ISO."
[[ -d /sys/firmware/efi && $(cat /sys/firmware/efi/fw_platform_size) == 64 ]] || die "64-bit UEFI required."
[[ $disk =~ ^/dev/mmcblk[0-9]+$ ]] || die "Expected an eMMC user-area disk."
if ! [[ -b $disk && $(realpath "$disk") == "$disk" ]]; then
  echo "Configured target disk: $disk (missing or not a direct block device)." >&2
  echo "Detected block devices:" >&2
  lsblk -o NAME,SIZE,TYPE,RM,RO,MOUNTPOINTS >&2 || true
  echo "On LIVA, eMMC numbering (mmcblk0/mmcblk1) can change between boots." >&2
  echo "Verify the physical eMMC using lsblk. Reboot and retry --check, or rebuild the ISO with the verified GW0_DISK in .env." >&2
  echo "The target is fixed at ISO build time; no alternative disk is selected automatically." >&2
  die "Configured disk unavailable. No disk changes made."
fi
[[ -d /sys/class/net/$GW0_UPLINK/wireless || -e /sys/class/net/$GW0_UPLINK/phy80211 ]] || die "Wireless NIC mismatch."
[[ -e /sys/class/net/$GW0_DOWNLINK/device && ! -d /sys/class/net/$GW0_DOWNLINK/wireless && ! -e /sys/class/net/$GW0_DOWNLINK/phy80211 ]] || die "Wired NIC mismatch."
[[ -f $secret && ! -L $secret ]] || die "Run sudo gw0-wifi first."
grep -Eq '^home_psk=[0-9a-f]{64}$' "$secret" || die "Invalid Wi-Fi secret."
status=$(wpa_cli -i "$GW0_UPLINK" status)
grep -qx 'wpa_state=COMPLETED' <<< "$status" || die "Wi-Fi not associated."
grep -Fxq "ssid=$GW0_SSID" <<< "$status" || die "SSID mismatch."

# Validate the prebuilt system and source snapshot.
[[ -x $system/init && -x $GW0_DISKO ]] || die "Missing prebuilt system or disko."
[[ $(cat /etc/gw0-system) == "$system" ]] || die "System path mismatch."
nix --extra-experimental-features nix-command path-info --offline -r "$system" >/dev/null
revision=$(cat "$build/revision")
ref=$(cat "$build/ref")
git check-ref-format --branch "$ref" >/dev/null
if [[ $revision =~ ^[0-9a-f]{40}$ ]]; then
  object_format=sha1
elif [[ $revision =~ ^[0-9a-f]{64}$ ]]; then
  object_format=sha256
else
  die "Invalid build revision."
fi
bundle_revision=$(git bundle list-heads "$build/source.bundle" HEAD | awk '{print $1}')
[[ $bundle_revision == "$revision" ]] || die "Git bundle revision mismatch."
for file in hardware-configuration.nix network-local.nix access-local.nix boot-local.nix; do
  [[ -s $build/$file ]] || die "Missing build configuration: $file"
done
# Verify bundle prerequisites against an empty repository before any wipe.
verify=$(mktemp -d)
trap 'rm -rf "$verify"' EXIT
git -C "$verify" init --quiet --initial-branch=gw0-local --object-format="$object_format"
git -C "$verify" bundle verify "$build/source.bundle" >/dev/null
rm -rf "$verify"
trap - EXIT

# Disk safety checks, repeated immediately before formatting.
check_disk() {
  [[ $(lsblk -dn -o TYPE "$disk") == disk && $(lsblk -dn -o RM "$disk") == 0 && $(lsblk -dn -o RO "$disk") == 0 ]] || die "Unsafe target disk."
  (( $(lsblk -bdn -o SIZE "$disk") >= 16*1024*1024*1024 )) || die "Target too small."
  local live nodes node name mounts swaps mount_targets
  live=$(findmnt -n -o SOURCE --mountpoint /iso)
  [[ -b $live && $(realpath "$live") != "$disk" ]] || die "Cannot establish distinct live boot device."
  nodes=$(lsblk -nrpo NAME "$disk")
  swaps=$(swapon --show=NAME --noheadings --raw)
  mount_targets=$(findmnt -rn -o TARGET)
  while IFS= read -r node; do
    [[ $(realpath "$live") != "$node" ]] || die "Target contains boot media."
    name=${node##*/}
    [[ -z $(ls -A "/sys/class/block/$name/holders") ]] || die "Target has active holders: $node"
    mounts=$(lsblk -dn -o MOUNTPOINTS "$node")
    [[ -z ${mounts//[[:space:]]/} ]] || die "Target in use: $node"
    if grep -Fxq "$node" <<< "$swaps"; then die "Active swap: $node"; fi
  done <<< "$nodes"
  [[ -d /mnt && ! -L /mnt ]] || die "Invalid /mnt."
  if grep -Eq '^/mnt(/|$)' <<< "$mount_targets"; then die "/mnt already mounted."; fi
  [[ -z $(ls -A /mnt) ]] || die "/mnt is not empty."
}
check_disk
lsblk "$disk"
echo "Build revision: $revision ($ref)"
echo "Target: $disk; system: $system"
if [[ ${1:-} == --check ]]; then echo "Preflight passed; no disk changes."; exit 0; fi
while true; do
  read -r -p "Erase ALL data on $disk and install? [yes/no]: " answer || die "Cancelled."
  case "${answer,,}" in yes|y) break;; no|n|'') die "Cancelled.";; *) echo "Enter yes or no.";; esac
done
check_disk
trap 'echo "Installation failed at line $LINENO; inspect /mnt and logs before retrying. Disk may already be erased." >&2' ERR
"$GW0_DISKO" --yes-wipe-all-disks
mountpoint -q /mnt && mountpoint -q /mnt/boot || die "Target mounts missing."
for dest in /mnt /mnt/boot; do
  source=$(findmnt -n -o SOURCE --mountpoint "$dest")
  [[ $(lsblk -dn -o PKNAME "$source") == "${disk##*/}" ]] || die "Unexpected mount source: $dest"
done

# Restore the source snapshot and machine-specific configuration.
echo "Restoring build configuration..."
repo=/mnt/etc/nixos
install -d -m 0700 "$repo"
git -C "$repo" init --initial-branch=gw0-local --object-format="$object_format"
git -C "$repo" fetch --no-tags "$build/source.bundle" HEAD
git -C "$repo" switch -C gw0-local "$revision"
git -C "$repo" remote add origin https://github.com/js4000all/ops-nixos-gateway.git
git -C "$repo" update-ref "refs/remotes/origin/$ref" "$revision"
git -C "$repo" branch --set-upstream-to="origin/$ref" gw0-local
for file in hardware-configuration.nix network-local.nix access-local.nix boot-local.nix; do
  install -m 0644 "$build/$file" "$repo/$file"
  git -C "$repo" add -f "$file"
done
git -C "$repo" config --local user.name 'NixOS Local'
git -C "$repo" config --local user.email 'nixos-local@localhost'
git -C "$repo" commit -m 'local: gw0 ISO build configuration'
git -C "$repo" config pull.rebase true
git -C "$repo" config push.default nothing
git -C "$repo" config remote.origin.pushurl no-push://local-only

# Migrate the runtime secret and install the prebuilt closure.
install -d -m 0700 /mnt/var/lib/gateway-secrets
install -m 0600 "$secret" /mnt/var/lib/gateway-secrets/wifi
echo "Copying prebuilt closure to eMMC..."
nix --extra-experimental-features nix-command copy --offline --no-check-sigs --to /mnt "$system"
echo "Installing system profile and bootloader..."
nixos-install --root /mnt --system "$system" --no-channel-copy --no-root-passwd --option substituters "" --option max-jobs 0
# Apply target ownership without relying on matching Live numeric IDs.
uid=$(awk -F: '$1=="wpa_supplicant" {print $3}' /mnt/etc/passwd)
gid=$(awk -F: '$1=="wpa_supplicant" {print $3}' /mnt/etc/group)
[[ $uid =~ ^[0-9]+$ && $gid =~ ^[0-9]+$ ]] || die "Target service account missing."
chown "$uid:$gid" /mnt/var/lib/gateway-secrets /mnt/var/lib/gateway-secrets/wifi
echo "Generating target SSH host keys..."
install -d -m 0755 /mnt/etc/ssh
ssh-keygen -A -f /mnt
echo "Target ED25519 SSH host key fingerprint (record before reboot):"
ssh-keygen -lf /mnt/etc/ssh/ssh_host_ed25519_key.pub
sync
echo "Installed. Verify boot files and retain the host key fingerprint before reboot."
echo "Power off, remove USB, then power on and SSH to user1@$GW0_UPLINK_ADDRESS."
