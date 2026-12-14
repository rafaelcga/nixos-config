{
  flake.modules.nixos.cosmic =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.cosmic;
      inherit (config.modules.nixos) fonts;
    in
    {
      options.modules.nixos.cosmic = {
        enable = lib.mkEnableOption "Enable COSMIC Desktop Environment";

        toolkit = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          description = ''
            COSMIC toolkit settings (com.system76.CosmicTk), RON values by key. Written on
            activation, so Settings can still change them until the next.
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        services = {
          displayManager.cosmic-greeter.enable = true;
          desktopManager.cosmic.enable = true;
          system76-scheduler.enable = lib.mkIf config.modules.nixos.cachyos-settings.enable false;
        };

        environment.cosmic.excludePackages = with pkgs; [
          cosmic-term
          cosmic-player
          cosmic-store
        ];

        # GTK and Qt (qtct) get the fonts and their size below
        modules.nixos.cosmic.toolkit = lib.mkIf fonts.enable (
          lib.mapAttrs
            (_: font: ''(family: "${font.family}", weight: Normal, stretch: Normal, style: Normal)'')
            {
              interface_font = fonts.sansSerif;
              monospace_font = fonts.monospace;
            }
        );

        home-manager.users.${userName} =
          { config, lib, ... }:
          {
            # The daemon only picks adw-gtk3 (its GTK 3 exports' target) from
            # /usr/share/themes; GTK 4 is left to it (it writes gtk.css)
            gtk = {
              enable = true;
              gtk3.theme = {
                name = "adw-gtk3-dark";
                package = pkgs.adw-gtk3;
              };
            };

            # GTK, Flatpaks and Firefox's UI; COSMIC only syncs these on font change
            dconf.settings."org/gnome/desktop/interface" = lib.mkIf fonts.enable {
              font-name = "${fonts.sansSerif.family} ${fonts.size}";
              monospace-font-name = "${fonts.monospace.family} ${fonts.size}";
            };

            # Family, size, then Qt's defaults (normal weight); quoted for QSettings
            qt.qt5ctSettings.Fonts = lib.mkIf fonts.enable {
              general = ''"${fonts.sansSerif.family},${fonts.size},-1,5,50,0,0,0,0,0"'';
              fixed = ''"${fonts.monospace.family},${fonts.size},-1,5,50,0,0,0,0,0"'';
            };
            qt.qt6ctSettings.Fonts = lib.mkIf fonts.enable {
              general = ''"${fonts.sansSerif.family},${fonts.size},-1,5,400,0,0,0,0,0,0,0,0,0,0,1"'';
              fixed = ''"${fonts.monospace.family},${fonts.size},-1,5,400,0,0,0,0,0,0,0,0,0,0,1"'';
            };

            # Only on change: COSMIC reacts to each write
            home.activation.cosmicToolkit = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              tk=${config.xdg.configHome}/cosmic/com.system76.CosmicTk/v1
              run mkdir -p "$tk"
              ${lib.concatLines (
                lib.mapAttrsToList (key: value: ''
                  if [ "$(cat "$tk/${key}" 2>/dev/null)" != ${lib.escapeShellArg value} ]; then
                    run sh -c 'printf %s "$1" > "$2"' _ ${lib.escapeShellArg value} "$tk/${key}"
                  fi
                '') cfg.toolkit
              )}
            '';

            # COSMIC's dconf profile reads its own database before Home Manager's: clear
            # Home Manager's keys from it (on the session bus, so running apps follow)
            home.activation.cosmicDconf =
              let
                dconf = lib.getExe pkgs.dconf;
                profile = pkgs.writeText "dconf-profile-cosmic-db" "user-db:cosmic\n";
                keys = lib.concatLists (
                  lib.mapAttrsToList (dir: lib.mapAttrsToList (key: _: "/${dir}/${key}")) config.dconf.settings
                );
              in
              lib.hm.dag.entryAfter [ "dconfSettings" ] ''
                bus=''${DBUS_SESSION_BUS_ADDRESS:-}
                if [ -z "$bus" ] && [ -S "/run/user/$(id -u)/bus" ]; then
                  bus="unix:path=/run/user/$(id -u)/bus"
                fi
                if [ -n "$bus" ]; then
                  for key in ${lib.escapeShellArgs keys}; do
                    if [ -n "$(DBUS_SESSION_BUS_ADDRESS="$bus" DCONF_PROFILE=${profile} ${dconf} read "$key")" ]; then
                      run env DBUS_SESSION_BUS_ADDRESS="$bus" DCONF_PROFILE=${profile} ${dconf} reset "$key"
                    fi
                  done
                fi
              '';
          };

        # The daemon's `flatpak override` for GTK exports is pruned by nix-flatpak
        services.flatpak = lib.mkIf config.modules.nixos.flatpak.enable {
          packages = [ "org.gtk.Gtk3theme.adw-gtk3-dark" ];
          overrides.settings.global.Context.filesystems = [
            "xdg-config/gtk-3.0:ro"
            "xdg-config/gtk-4.0:ro"
          ];
        };
      };
    };
}
