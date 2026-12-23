{ lib, pkgs, gatewayConfig, ... }:
let
  host = gatewayConfig.myHost;
  uplink = host.uplinkInterface;
  ssid = gatewayConfig.myHost.ssid;
  connect = pkgs.writeShellApplication {
    name = "gw0-wifi";
    runtimeInputs = with pkgs; [ wpa_supplicant coreutils gawk gnugrep iproute2 systemd ];
    text = ''
      set +x
      umask 077
      if [[ $EUID != 0 || ! -t 0 ]]; then
        echo "Run sudo gw0-wifi at the local console." >&2
        exit 1
      fi
      uplink=${lib.escapeShellArg uplink}
      ssid=${lib.escapeShellArg ssid}
      if [[ ! -d /sys/class/net/$uplink/wireless && ! -e /sys/class/net/$uplink/phy80211 ]]; then
        echo "Expected wireless NIC $uplink not found; check GW0_UPLINK." >&2
        ip -br link
        exit 1
      fi
      if [[ "$ssid" == offline-build-placeholder ]]; then
        echo "Set GW0_SSID in .env and rebuild." >&2
        exit 1
      fi
      read -r -s -p "WPA2 passphrase for $ssid: " pass
      printf '\n'
      if [[ ''${#pass} -lt 8 || ''${#pass} -gt 63 ]]; then
        echo "Passphrase must be 8-63 characters." >&2
        exit 1
      fi
      psk=$(printf '%s\n' "$pass" | wpa_passphrase "$ssid" | awk '/^[[:space:]]*psk=[0-9a-f]+$/ {sub(/^[[:space:]]*psk=/,""); print}')
      unset pass
      [[ $psk =~ ^[0-9a-f]{64}$ ]] || exit 1
      install -d -m 0700 -o wpa_supplicant -g wpa_supplicant /run/gw0-secrets
      tmp=$(mktemp /run/gw0-secrets/wifi.XXXXXX)
      trap 'rm -f "$tmp"' EXIT
      printf 'home_psk=%s\n' "$psk" > "$tmp"
      unset psk
      chown wpa_supplicant:wpa_supplicant "$tmp"
      chmod 0600 "$tmp"
      mv -f "$tmp" /run/gw0-secrets/wifi
      systemctl restart "wpa_supplicant-$uplink.service"
      echo "Waiting for Wi-Fi association..."
      for (( i=0; i<30; i++ )); do
        if wpa_cli -i "$uplink" status 2>/dev/null | grep -qx "wpa_state=COMPLETED"; then
          break
        fi
        sleep 1
      done
      if ! wpa_cli -i "$uplink" status | grep -qx "wpa_state=COMPLETED"; then
        echo "Wi-Fi association timed out; retry sudo gw0-wifi." >&2
        echo "Diagnostics: sudo journalctl -u wpa_supplicant-$uplink.service -n 30 --no-pager" >&2
        exit 1
      fi
      echo "Wi-Fi associated."
      echo "Check association with: sudo wpa_cli -i $uplink status"
      echo "SSH: ssh user1@${host.uplinkAddress}"
    '';
  };
in {
  services.getty.helpLine = lib.mkForce ''
    Welcome to gw0 Live Environment

    Connect to Wi-Fi:
        sudo gw0-wifi

    Remote administration (authorized SSH key):
        ssh user1@${host.uplinkAddress}

    This is a temporary live environment.
    No installation has been performed.
  '';

  networking = {
    hostName = lib.mkForce "gw0-live";
    useDHCP = lib.mkForce false;
    enableIPv6 = lib.mkForce false;
    networkmanager.enable = lib.mkForce false;
    wireless.userControlled = lib.mkForce true;
    interfaces.${gatewayConfig.myHost.downlinkInterface}.useDHCP = lib.mkForce false;
    wireless = {
      enable = lib.mkForce true;
      interfaces = [ uplink ];
      secretsFile = "/run/gw0-secrets/wifi";
      networks.${ssid}.pskRaw = "ext:home_psk";
    };
    interfaces.${uplink} = {
      useDHCP = false;
      ipv4.addresses = [{ address = host.uplinkAddress; prefixLength = host.uplinkPrefixLength; }];
    };
    defaultGateway = { address = host.uplinkGateway; interface = uplink; };
    nameservers = host.nameservers;
    nftables.enable = true;
    firewall = {
      enable = lib.mkForce true;
      allowedTCPPorts = lib.mkForce [];
      allowedUDPPorts = lib.mkForce [];
      extraInputRules = ''iifname "${uplink}" ip saddr ${host.uplinkCidr} ip daddr ${host.uplinkAddress} tcp dport 22 accept'';
    };
  };
  boot.kernel.sysctl."net.ipv4.ip_forward" = 0;
  # Do not try to authenticate until the console command has supplied a secret.
  systemd.services."wpa_supplicant-${uplink}".unitConfig.ConditionPathExists = "/run/gw0-secrets/wifi";
  services.openssh = {
    enable = lib.mkForce true;
    openFirewall = lib.mkForce false;
    settings = {
      PasswordAuthentication = lib.mkForce false;
      KbdInteractiveAuthentication = lib.mkForce false;
      PermitRootLogin = lib.mkForce "no";
      AllowUsers = lib.mkForce [ "user1" ];
      AuthenticationMethods = lib.mkForce "publickey";
    };
  };
  users.users.user1 = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    hashedPassword = "!";
    openssh.authorizedKeys.keys = gatewayConfig.users.users.user1.openssh.authorizedKeys.keys;
  };
  security.sudo.wheelNeedsPassword = false;
  environment.systemPackages = [ connect pkgs.wpa_supplicant ];
}
