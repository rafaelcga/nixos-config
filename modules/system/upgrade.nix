{
  flake.modules.nixos.upgrade =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.upgrade;

      # `main` as of its last successful CI build (.github/workflows/build-flake.yml)
      flake = "github:rafaelcga/nixos-config/deployed";
      # Workaround: iets (as of 0e8784f) only evaluates local flakes, and plain Nix is ~9x slower.
      # REVIEW when iets updates: if `nix build --no-link --refresh ${flake}#<attr>` no longer
      # prints "iets: falling back to nix", drop this and use `nh os switch --refresh ${flake}`.
      # --refresh is needed either way: Nix caches the branch's commit for an hour
      localFlake = ''"path:$(nix flake prefetch --refresh --json ${flake} | ${lib.getExe pkgs.jq} -r .storePath)"'';
    in
    {
      options.modules.nixos.upgrade = {
        enable = lib.mkEnableOption "Enable auto-upgrade";
      };

      config = lib.mkMerge [
        {
          # Manual upgrades, without a checkout
          environment.shellAliases = {
            nh-switch = "nh os switch ${localFlake}";
            nh-boot = "nh os boot ${localFlake}";
          };
        }
        (lib.mkIf cfg.enable {
          modules.nixos.notify.onFailure = [ "nixos-upgrade" ];

          system.autoUpgrade = {
            enable = true;
            inherit flake;
            flags = [ "-L" ];

            dates = "04:00";
            randomizedDelaySec = "30min";
            fixedRandomDelay = true;
            allowReboot = true;
            rebootWindow = {
              lower = "04:00";
              upper = "06:00";
            };
            persistent = true;
          };
        })
      ];
    };
}
