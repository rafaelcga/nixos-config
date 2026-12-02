{
  inputs,
  config,
  lib,
  pkgs,
  userName,
  ...
}:
let
  cfg = config.modules.nixos.catppuccin;
in
{
  imports = [ inputs.catppuccin.nixosModules.catppuccin ];

  options.modules.nixos.catppuccin = {
    enable = lib.mkEnableOption "Enable Catppuccin theme flake";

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
        utils = import "${inputs.self}/lib/utils.nix" { inherit lib; };
        upperFlavor = utils.capitalizeFirst cfg.flavor;
        upperAccent = utils.capitalizeFirst cfg.accent;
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
  };

  config =
    let
      themeConfig = {
        catppuccin = {
          enable = cfg.enable;
          autoEnable = cfg.enable;
          inherit (cfg) flavor accent;
        };
      };
    in
    lib.mkMerge [
      # Unconditional: the upstream module is always imported, even when disabled
      {
        catppuccin = {
          enable = cfg.enable;
          autoEnable = cfg.enable;
        };
      }
      (lib.mkIf cfg.enable (
        lib.mkMerge [
          themeConfig
          # System-level: the daemon ignores user caches (only root is trusted)
          { catppuccin.cache.enable = true; }
          (lib.mkIf config.modules.nixos.papirus.enable {
            modules.nixos.papirus.package = pkgs.catppuccin-papirus-folders.override {
              inherit (cfg) accent flavor;
            };
          })
          {
            home-manager.users.${userName} = {
              imports = [ inputs.catppuccin.homeModules.catppuccin ];

              config = lib.mkMerge [
                themeConfig
                (lib.mkIf config.modules.nixos.plasma.enable {
                  qt = {
                    enable = true;
                    platformTheme = {
                      name = "kde";
                      package = with pkgs; [
                        catppuccin-kde
                        catppuccin-kvantum
                        catppuccin-qt5ct
                      ];
                    };
                    style.name = "kvantum";
                  };
                })
              ];
            };
          }
        ]
      ))
    ];
}
