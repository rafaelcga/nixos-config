{
  inputs,
  config,
  lib,
  userName,
  localLib,
  ...
}:
let
  inherit (config.catppuccin) flavor accent;
  cfg = config.modules.nixos.catppuccin;
in
{
  imports = [
    inputs.catppuccin.nixosModules.catppuccin
    # Themes catppuccin/nix doesn't cover
    ./cosmic.nix
    ./homepage.nix
    ./jellyfin.nix
    ./kde.nix
    ./papirus.nix
    ./qbittorrent.nix
    ./sonora.nix
    ./telegram
    ./trilium
  ];

  options.modules.nixos.catppuccin = {
    themeName =
      let
        upperFlavor = localLib.capitalizeFirst flavor;
        upperAccent = localLib.capitalizeFirst accent;
      in
      lib.mkOption {
        type = lib.types.str;
        default = "Catppuccin-${upperFlavor}-${upperAccent}";
        readOnly = true;
      };

    colorScheme = lib.mkOption {
      type = lib.types.str;
      default = lib.replaceStrings [ "-" ] [ "" ] cfg.themeName;
      readOnly = true;
    };

    palette = lib.mkOption {
      type = lib.types.attrs;
      default = (lib.importJSON "${config.catppuccin.sources.palette}/palette.json").${flavor};
      readOnly = true;
      description = "The flavor's palette: `dark` and `colors.<name>.{hex,rgb}`";
    };
  };

  # Upstream's `flavor`/`accent` are the settings. `autoEnable` is set explicitly:
  # catppuccin/nix warns while it's left to its default
  config = {
    catppuccin = {
      enable = true;
      autoEnable = true;
      flavor = lib.mkDefault "frappe";
      accent = lib.mkDefault "teal";
      # System-level: the daemon ignores user caches (only root is trusted)
      cache.enable = true;
    };

    home-manager.users.${userName} = {
      imports = [
        inputs.catppuccin.homeModules.catppuccin
        ./firefox.nix
      ];

      catppuccin = {
        enable = true;
        autoEnable = true;
        inherit flavor accent;
      };
    };
  };
}
