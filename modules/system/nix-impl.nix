{ inputs, ... }:
let
  nixImpl =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.nix-impl;

      substituters = [
        # Lower value means higher priority; default is 40
        "https://cache.nixos.org?priority=10"
        "https://nix-community.cachix.org"
        "https://rafaelcga.cachix.org"
        "https://cache.numtide.com"
      ];
    in
    {
      imports = [ inputs.iets.nixosModules.default ];

      # Upstream Nix runs the daemon; iets evaluates in front of it (as in CI)
      options.modules.nixos.nix-impl = {
        version = lib.mkOption {
          type = lib.types.enum [
            "stable"
            "latest"
            "git"
          ];
          default = "latest";
          description = "Nix version (nixpkgs' nixVersions: stable, latest, git)";
        };
      };

      config = {
        # Sets nix.package to Nix with iets under its command names
        iets.classic = {
          enable = true;
          nix = pkgs.nixVersions.${cfg.version};
        };

        nix = {
          settings = {
            # Default (64 MiB) fills up on large cache downloads, stalling them
            download-buffer-size = 256 * 1024 * 1024;

            experimental-features = [
              "nix-command"
              "flakes"
            ];

            # `trusted-users` stays root-only: trusted users can skip signature checks or
            # add caches (root without sudo). Only wheel may use the daemon at all
            allowed-users = [
              "root"
              "@wheel"
            ];

            # Used for all builds; also trusted-substituters so users can opt in explicitly
            # (e.g. a flake's `nixConfig.extra-substituters`)
            inherit substituters;
            trusted-substituters = substituters;
            trusted-public-keys = [
              "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
              "rafaelcga.cachix.org-1:rwBDDlTDx0rxoecuMjIx6yxPQU+0nc49Y7d04OaklG0="
              "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
            ];
          };
          # Uses programs.nh.clean as garbage collector instead
          # gc = {
          #   automatic = true;
          #   dates = "weekly";
          #   options = "--delete-older-than 7d";
          # };

          # Weekly hard-linking instead of `auto-optimise-store`, which slows every build
          optimise = {
            automatic = !config.boot.isContainer;
            dates = [ "weekly" ];
          };
        };

        programs.nh = lib.mkIf (!config.boot.isContainer) {
          enable = true;
          clean = {
            enable = true; # nh clean as a service
            extraArgs = "--keep-since 4d --keep 3";
          };
        };
      };
    };
in
{
  flake.modules.nixos.nix-impl =
    { config, ... }:
    {
      imports = [ nixImpl ];

      # nspawn containers get the host's Nix setup
      modules.nixos.containers.nspawnModules = [
        {
          imports = [ nixImpl ];
          modules.nixos.nix-impl = config.modules.nixos.nix-impl;
        }
      ];
    };
}
