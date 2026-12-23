{ pkgs, alternate ? false }:
let
  up = if alternate then {
    gateway = "172.20.5.70"; prefix = 26; cidr = "172.20.5.64/26";
    router = "172.20.5.65"; client = "172.20.5.104";
  } else {
    gateway = "192.168.1.7"; prefix = 24; cidr = "192.168.1.0/24";
    router = "192.168.1.1"; client = "192.168.1.104";
  };
  down = if alternate then {
    gateway = "10.44.8.17"; prefix = 27; cidr = "10.44.8.0/27";
    client = "10.44.8.10"; spoof = "10.44.8.25";
  } else {
    gateway = "10.10.0.1"; prefix = 24; cidr = "10.10.0.0/24";
    client = "10.10.0.10"; spoof = "10.10.0.250";
  };
in pkgs.testers.runNixOSTest {
  name = if alternate then "gateway-boundary-alternate" else "gateway-boundary";
  nodes = {
    gateway = { lib, ... }: {
      imports = [ ../gateway/boundary.nix ];
      options.myHost = {
        uplinkInterface = lib.mkOption { type = lib.types.str; };
        downlinkInterface = lib.mkOption { type = lib.types.str; };
      };
      config = {
        myHost = {
          uplinkInterface = "eth1";
          downlinkInterface = "eth2";
        } // lib.optionalAttrs alternate {
          uplinkAddress = up.gateway;
          uplinkPrefixLength = up.prefix;
          uplinkGateway = up.router;
          downlinkAddress = down.gateway;
          downlinkPrefixLength = down.prefix;
        };
        virtualisation.vlans = [ 1 2 ];
        networking = {
          useDHCP = false;
          enableIPv6 = false;
          interfaces.eth1.ipv4.addresses = lib.mkForce [{ address = up.gateway; prefixLength = up.prefix; }];
          interfaces.eth2.ipv4.addresses = lib.mkForce [{ address = down.gateway; prefixLength = down.prefix; }];
          nftables.enable = true;
          firewall.enable = true;
        };
        environment.systemPackages = [ pkgs.nftables ];
        # A distinct generation forces the real nftables reload path without
        # granting any additional access.
        specialisation.boundary-test.configuration = {
          networking.nftables.tables.gw-boundary.content = lib.mkAfter "chain test_generation_marker {}";
        };
      };
    };
    home = { lib, ... }: {
      virtualisation.vlans = [ 1 ];
      networking.useDHCP = false;
      networking.interfaces.eth1.ipv4.addresses = lib.mkForce [{ address = up.client; prefixLength = up.prefix; }];
      networking.firewall.enable = false;
      environment.systemPackages = [ pkgs.tcpdump ];
    };
    cluster = { lib, ... }: {
      virtualisation.vlans = [ 2 ];
      networking.useDHCP = false;
      networking.interfaces.eth1.ipv4.addresses = lib.mkForce [{ address = down.client; prefixLength = down.prefix; }];
      networking.firewall.enable = false;
      environment.systemPackages = [ pkgs.tcpdump ];
    };
  };
  testScript = ''
    import re

    start_all()
    gateway.wait_for_unit("nftables.service")
    for node in (gateway, home, cluster):
        node.wait_for_unit("network.target")
    home.succeed("ip route replace ${down.cidr} via ${up.gateway} dev eth1")
    cluster.succeed("ip route replace ${up.cidr} via ${down.gateway} dev eth1")
    home.wait_until_succeeds("ping -c1 -W1 ${up.gateway}")
    cluster.wait_until_succeeds("ping -c1 -W1 ${down.gateway}")

    def forwarding(value):
        gateway.succeed(f"test $(cat /proc/sys/net/ipv4/ip_forward) = {value}")

    def counter(chain, pattern):
        rules = gateway.succeed(f"nft list chain inet gw-boundary {chain}")
        line = next(line for line in rules.splitlines() if pattern in line)
        match = re.search(r"counter packets (\d+)", line)
        assert match is not None, f"Missing packet counter: {line}"
        return int(match.group(1))

    def blocked(check_counter=False):
        if check_counter:
            # The first counter belongs to invalid; inspect the final drop instead.
            rules = gateway.succeed("nft list chain inet gw-boundary forward")
            before = int(re.findall(r"counter packets (\d+)", rules)[-1])
        home.fail("ping -c1 -W1 ${down.client}")
        cluster.fail("ping -c1 -W1 ${up.client}")
        if check_counter:
            rules = gateway.succeed("nft list chain inet gw-boundary forward")
            assert int(re.findall(r"counter packets (\d+)", rules)[-1]) == before + 2

    def healthy():
        gateway.wait_for_unit("nftables.service")
        forwarding(1)
        gateway.succeed("nft list chain inet gw-boundary forward | grep 'policy drop'")
        blocked(True)

    with subtest("normal start and both directions"):
        healthy()

    with subtest("second usable cluster source"):
        cluster.succeed("ip addr add ${down.spoof}/32 dev eth1")
        cluster.succeed("ping -I ${down.spoof} -c1 -W1 ${down.gateway}")
        cluster.succeed("ip addr del ${down.spoof}/32 dev eth1")

    with subtest("source guards"):
        for node, iface, source, target in (
            (cluster, "eth2", "192.0.2.10", "${down.gateway}"),
            (home, "eth1", "${down.spoof}", "${up.gateway}"),
        ):
            before = counter("source_guard", f'iifname "{iface}"')
            node.succeed(f"ip addr add {source}/32 dev eth1")
            node.fail(f"ping -I {source} -c1 -W1 {target}")
            node.succeed(f"ip addr del {source}/32 dev eth1")
            assert counter("source_guard", f'iifname "{iface}"') == before + 1

    with subtest("normal reload"):
        gateway.succeed("systemctl reload nftables")
        healthy()

    # The stock loader includes this runtime file in its atomic transaction.
    # Corrupt only the VM copy; do not modify a store path or production unit.
    state = "/var/lib/nftables/deletions.nft"
    backup = "/run/nftables-deletions.good"
    with subtest("actual loader failure on reload"):
        gateway.succeed(f"cp {state} {backup}")
        gateway.succeed(f"printf '\\ninvalid nft syntax !!!\\n' >> {state}")
        gateway.fail("systemctl reload nftables")
        forwarding(0)
        gateway.succeed("nft list chain inet gw-boundary forward | grep 'policy drop'")
        blocked()
        gateway.succeed(f"cp {backup} {state}")
        gateway.succeed("systemctl reload nftables")
        healthy()

    with subtest("stop and failed start"):
        gateway.succeed("systemctl stop nftables")
        forwarding(0)
        gateway.fail("nft list table inet gw-boundary")
        blocked()
        gateway.succeed(f"printf 'invalid nft syntax !!!\\n' > {state}")
        gateway.fail("systemctl start nftables")
        forwarding(0)
        blocked()
        gateway.succeed(f"rm -f {state}")
        gateway.succeed("systemctl reset-failed nftables")
        gateway.succeed("systemctl start nftables")
        healthy()

    # Run probes only after the exact-counter tests, so background traffic
    # cannot change their expected counts. Capture both directions at each
    # endpoint; outgoing echo requests are the positive capture control.
    def start_probes(node, source, target):
        node.succeed(
            "systemd-run --unit=boundary-capture -- "
            "tcpdump -U -n -i eth1 -w /tmp/boundary.pcap "
            f"'icmp and icmp[0] = 8 and ((src host {source} and dst host {target}) "
            f"or (src host {target} and dst host {source}))'"
        )
        node.wait_until_succeeds("journalctl -u boundary-capture --no-pager | grep 'listening on eth1'")
        node.succeed(
            "systemd-run --unit=boundary-probe -- "
            f"ping -n -i 0.1 -I {source} {target}"
        )
        node.wait_until_succeeds(
            f"tcpdump -nr /tmp/boundary.pcap 'src host {source}' 2>/dev/null | grep 'echo request'"
        )

    def stop_probes(node, source, target):
        node.succeed("systemctl stop boundary-probe")
        node.succeed("systemctl stop boundary-capture")
        node.succeed("journalctl -u boundary-capture --no-pager | grep '0 packets dropped by kernel'")
        sent = node.succeed(
            f"tcpdump -nr /tmp/boundary.pcap 'src host {source}' 2>/dev/null | wc -l"
        )
        received = node.succeed(
            f"tcpdump -nr /tmp/boundary.pcap 'src host {target}' 2>/dev/null | wc -l"
        )
        assert int(sent) >= 10, f"Insufficient probe traffic: {sent}"
        assert int(received) == 0, f"Forbidden packets reached endpoint: {received}"

    with subtest("continuous non-leak across reload, stop, start and reboot"):
        start_probes(home, "${up.client}", "${down.client}")
        start_probes(cluster, "${down.client}", "${up.client}")
        gateway.succeed("systemctl reload nftables")
        forwarding(1)
        gateway.succeed("systemctl stop nftables")
        forwarding(0)
        gateway.succeed("systemctl start nftables")
        forwarding(1)
        gateway.shutdown()
        gateway.start()
        gateway.wait_for_unit("nftables.service")
        forwarding(1)
        home.wait_until_succeeds("ping -c1 -W1 ${up.gateway}")
        cluster.wait_until_succeeds("ping -c1 -W1 ${down.gateway}")

    with subtest("generation transition and same-generation reapply"):
        gateway.succeed("readlink -f /run/current-system > /tmp/base-system")
        gateway.succeed("$(cat /tmp/base-system)/specialisation/boundary-test/bin/switch-to-configuration test")
        gateway.succeed("nft list chain inet gw-boundary test_generation_marker")
        forwarding(1)
        gateway.succeed("$(cat /tmp/base-system)/specialisation/boundary-test/bin/switch-to-configuration test")
        forwarding(1)
        gateway.succeed("$(cat /tmp/base-system)/bin/switch-to-configuration test")
        gateway.fail("nft list chain inet gw-boundary test_generation_marker")
        forwarding(1)

    with subtest("endpoint capture and post-transition regression"):
        stop_probes(home, "${up.client}", "${down.client}")
        stop_probes(cluster, "${down.client}", "${up.client}")
        healthy()
  '';
}
