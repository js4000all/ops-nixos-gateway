{ config, lib, pkgs, ... }:
let host = config.myHost; in
{
  imports = [ ./boundary.nix ../hardware-configuration.nix ../network-local.nix ../boot-local.nix ../access-local.nix ];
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
      defaultGateway = { address = host.uplinkGateway; interface = config.myHost.uplinkInterface; };
      nameservers = host.nameservers;
      interfaces = {
        ${config.myHost.uplinkInterface} = { useDHCP = false; ipv4.addresses = [{ address = host.uplinkAddress; prefixLength = host.uplinkPrefixLength; }]; };
        ${config.myHost.downlinkInterface} = {
          useDHCP = false;
          ipv4.addresses = [{ address = host.downlinkAddress; prefixLength = host.downlinkPrefixLength; }];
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
        extraInputRules = ''iifname "${config.myHost.uplinkInterface}" ip saddr ${host.uplinkCidr} ip daddr ${host.uplinkAddress} tcp dport 22 accept'';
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
    };
    security.sudo.wheelNeedsPassword = false;
    # Keep local-console recovery guidance visible on the installed gateway.
    services.getty.helpLine = ''
      gw0: manage via SSH as user1 at ${host.uplinkAddress} (Wi-Fi).
      If SSH is unavailable, use the boot menu to select a previous generation,
      or boot the recovery USB. Keep the cluster network disconnected during M1.
    '';
    services.avahi.enable = false;
    environment.systemPackages = with pkgs; [ git curl vim ];
    system.stateVersion = "26.05";
  };
}
