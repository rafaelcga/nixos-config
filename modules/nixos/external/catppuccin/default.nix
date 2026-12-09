{
  inputs,
  config,
  lib,
  userName,
  localLib,
  ...
}:
let
  cfg = config.modules.nixos.catppuccin;

  themeConfig.catppuccin = {
    enable = true;
    autoEnable = true;
    inherit (cfg) flavor accent;
  };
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
  ];

  options.modules.nixos.catppuccin = {
    flavor = lib.mkOption {
      type = lib.types.enum [
        "latte"
        "frappe"
        "macchiato"
        "mocha"
      ];
      default = "frappe";
      description = "Theme flavor (latte, frappe, macchiato, mocha)";
    };

    accent = lib.mkOption {
      type = lib.types.enum [
        "blue"
        "flamingo"
        "green"
        "lavender"
        "maroon"
        "mauve"
        "peach"
        "pink"
        "red"
        "rosewater"
        "sapphire"
        "sky"
        "teal"
        "yellow"
      ];
      default = "teal";
      description = "Accent color";
    };

    themeName =
      let
        upperFlavor = localLib.capitalizeFirst cfg.flavor;
        upperAccent = localLib.capitalizeFirst cfg.accent;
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
      default = (lib.importJSON "${config.catppuccin.sources.palette}/palette.json").${cfg.flavor};
      readOnly = true;
      description = "The flavor's palette: `dark` and `colors.<name>.{hex,rgb}`";
    };
  };

  config = lib.mkMerge [
    themeConfig
    {
      # System-level: the daemon ignores user caches (only root is trusted)
      catppuccin.cache.enable = true;

      home-manager.users.${userName} = {
        imports = [
          inputs.catppuccin.homeModules.catppuccin
          ./firefox.nix
        ];

        config = themeConfig;
      };
    }
  ];
}
