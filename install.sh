#!/usr/bin/env bash
# Shell settings
set -Eeuo pipefail
set +x
umask 077

# Logging
log(){ printf '[gw0] %s\n' "$*"; }
die(){ log "ERROR: $*" >&2; exit 1; }

# Preflight checks
[[ $EUID == 0 && -t 0 ]] || die "Run as root at the local console."
[[ -d /sys/firmware/efi ]] || die "UEFI required."
[[ $(cat /sys/firmware/efi/fw_platform_size) == 64 ]] || die "64-bit UEFI required."
mountpoint -q /mnt && die "/mnt already mounted."
[[ ! -e /mnt/etc/nixos ]] || die "/mnt contains an installation."

for cmd in git nix nixos-install nixos-generate-config lsblk findmnt ip wpa_supplicant wpa_cli wpa_passphrase curl awk ping getent timeout sysctl; do
  command -v "$cmd" >/dev/null || die "Missing command: $cmd"
done

# Temporary workspace and cleanup
work=$(mktemp -d)
cleanup(){ if [[ -f "$work/wpa.pid" ]]; then kill "$(cat "$work/wpa.pid")" 2>/dev/null || true; fi; rm -rf "$work"; }
trap cleanup EXIT
trap 'log "Failed at line $LINENO" >&2' ERR

# Installation disk detection
disks=()
while read -r d t; do
  [[ $t == disk && $d != /dev/mmcblk*boot* && $d != /dev/mmcblk*rpmb* ]] || continue
  [[ $(lsblk -dn -o RM "$d") == 0 && $(lsblk -dn -o RO "$d") == 0 && $(lsblk -dn -o TRAN "$d") != usb ]] || continue
  (( $(lsblk -bdn -o SIZE "$d") >= 16*1024*1024*1024 )) || continue
  disks+=("$d")
done < <(lsblk -dn -o PATH,TYPE)
[[ ${#disks[@]} == 1 ]] || die "Expected one eligible internal disk."
disk=${disks[0]}

# Reject mounted filesystems, active swap, or stacked devices on the candidate.
[[ -z $(lsblk -nr -o MOUNTPOINTS "$disk" | tr -d '[:space:]') ]] || die "Candidate disk is in use."
while read -r source; do
  [[ -b $source ]] || continue
  if lsblk -snr -o PATH "$source" | grep -Fxq "$disk"; then die "Candidate backs a mounted filesystem."; fi
done < <(findmnt -rn -o SOURCE)

# Physical interface detection
wifi=(); wired=()
for p in /sys/class/net/*; do
  [[ -e $p/device && $(cat "$p/type") == 1 ]] || continue
  n=$(basename "$p")
  [[ $n =~ ^[a-zA-Z0-9_.-]+$ ]] || die "Unexpected NIC name."
  if [[ -d $p/wireless || -e $p/phy80211 ]]; then wifi+=("$n"); else wired+=("$n"); fi
done
[[ ${#wifi[@]} == 1 && ${#wired[@]} == 1 ]] || die "Expected one physical wireless and one wired NIC."
up=${wifi[0]}
down=${wired[0]}
log "Disk: $disk; wireless uplink: $up; wired downlink: $down"

# Repository selection and cache
ref=${GW0_REPO_REF:-main}
url=https://github.com/js4000all/ops-nixos-gateway.git
git check-ref-format --branch "$ref" >/dev/null || die "Invalid branch."
refresh=${GW0_REPO_REFRESH:-0}
[[ $refresh == 0 || $refresh == 1 ]] || die "GW0_REPO_REFRESH must be 0 or 1."

# The automatic cache is root-owned and survives EXIT cleanup in this live boot.
cache_root=/run/ops-nixos-gateway
[[ ! -L $cache_root ]] || die "Cache directory must not be a symlink."
install -d -m 0700 "$cache_root"
[[ $(stat -c '%u:%a' "$cache_root") == 0:700 ]] || die "Unsafe cache directory."
cache="$cache_root/repo"
source_repo=${GW0_REPO_DIR:-$cache}

if [[ -n ${GW0_REPO_DIR:-} ]]; then
  [[ $refresh == 0 ]] || die "Refresh the explicitly supplied repository yourself."
  [[ -d $source_repo/.git ]] || die "GW0_REPO_DIR must be a Git checkout."
elif [[ ! -e $cache && ! -L $cache ]]; then
  log "Cloning repository into $cache..."
  git clone --branch "$ref" "$url" "$work/cache-new"
  mv -T "$work/cache-new" "$cache"
else
  [[ ! -L $cache && -d $cache/.git ]] || die "Invalid repository cache."
  [[ $(git -C "$cache" remote get-url origin) == "$url" ]] || die "Unexpected cache origin."
  log "Cached branch: $(git -C "$cache" branch --show-current)"
  log "Cached revision: $(git -C "$cache" rev-parse HEAD)"

  if [[ $refresh == 0 ]]; then
    read -r -p 'Reuse cached repository without fetching? [Y/n]: ' reuse
    case $reuse in
      ''|y|Y) ;;
      n|N) refresh=1 ;;
      *) die "Expected y or n." ;;
    esac
  fi

  if [[ $refresh == 1 ]]; then
    log "Fetching requested branch: $ref"
    git -C "$cache" fetch origin "refs/heads/$ref:refs/remotes/origin/$ref"
    git -C "$cache" switch --detach "refs/remotes/origin/$ref"
    git -C "$cache" switch -C "$ref"
  fi
fi

# Never silently use another branch or uncommitted changes.
[[ $(git -C "$source_repo" branch --show-current) == "$ref" ]] || die "Repository branch mismatch; set GW0_REPO_REF or refresh the cache."
[[ -z $(git -C "$source_repo" status --porcelain --untracked-files=all) ]] || die "Repository must be clean."
revision=$(git -C "$source_repo" rev-parse HEAD)
log "Repository revision: $revision"

# Clone locally without hardlinks, so generated files and local commits cannot
# affect the source cache. Restore the public upstream for installed updates.
git clone --no-local --branch "$ref" "$source_repo" "$work/repo"
repo="$work/repo"
[[ $(git -C "$repo" rev-parse HEAD) == "$revision" ]] || die "Repository changed during copy."
git -C "$repo" remote set-url origin "$url"
[[ -f $repo/flake.lock ]] || die "Missing lock file."

# Wi-Fi credentials
read -r -p 'Wi-Fi SSID: ' ssid
# Restricted SSID syntax keeps generated Nix and supplicant config unambiguous.
[[ $ssid =~ ^[a-zA-Z0-9._[:space:]-]{1,32}$ ]] || die "SSID must be 1-32 ASCII letters, digits, spaces, dots, underscores or hyphens."
read -r -s -p 'WPA2 passphrase: ' pass; printf '\n'
[[ ${#pass} -ge 8 && ${#pass} -le 63 ]] || die "Passphrase must be 8-63 characters."

psk=$(printf '%s\n' "$pass" | wpa_passphrase "$ssid" | awk '/^[[:space:]]*psk=[0-9a-f]+$/ {sub(/^[[:space:]]*psk=/,""); print}')
unset pass
[[ $psk =~ ^[0-9a-f]{64}$ ]] || die "PSK generation failed."

printf 'home_psk=%s\n' "$psk" > "$work/wifi"
printf 'ctrl_interface=%s/ctrl\nnetwork={\n ssid="%s"\n psk=%s\n key_mgmt=WPA-PSK\n proto=RSN\n}\n' "$work" "$ssid" "$psk" > "$work/wpa.conf"
unset psk

# Physical Ethernet handover
ip link set "$down" up
if [[ $(cat "/sys/class/net/$down/carrier") != 0 ]]; then
  read -r -p 'Disconnect Ethernet cable, then press Enter: ' _
fi
[[ $(cat "/sys/class/net/$down/carrier") == 0 ]] || die "Ethernet still connected."

# Live network configuration
# Stop live ISO network managers before setting static routes.
for unit in NetworkManager.service dhcpcd.service systemd-networkd.service wpa_supplicant.service "wpa_supplicant@$up.service" "wpa_supplicant-$up.service"; do
  if systemctl is-active --quiet "$unit"; then systemctl stop "$unit"; fi
done

ip link set "$down" up
ip addr flush dev "$down"
ip route flush dev "$down"

# Match the installed gateway policy during the live network handover.
sysctl -w net.ipv6.conf.all.disable_ipv6=1
sysctl -w net.ipv6.conf.default.disable_ipv6=1

ip link set "$up" up
ip addr flush dev "$up"
ip route flush dev "$up"

# NixOS wpa_cli needs its client socket directory even with a custom control path.
# Create it after stopping the services that normally manage it.
install -d -m 0700 /run/wpa_supplicant/client

wpa_supplicant -B -P "$work/wpa.pid" -i "$up" -c "$work/wpa.conf"

for i in $(seq 1 30); do
  if wpa_cli -p "$work/ctrl" -i "$up" status | grep -qx 'wpa_state=COMPLETED'; then break; fi
  sleep 1
done
wpa_cli -p "$work/ctrl" -i "$up" status | grep -qx 'wpa_state=COMPLETED' || die "Wi-Fi authentication failed."

ip addr add 192.168.1.7/24 dev "$up"
ip route replace default via 192.168.1.1 dev "$up"

# Live ISO only: replace resolver symlink rather than writing through it.
printf 'nameserver 192.168.1.1\n' > "$work/resolv.conf"
rm -f /etc/resolv.conf
install -m 0644 "$work/resolv.conf" /etc/resolv.conf

# Network diagnostics
# Diagnose connectivity while the supplicant is still running (before EXIT cleanup).
wifi_diagnostics(){
  log "Wi-Fi status:"
  wpa_cli -p "$work/ctrl" -i "$up" status | grep -E '^(wpa_state|ssid|bssid|freq|key_mgmt|ip_address)=' || true

  log "Link, IPv4 addresses and routes:"
  ip link show "$up" || true
  ip -4 addr show || true
  ip -4 route show || true

  log "Home gateway connectivity:"
  ping -I "$up" -c 3 -W 2 192.168.1.1 || true
  ip -4 neigh show dev "$up" || true

  log "External IPv4 connectivity (ICMP is advisory):"
  ping -I "$up" -c 3 -W 2 1.1.1.3 || true

  log "Resolver configuration:"
  cat /etc/resolv.conf || true
  log "System DNS resolution:"
  timeout -k 2s 15s getent ahostsv4 cache.nixos.org || true
}

# Network acceptance checks
log "Checking IPv4 route through $up..."
if ! ip route get 192.168.1.1 | grep -Fq "dev $up "; then
  wifi_diagnostics
  die "Incorrect route."
fi

log "Checking home gateway reachability (ICMP is advisory)..."
if ! ping -I "$up" -c 3 -W 2 192.168.1.1; then
  log "WARNING: Home gateway did not respond to ping."
  ip -4 neigh show dev "$up" || true
fi

log "Checking DNS and HTTPS connectivity..."
if ! curl -4 --interface "$up" --fail --silent --show-error --max-time 30 https://cache.nixos.org/nix-cache-info >/dev/null; then
  wifi_diagnostics
  log "Diagnostics completed while Wi-Fi is active."
  read -r -p 'Press Enter to abort installation and clean up Wi-Fi: ' _ || true
  die "Wireless DNS/HTTPS connectivity check failed. No disk changes made."
fi
log "Wireless connectivity verified."

# Generate machine-specific configuration
cat > "$repo/network-local.nix" <<EOF
{ ... }: {
  myHost.uplinkInterface = "$up";
  myHost.downlinkInterface = "$down";
  myHost.ssid = "$ssid";
}
EOF

cat > "$repo/boot-local.nix" <<EOF
{ ... }: { myHost.bootMode = "uefi"; myHost.bootDisk = "$disk"; }
EOF
printf '{ ... }: {}\n' > "$repo/hardware-configuration.nix"

# Evaluate configuration and prepare disko
flake="path:$repo"
flags=(--extra-experimental-features 'nix-command flakes')
nix "${flags[@]}" eval --raw "$flake#nixosConfigurations.gw0.config.system.build.toplevel.drvPath" >/dev/null

# Pre-fetch disko before requesting destructive confirmation.
nix "${flags[@]}" build --no-link "$flake#disko"

# Destructive operation confirmation
lsblk "$disk"
log "ERASING ALL DATA on $disk; gw0 192.168.1.7/24 via $up; forwarding disabled."

while true; do
  read -r -p "Proceed with installation? [y/N]: " confirm || die "Cancelled."
  case "${confirm,,}" in
    y|yes) break ;;
    ''|n|no) die "Cancelled." ;;
    *) log "Please enter yes or no." ;;
  esac
done

# Partition and mount target disk
nix "${flags[@]}" run "$flake#disko" -- --mode destroy,format,mount --yes-wipe-all-disks --flake "$flake#gw0"

# Final hardware configuration and secrets
nixos-generate-config --root /mnt --no-filesystems --show-hardware-config > "$repo/hardware-configuration.nix"

install -d -m 0700 /mnt/var/lib/gateway-secrets
install -m 0600 "$work/wifi" /mnt/var/lib/gateway-secrets/wifi

# Machine-local Git branch
git -C "$repo" switch -c gw0-local
git -C "$repo" add -f hardware-configuration.nix network-local.nix boot-local.nix
git -C "$repo" -c user.name='NixOS Local' -c user.email=nixos-local@localhost commit -m 'local: gw0 machine configuration'
git -C "$repo" branch --set-upstream-to="origin/$ref" gw0-local
git -C "$repo" config pull.rebase true
git -C "$repo" config push.default nothing
git -C "$repo" config remote.origin.pushurl no-push://local-only

# Install system configuration
install -d -m 0755 /mnt/etc/nixos
cp -a "$repo/." /mnt/etc/nixos/

nixos-install --flake /mnt/etc/nixos#gw0 --no-root-passwd

# Completion
log 'Complete. Remove USB and reboot. SSH: ssh user1@192.168.1.7'
