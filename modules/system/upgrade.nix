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
      # A local copy: iets can't evaluate remote flakes, and plain Nix is far slower.
      # --refresh: Nix caches the branch's commit for an hour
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
