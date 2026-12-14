{
  flake.modules.nixos.fonts =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.fonts;
      user = config.users.users.${userName};
    in
    {
      options.modules.nixos.fonts = {
        enable = lib.mkEnableOption "Install a default set of fonts";

        sansSerif = {
          family = lib.mkOption {
            type = lib.types.str;
            default = "Atkinson Hyperlegible Next";
            description = "Sans-serif font";
          };

          package = lib.mkOption {
            type = lib.types.package;
            default = pkgs.atkinson-hyperlegible-next;
            description = "Sans-serif font's package";
          };
        };

        serif = {
          family = lib.mkOption {
            type = lib.types.str;
            default = "Noto Serif";
            description = "Serif font";
          };

          package = lib.mkOption {
            type = lib.types.package;
            default = pkgs.noto-fonts;
            description = "Serif font's package";
          };
        };

        # Points, as a string (Nix prints floats with six decimals). COSMIC's 14 px at 96 DPI,
        # so GTK, Qt, Firefox's UI, the terminal and the editor match libcosmic's apps
        size = lib.mkOption {
          type = lib.types.str;
          default = "10.5";
          description = "UI and monospace font size, in points";
        };

        # Also the terminal's and the editor's. Upstream's Nerd Font build: every weight,
        # which Nerd Fonts' own patch drops some of
        monospace = {
          family = lib.mkOption {
            type = lib.types.str;
            default = "Monaspace Neon NF";
            description = "Monospace font";
          };

          package = lib.mkOption {
            type = lib.types.package;
            default = pkgs.monaspace;
            description = "Monospace font's package";
          };
        };
      };

      config = lib.mkIf cfg.enable {
        fonts = {
          fontDir.enable = true;
          # DejaVu, FreeFont, TeX Gyre, Liberation, Unifont, Noto CJK and Noto Color Emoji
          enableDefaultPackages = true;
          packages = with pkgs; [
            corefonts
            vista-fonts
            noto-fonts
            noto-fonts-monochrome-emoji
            cfg.sansSerif.package
            cfg.serif.package
            cfg.monospace.package
          ];
          fontconfig.defaultFonts = {
            sansSerif = [ cfg.sansSerif.family ];
            serif = [ cfg.serif.family ];
            monospace = [ cfg.monospace.family ];
          };
        };

        systemd.services.copy-link-fonts = {
          description = "Copies system fonts to user's home";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            User = user.name;
            Group = user.group;
            ExecStart =
              let
                localFontDir = "${user.home}/.local/share/fonts";
                pastLocalFontDir = "${user.home}/.fonts";
              in
              lib.getExe (
                pkgs.writeShellApplication {
                  name = "copy-link-fonts-script";
                  runtimeInputs = with pkgs; [
                    coreutils
                    findutils
                  ];
                  text = ''
                    src=/run/current-system/sw/share/X11/fonts
                    stamp="${localFontDir}/.nix-fonts-stamp"

                    # Every entry links into the store: the link targets identify the fonts
                    current="$(find -H "$src" -mindepth 1 -maxdepth 1 -printf '%f %l\n' | sort | sha256sum | cut -d' ' -f1)"

                    if [[ -f $stamp && "$(<"$stamp")" == "$current" ]]; then
                      echo "Fonts unchanged, nothing to copy"
                    else
                      rm -rf "${localFontDir}"
                      mkdir -p "${localFontDir}"
                      cp -rL "$src/." "${localFontDir}"
                      chmod -R 755 "${localFontDir}"
                      echo "$current" >"$stamp"
                    fi

                    if [[ ! -L "${pastLocalFontDir}" ]]; then
                      rm -rf "${pastLocalFontDir}"
                      ln -s "${localFontDir}" "${pastLocalFontDir}"
                    fi
                  '';
                }
              );
          };
        };
      };
    };
}
