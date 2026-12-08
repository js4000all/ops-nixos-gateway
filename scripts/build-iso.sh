#!/bin/sh
set -eu
cd /workspace
# Build from a snapshot, leaving the original checkout and local files untouched.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git -c safe.directory=/workspace archive HEAD > "$work/source.tar"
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
cat > "$work/network-local.nix" <<EOF
{ ... }: {
  myHost.uplinkInterface = "$GW0_UPLINK";
  myHost.downlinkInterface = "$GW0_DOWNLINK";
  myHost.ssid = "$GW0_SSID";
}
EOF
cat > "$work/boot-local.nix" <<EOF
{ ... }: { myHost.bootMode = "uefi"; myHost.bootDisk = "$GW0_DISK"; }
EOF
cat > "$work/hardware-configuration.nix" <<'EOF'
{ ... }: {
  boot.initrd.availableKernelModules = [ "xhci_pci" "ehci_pci" "ahci" "sd_mod" "usb_storage" "mmc_block" "sdhci_pci" "sdhci_acpi" ];
  nixpkgs.hostPlatform = "x86_64-linux";
}
EOF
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
