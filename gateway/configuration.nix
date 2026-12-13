{ config, lib, pkgs, ... }:
{
  imports = [ ../hardware-configuration.nix ../network-local.nix ../boot-local.nix ];
  options.myHost = {
    uplinkInterface = lib.mkOption { type = lib.types.str; };
    downlinkInterface = lib.mkOption { type = lib.types.str; };
    ssid = lib.mkOption { type = lib.types.str; };
    bootMode = lib.mkOption { type = lib.types.enum [ "uefi" ]; };
    bootDisk = lib.mkOption { type = lib.types.str; };
  };
  config = {
    assertions = [{ assertion = config.myHost.uplinkInterface != config.myHost.downlinkInterface; message = "NIC roles must differ"; }];
    networking = {
      hostName = "gw0";
      useDHCP = false;
      enableIPv6 = false;
      defaultGateway = { address = "192.168.1.1"; interface = config.myHost.uplinkInterface; };
      nameservers = [ "192.168.1.1" ];
      interfaces = {
        ${config.myHost.uplinkInterface} = { useDHCP = false; ipv4.addresses = [{ address = "192.168.1.7"; prefixLength = 24; }]; };
        ${config.myHost.downlinkInterface} = {
          useDHCP = false;
          ipv4.addresses = [{ address = "10.10.0.1"; prefixLength = 24; }];
        };
      };
      wireless = {
        enable = true;
        interfaces = [ config.myHost.uplinkInterface ];
        secretsFile = "/var/lib/gateway-secrets/wifi";
        networks.${config.myHost.ssid}.pskRaw = "ext:home_psk";
      };
      nftables.enable = true;
      firewall = {
        enable = true;
        allowedTCPPorts = [];
        allowedUDPPorts = [];
        extraInputRules = ''iifname "${config.myHost.uplinkInterface}" ip saddr 192.168.1.0/24 ip daddr 192.168.1.7 tcp dport 22 accept'';
      };
    };
    # Resolve ownership using the installed system's account database at boot.
    systemd.tmpfiles.rules = [
      "d /var/lib/gateway-secrets 0700 wpa_supplicant wpa_supplicant -"
      "z /var/lib/gateway-secrets/wifi 0600 wpa_supplicant wpa_supplicant -"
    ];
    systemd.services."wpa_supplicant-${config.myHost.uplinkInterface}" = {
      after = [ "systemd-tmpfiles-setup.service" ];
      requires = [ "systemd-tmpfiles-setup.service" ];
      unitConfig.ConditionPathExists = "/var/lib/gateway-secrets/wifi";
    };
    # Keep the kernel closed until nftables has successfully installed the boundary.
    boot.kernel.sysctl."net.ipv4.ip_forward" = 0;
    networking.nftables.tables.gw-boundary = {
      family = "inet";
      content = ''
        chain source_guard {
          type filter hook prerouting priority mangle; policy accept;
          iifname "${config.myHost.downlinkInterface}" ip saddr != 10.10.0.2-10.10.0.254 counter drop
          iifname "${config.myHost.uplinkInterface}" ip saddr 10.10.0.0/24 counter drop
        }
        chain forward {
          type filter hook forward priority filter; policy drop;
          ct state invalid counter drop
          counter drop
        }
      '';
    };
    # Preserve the stock atomic ruleset loader and deletion bookkeeping.
    # Every successful load enables forwarding; failed loads leave it disabled.
    systemd.services.nftables.serviceConfig = let
      disable = "${pkgs.procps}/bin/sysctl -w net.ipv4.ip_forward=0";
      enable = "${pkgs.procps}/bin/sysctl -w net.ipv4.ip_forward=1";
    in {
      ExecStartPre = lib.mkBefore [ disable ];
      ExecStartPost = lib.mkAfter [ enable ];
      ExecReload = lib.mkMerge [
        (lib.mkBefore [ disable ])
        (lib.mkAfter [ enable ])
      ];
      ExecStop = lib.mkBefore [ disable ];
      ExecStopPost = lib.mkBefore [ disable ];
    };
    boot.loader.systemd-boot = { enable = true; configurationLimit = 3; };
    boot.loader.efi.canTouchEfiVariables = true;
    hardware.enableRedistributableFirmware = true;
    zramSwap.enable = true;
    nix.settings.experimental-features = [ "nix-command" "flakes" ];
    nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 14d"; };
    services.openssh = {
      enable = true;
      openFirewall = false;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
        AllowUsers = [ "user1" ];
        AuthenticationMethods = "publickey";
        # Keep SSH for administration only; enable forwarding only when required.
        DisableForwarding = true;
        AllowTcpForwarding = false;
        AllowAgentForwarding = false;
        AllowStreamLocalForwarding = false;
        X11Forwarding = false;
        PermitTunnel = false;
      };
    };
    users.mutableUsers = false;
    users.users.user1 = {
      isNormalUser = true;
      extraGroups = [ "wheel" ];
      hashedPassword = "!";
      openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJMCfnXI3s2GGGdga46YqpBAw2sge9enT27ZCvVh8A73 Air"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII+MjlyskA+/zLGBcAdh4NiF0ZtikIZNvytQbV6blvTB Tough"
      ];
    };
    security.sudo.wheelNeedsPassword = false;
    # Keep local-console recovery guidance visible on the installed gateway.
    services.getty.helpLine = ''
      gw0: manage via SSH as user1 at 192.168.1.7 (Wi-Fi).
      If SSH is unavailable, use the boot menu to select a previous generation,
      or boot the recovery USB. Keep the cluster network disconnected during M1.
    '';
    services.avahi.enable = false;
    environment.systemPackages = with pkgs; [ git curl vim ];
    system.stateVersion = "26.05";
  };
}
