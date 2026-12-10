{
  config,
  lib,
  pkgs,
  userName,
  ...
}:
let
  cfg = config.modules.nixos.fonts;
  user = config.users.users.${userName};
in
{
  options.modules.nixos.fonts = {
    enable = lib.mkEnableOption "Install a default set of fonts";
  };

  config = lib.mkIf cfg.enable {
    fonts = {
      fontDir.enable = true;
      packages = with pkgs; [
        corefonts
        vista-fonts
        liberation_ttf
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-cjk-serif
        noto-fonts-color-emoji
        noto-fonts-monochrome-emoji
        atkinson-hyperlegible-next
        nerd-fonts.jetbrains-mono
      ];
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
}
