{
  flake.modules.nixos.catppuccin =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      inherit (config.catppuccin) flavor accent;
      inherit (config.modules.nixos.catppuccin) colorScheme;
    in
    {
      config = lib.mkIf config.modules.nixos.cosmic.enable {
        qt.style = "kvantum"; # qt5ct (COSMIC default) + Kvantum, themed below

        # Export the theme to GTK and match the GTK icon theme
        modules.nixos.cosmic.toolkit = {
          apply_theme_global = "true";
          icon_theme = ''"${config.home-manager.users.${userName}.gtk.iconTheme.name}"'';
        };

        # KDE/Kirigami apps (e.g. EasyEffects) take colours from KColorScheme, which
        # outside Plasma falls back to Breeze unless [UiSettings] names a scheme
        environment = {
          systemPackages = [ pkgs.catppuccin-kde ];
          etc."xdg/kdeglobals".source = pkgs.runCommand "kdeglobals-${colorScheme}" { } ''
            cat ${pkgs.catppuccin-kde}/share/color-schemes/${colorScheme}.colors > $out
            printf '\n[UiSettings]\nColorScheme=%s\n' ${colorScheme} >> $out
          '';
        };

        home-manager.users.${userName} =
          { config, lib, ... }:
          let
            # catppuccin/nix has no COSMIC module yet (catppuccin/nix#549)
            mode = if flavor == "latte" then "Light" else "Dark";
            theme = "${pkgs.local.catppuccin-cosmic}/share/catppuccin-cosmic/cosmic-settings/catppuccin-${flavor}-${accent}+round.ron";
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
            '';
          };
      };
    };
}
