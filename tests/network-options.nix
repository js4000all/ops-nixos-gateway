{ pkgs }:
let
  inherit (pkgs) lib;
  ipv4 = import ../gateway/ipv4.nix { inherit lib; };
  evaluate = host: lib.evalModules {
    modules = [
      ../gateway/network-options.nix
      { options.assertions = lib.mkOption { type = lib.types.listOf lib.types.attrs; default = []; };
        config.myHost = host; }
    ];
  };
  defaults = (evaluate {}).config;
  alternate = (evaluate {
    uplinkAddress = "172.20.5.70";
    uplinkPrefixLength = 26;
    uplinkGateway = "172.20.5.65";
    nameservers = [ "1.1.1.1" "9.9.9.9" ];
    downlinkAddress = "10.44.8.17";
    downlinkPrefixLength = 27;
  }).config;
  accepted = cfg: lib.all (a: a.assertion) cfg.assertions;
in
assert accepted defaults;
assert defaults.myHost.uplinkCidr == "192.168.1.0/24";
assert defaults.myHost.downlinkCidr == "10.10.0.0/24";
assert defaults.myHost.downlinkPeerSources == "10.10.0.2-10.10.0.254";
assert defaults.myHost.nameservers == [ "192.168.1.1" ];
assert accepted alternate;
assert alternate.myHost.uplinkCidr == "172.20.5.64/26";
assert alternate.myHost.downlinkCidr == "10.44.8.0/27";
assert alternate.myHost.downlinkPeerSources == "{ 10.44.8.1-10.44.8.16, 10.44.8.18-10.44.8.30 }";
assert alternate.myHost.nameservers == [ "1.1.1.1" "9.9.9.9" ];
assert (ipv4.subnet "10.2.3.2" 30).peerSources == "10.2.3.1";
assert !(ipv4.valid "192.168.001.7");
assert !(ipv4.valid "192.168.1.256");
assert !(ipv4.valid "192.168.1.7/24");
assert !(accepted (evaluate { downlinkAddress = "192.168.1.10"; }).config);
assert !(accepted (evaluate { uplinkGateway = "192.168.2.1"; }).config);
assert !(accepted (evaluate { downlinkAddress = "10.10.0.0"; }).config);
assert !(accepted (evaluate { downlinkAddress = "10.10.0.255"; }).config);
pkgs.runCommand "gateway-network-options" {} "touch $out"
