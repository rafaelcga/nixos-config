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
                # Its Firefox Color settings replace any existing ones
                { catppuccin.firefox.force = true; }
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
          (lib.mkIf config.modules.nixos.cosmic.enable {
            qt.style = "kvantum"; # qt5ct (COSMIC default) + Kvantum, themed below

            # KDE/Kirigami apps (e.g. EasyEffects) take colours from KColorScheme, which
            # outside Plasma falls back to Breeze unless [UiSettings] names a scheme
            environment = {
              systemPackages = [ pkgs.catppuccin-kde ];
              etc."xdg/kdeglobals".source = pkgs.runCommand "kdeglobals-${cfg.colorScheme}" { } ''
                cat ${pkgs.catppuccin-kde}/share/color-schemes/${cfg.colorScheme}.colors > $out
                printf '\n[UiSettings]\nColorScheme=%s\n' ${cfg.colorScheme} >> $out
              '';
            };

            home-manager.users.${userName} =
              { config, lib, ... }:
              let
                # catppuccin/nix has no COSMIC module yet (catppuccin/nix#549)
                mode = if cfg.flavor == "latte" then "Light" else "Dark";
                theme = "${pkgs.local.catppuccin-cosmic}/share/catppuccin-cosmic/cosmic-settings/catppuccin-${cfg.flavor}-${cfg.accent}+round.ron";
                cosmicDir = "${config.xdg.configHome}/cosmic";
                iconTheme = config.gtk.iconTheme.name;
              in
              {
                qt = {
                  enable = true;
                  platformTheme.name = "qtct";
                  style.name = "kvantum";
                  qt5ctSettings.Appearance.icon_theme = iconTheme;
                  qt6ctSettings.Appearance.icon_theme = iconTheme;
                };

                # COSMIC builds its theme from the builder only on import, so import it
                # (again) whenever the active theme isn't this one
                home.activation.catppuccinCosmic = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                  current=$(cat "$(ls -d ${cosmicDir}/com.system76.CosmicTheme.${mode}/v* 2>/dev/null | sort -V | tail -1)/name" 2>/dev/null || true)
                  expected=$(grep -m1 -o 'name: "[^"]*"' "${theme}" | cut -d' ' -f2)
                  if [ "$current" != "$expected" ]; then
                    run ${lib.getExe' pkgs.cosmic-settings "cosmic-settings"} appearance import "${theme}"
                  fi

                  # Toolkit: export the theme to GTK and match the GTK icon theme
                  tk=${cosmicDir}/com.system76.CosmicTk/v1
                  setTk() {
                    if [ "$(cat "$tk/$1" 2>/dev/null)" != "$2" ]; then
                      run mkdir -p "$tk"
                      run sh -c 'printf %s "$1" > "$2"' _ "$2" "$tk/$1"
                    fi
                  }
                  setTk apply_theme_global true
                  setTk icon_theme '"${iconTheme}"'
                '';
              };
          })
        ]
      ))
    ];
}
