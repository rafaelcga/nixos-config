{ inputs, ... }:
{
  flake.modules.nixos.nix-impl =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.nix-impl;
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
            # The default (1 MiB) fills up on large cache downloads, stalling them
            download-buffer-size = 256 * 1024 * 1024;

            experimental-features = [
              "nix-command"
              "flakes"
            ];

            # `trusted-users` stays root-only: they can skip signature checks (root without sudo)
            allowed-users = [
              "root"
              "@wheel"
            ];

            # Also trusted, so users can opt in explicitly (e.g. a flake's `extra-substituters`)
            trusted-substituters = config.nix.settings.substituters;
            substituters = [
              # Lower value means higher priority; default is 40
              "https://cache.nixos.org?priority=10"
              "https://nix-community.cachix.org"
              "https://rafaelcga.cachix.org"
              "https://cache.numtide.com"
            ];
            trusted-public-keys = [
              "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
              "rafaelcga.cachix.org-1:rwBDDlTDx0rxoecuMjIx6yxPQU+0nc49Y7d04OaklG0="
              "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
            ];
          };

          # Weekly hard-linking instead of `auto-optimise-store`, which slows every build
          optimise = {
            automatic = true;
            dates = [ "weekly" ];
          };
        };

        # Builds yield the CPU to everything else. Not `daemonCPUSchedPolicy`: scx_lavd ignores `batch`
        systemd.services.nix-daemon.serviceConfig.Nice = 10;

        programs.nh = {
          enable = true;
          clean = {
            enable = true;
            extraArgs = "--keep-since 4d --keep 3";
          };
        };
      };
    };
}
