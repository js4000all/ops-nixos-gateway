{ lib, pkgs, gatewayConfig, gatewaySystem, ... }:
let
  diskScript = gatewayConfig.system.build.destroyFormatMount;
  install = pkgs.writeShellApplication {
    name = "gw0-install";
    runtimeInputs = with pkgs; [ coreutils util-linux gnugrep gawk git nix nixos-install wpa_supplicant iproute2 openssh ];
    text = ''
      export GW0_TARGET=${lib.escapeShellArg gatewayConfig.myHost.bootDisk}
      export GW0_UPLINK=${lib.escapeShellArg gatewayConfig.myHost.uplinkInterface}
      export GW0_DOWNLINK=${lib.escapeShellArg gatewayConfig.myHost.downlinkInterface}
      export GW0_SSID=${lib.escapeShellArg gatewayConfig.myHost.ssid}
      export GW0_UPLINK_ADDRESS=${lib.escapeShellArg gatewayConfig.myHost.uplinkAddress}
      export GW0_HAS_ADMIN_KEYS=${if gatewayConfig.users.users.user1.openssh.authorizedKeys.keys == [] then "0" else "1"}
      export GW0_SYSTEM=${gatewaySystem}
      export GW0_DISKO=${diskScript}/bin/disko-destroy-format-mount
      exec ${pkgs.bash}/bin/bash ${./gw0-install.sh} "$@"
    '';
  };
in {
  environment.systemPackages = [ install ];
  environment.etc."gw0-build/source.bundle".source = ../gw0-source.bundle;
  environment.etc."gw0-build/revision".source = ../gw0-revision;
  environment.etc."gw0-build/ref".source = ../gw0-ref;
  environment.etc."gw0-build/network-local.nix".source = ../network-local.nix;
  environment.etc."gw0-build/access-local.nix".source = ../access-local.nix;
  environment.etc."gw0-build/boot-local.nix".source = ../boot-local.nix;
  environment.etc."gw0-build/hardware-configuration.nix".source = ../hardware-configuration.nix;
}
