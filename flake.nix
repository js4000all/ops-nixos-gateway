{
  description = "NixOS provisioning for gw0";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, disko, ... }: {
    nixosConfigurations.gw0 = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./gateway/configuration.nix
        disko.nixosModules.disko
        ./gateway/disk-config.nix
      ];
    };

    nixosConfigurations.gw0-installer = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {
        gatewayConfig = self.nixosConfigurations.gw0.config;
        gatewaySystem = self.nixosConfigurations.gw0.config.system.build.toplevel;
        diskoPackage = disko.packages.x86_64-linux.disko;
      };
      modules = [
        (nixpkgs + "/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix")
        ./installer/iso.nix
        ./installer/live-network.nix
        ./installer/offline-install.nix
      ];
    };

    checks.x86_64-linux.gateway-boundary = import ./tests/boundary.nix {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    };

    checks.x86_64-linux.gateway-boundary-alternate = import ./tests/boundary.nix {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      alternate = true;
    };
    checks.x86_64-linux.gateway-network-options = import ./tests/network-options.nix {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    };

    # Use the exact disko input pinned by flake.lock during installation.
    packages.x86_64-linux.disko = disko.packages.x86_64-linux.disko;
  };
}
