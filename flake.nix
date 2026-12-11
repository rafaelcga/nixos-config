{
  description = "The horrors are never ending, yet I remain silly";

  outputs =
    inputs@{ flake-parts, ... }:
    let
      flakeMeta = {
        users = {
          rafael = {
            description = "Rafa Giménez";
          };
        };

        hosts = {
          fractal = {
            user = "rafael";
            system = "x86_64-linux";
          };
          beelink = {
            user = "rafael";
            system = "x86_64-linux";
          };
        };

        linuxVersion = "7.3";
        stateVersion = "26.11";
      };
    in
    flake-parts.lib.mkFlake
      {
        inherit inputs;
        specialArgs = { inherit flakeMeta; };
      }
      {
        imports = [ ./parts ];
        systems = [ "x86_64-linux" ];
      };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko/latest";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    catppuccin = {
      url = "github:catppuccin/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    musnix = {
      url = "github:musnix/musnix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-flatpak.url = "github:gmodena/nix-flatpak";

    # Own nixpkgs on purpose: keeps cache.numtide.com hits
    iets.url = "github:numtide/iets";

    # Latest release; own nixpkgs on purpose: keeps sonora.cachix.org hits
    sonora.url = "github:sonorahq/sonora/stable";
  };
}
