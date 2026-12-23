{ lib }:
let
  # Canonical dotted decimal only, so addresses are safe in nftables rules.
  parse = address:
    let parts = lib.splitString "." address;
    in if builtins.length parts == 4 &&
      lib.all (p: builtins.match "(0|[1-9][0-9]{0,2})" p != null &&
        builtins.fromJSON p <= 255) parts
    then lib.foldl' (n: p: n * 256 + builtins.fromJSON p) 0 parts
    else throw "Invalid IPv4 address";
  valid = address: (builtins.tryEval (parse address)).success;
  format = n: lib.concatStringsSep "." (map (factor:
    toString (builtins.div n factor - 256 * builtins.div n (factor * 256))
  ) [ 16777216 65536 256 1 ]);
  subnet = address: prefix:
    let
      host = parse address;
      size = lib.foldl' (n: _: n * 2) 1 (lib.range 1 (32 - prefix));
      first = builtins.div host size * size;
      last = first + size - 1;
      range = a: b: if a == b then format a else "${format a}-${format b}";
      ranges = lib.optional (first + 1 < host) (range (first + 1) (host - 1))
        ++ lib.optional (host < last - 1) (range (host + 1) (last - 1));
    in {
      inherit host first last;
      cidr = "${format first}/${toString prefix}";
      usable = host > first && host < last;
      # All usable hosts except the gateway itself (possibly two ranges).
      peerSources = if builtins.length ranges == 1 then builtins.head ranges
        else "{ ${lib.concatStringsSep ", " ranges} }";
    };
in { inherit parse valid subnet; }
