{ config, lib, ... }:
let
  ipv4 = import ./ipv4.nix { inherit lib; };
  host = config.myHost;
  addressType = lib.types.addCheck lib.types.str ipv4.valid;
  address = default: lib.mkOption { type = addressType; inherit default; };
  prefix = lib.mkOption { type = lib.types.ints.between 1 30; default = 24; };
  up = ipv4.subnet host.uplinkAddress host.uplinkPrefixLength;
  down = ipv4.subnet host.downlinkAddress host.downlinkPrefixLength;
  router = ipv4.parse host.uplinkGateway;
in {
  options.myHost = {
    uplinkAddress = address "192.168.1.7";
    uplinkPrefixLength = prefix;
    uplinkGateway = address "192.168.1.1";
    nameservers = lib.mkOption {
      type = lib.types.nonEmptyListOf addressType;
      default = [ host.uplinkGateway ];
    };
    downlinkAddress = address "10.10.0.1";
    downlinkPrefixLength = prefix;
    uplinkCidr = lib.mkOption { type = lib.types.str; readOnly = true; default = up.cidr; };
    downlinkCidr = lib.mkOption { type = lib.types.str; readOnly = true; default = down.cidr; };
    downlinkPeerSources = lib.mkOption { type = lib.types.str; readOnly = true; default = down.peerSources; };
  };
  config.assertions = [
    { assertion = up.usable && down.usable; message = "Gateway addresses must be usable IPv4 hosts."; }
    { assertion = router > up.first && router < up.last && router != up.host;
      message = "Uplink router must be a distinct usable host on the uplink subnet."; }
    { assertion = up.last < down.first || down.last < up.first;
      message = "Uplink and downlink subnets must not overlap."; }
  ];
}
