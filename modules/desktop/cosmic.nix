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
            # cosmic-settings-daemon only selects adw-gtk3 (which its GTK 3 colour exports
            # target) when it is under /usr/share/themes. GTK 4 is left unmanaged: the
            # daemon writes its gtk.css
            gtk = {
              enable = true;
              gtk3.theme = {
                name = "adw-gtk3-dark";
                package = pkgs.adw-gtk3;
              };
            };

            # GTK (and Flatpaks, through the settings portal) read these, which COSMIC only
            # syncs when the font is changed in Settings (keeping the size). Firefox sizes its
            # UI from font-name too
            dconf.settings."org/gnome/desktop/interface" = lib.mkIf fonts.enable {
              font-name = "${fonts.sansSerif.family} ${fonts.size}";
              monospace-font-name = "${fonts.monospace.family} ${fonts.size}";
            };

            # Qt 5's and 6's font strings: family, point size, then Qt's defaults (normal
            # weight), quoted for QSettings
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

            # COSMIC's dconf profile reads its own database (user-db:cosmic) over Home
            # Manager's (user-db:user): clear the keys Home Manager sets from it, on the
            # session's bus so running apps follow
            home.activation.cosmicDconf = lib.hm.dag.entryAfter [ "dconfSettings" ] ''
              keys="$newGenPath/state/dconf-keys.json"
              bus=/run/user/$(id -u)/bus
              if [ -z "''${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -S "$bus" ]; then
                export DBUS_SESSION_BUS_ADDRESS="unix:path=$bus"
              fi
              # Without a session (first boot), COSMIC's database doesn't exist yet
              if [ -f "$keys" ] && [ -n "''${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
                profile=$(mktemp)
                echo user-db:cosmic > "$profile"
                for key in $(${lib.getExe pkgs.jq} -r '.[]' "$keys"); do
                  if [ -n "$(DCONF_PROFILE="$profile" ${lib.getExe pkgs.dconf} read "$key")" ]; then
                    run env DCONF_PROFILE="$profile" ${lib.getExe pkgs.dconf} reset "$key"
                  fi
                done
                rm -f "$profile"
              fi
            '';
          };

        # The daemon exposes its GTK exports to Flatpaks through `flatpak override`,
        # which nix-flatpak prunes: declare them instead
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
