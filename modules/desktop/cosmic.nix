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
      inherit (config.modules.nixos) fonts graphics;

      # Whichever GPU has the monitors, its driver is loaded before the login screen
      gpusInInitrd =
        graphics.enable
        && graphics.vendors != [ ]
        && lib.all (
          vendor:
          lib.elem
            {
              amd = "amdgpu";
              intel = "i915";
              nvidia = "nvidia_drm";
            }
            .${vendor}
            config.boot.initrd.kernelModules
        ) graphics.vendors;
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

        theme = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          example = {
            icon_theme = ''"Papirus-Dark"'';
          };
          description = ''
            Settings of the dark and light themes (com.system76.CosmicTheme), RON values by key.
            Written on activation, over the ones of an imported theme.
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        services = {
          displayManager.cosmic-greeter.enable = true;
          desktopManager.cosmic.enable = true;
          system76-scheduler.enable = lib.mkIf config.modules.nixos.cachyos-settings.enable false;
        };

        # The default, `idle`, waits up to 5 s for other boot jobs, which also gives the GPU time to load
        systemd.services.greetd.serviceConfig = lib.mkIf gpusInInitrd { Type = lib.mkForce "simple"; };

        environment.cosmic.excludePackages = with pkgs; [
          cosmic-term
          cosmic-player
          cosmic-store
        ];

        # Close can't be hidden
        modules.nixos.cosmic.toolkit = {
          show_minimize = "true";
          show_maximize = "true";
        };

        # GTK and Qt (qtct) get the fonts and their size below
        modules.nixos.cosmic.theme = lib.mkIf fonts.enable (
          lib.mapAttrs
            (_: font: ''(family: "${font.family}", weight: Normal, stretch: Normal, style: Normal)'')
            {
              font = fonts.sansSerif;
              mono_font = fonts.monospace;
            }
        );

        home-manager.users.${userName} =
          { config, lib, ... }:
          let
            # The daemon can't export it to GTK: its `gsettings` finds no schemas
            buttonLayout = ":minimize,maximize,close";
          in
          {
            # The daemon only picks adw-gtk3 from /usr/share/themes; it handles GTK 4 itself (gtk.css)
            gtk = {
              enable = true;
              gtk3.theme = {
                name = "adw-gtk3-dark";
                package = pkgs.adw-gtk3;
              };
              # For apps without the GSettings schemas
              gtk3.extraConfig.gtk-decoration-layout = buttonLayout;
              gtk4.extraConfig.gtk-decoration-layout = buttonLayout;
            };

            dconf.settings."org/gnome/desktop/wm/preferences".button-layout = buttonLayout;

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

            # After the theme's import, which resets the keys it doesn't have (icons, fonts)
            home.activation.cosmicSettings =
              let
                # Only on change: COSMIC reacts to each write
                write =
                  component: settings:
                  lib.optionalString (settings != { }) ''
                    dir=${config.xdg.configHome}/cosmic/com.system76.${component}
                    run mkdir -p "$dir"
                    ${lib.concatLines (
                      lib.mapAttrsToList (key: value: ''
                        if [ "$(cat "$dir/${key}" 2>/dev/null)" != ${lib.escapeShellArg value} ]; then
                          run sh -c 'printf %s "$1" > "$2"' _ ${lib.escapeShellArg value} "$dir/${key}"
                        fi
                      '') settings
                    )}
                  '';
              in
              lib.hm.dag.entryAfter [ "writeBoundary" "catppuccinCosmic" ] (
                write "CosmicTk/v1" cfg.toolkit
                # The builder too: Settings rebuilds the theme from it
                + lib.concatMapStrings (component: write "${component}/v2" cfg.theme) [
                  "CosmicTheme.Dark"
                  "CosmicTheme.Dark.Builder"
                  "CosmicTheme.Light"
                  "CosmicTheme.Light.Builder"
                ]
              );

            # COSMIC's own dconf database takes precedence: clear Home Manager's keys from it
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
