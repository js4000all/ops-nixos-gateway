{ config, lib, pkgs, ... }:
{
  imports = [ ./network-options.nix ];
  config = {
    # Keep the kernel closed until nftables has successfully installed the boundary.
    boot.kernel.sysctl."net.ipv4.ip_forward" = 0;
    networking.nftables.tables.gw-boundary = {
      family = "inet";
      content = ''
        chain source_guard {
          type filter hook prerouting priority mangle; policy accept;
          iifname "${config.myHost.downlinkInterface}" ip saddr != ${config.myHost.downlinkPeerSources} counter drop
          iifname "${config.myHost.uplinkInterface}" ip saddr ${config.myHost.downlinkCidr} counter drop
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
  };
}
