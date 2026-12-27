{
  flake.modules.nixos.upgrade =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.upgrade;
    in
    {
      options.modules.nixos.upgrade = {
        enable = lib.mkEnableOption "Enable auto-upgrade";
      };

      config = lib.mkIf cfg.enable {
        modules.nixos.notify.onFailure = [ "nixos-upgrade" ];

        system.autoUpgrade = {
          enable = true;
          # `main` as of its last successful CI build (.github/workflows/build-flake.yml)
          flake = "github:rafaelcga/nixos-config/deployed";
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
      };
    };
}
