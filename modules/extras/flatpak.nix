{ inputs, ... }:
{
  flake.modules.nixos.flatpak =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.flatpak;
      inherit (config.modules.nixos) fonts;
    in
    {
      imports = [ inputs.nix-flatpak.nixosModules.nix-flatpak ];

      options.modules.nixos.flatpak = {
        enable = lib.mkEnableOption "Enable Flatpak support using nix-flatpak";

        packages = lib.mkOption {
          type = with lib.types; listOf (either str (attrsOf str));
          default = [ ];
          example = [
            "org.gnome.Calendar"
            {
              appId = "io.github.nolight132.sonora";
              origin = "sonora";
            }
          ];
          description = "Flatpaks to install: Flathub app IDs, or nix-flatpak packages (e.g. from another remote)";
        };

        remotes = lib.mkOption {
          type = with lib.types; attrsOf str;
          default = { };
          example.sonora = "https://sonorahq.github.io/sonora/sonora.flatpakrepo";
          description = "Remotes besides Flathub, by name: `.flatpakrepo` URLs (they carry the GPG key)";
        };
      };

      config = lib.mkIf cfg.enable {
        # Merged with each host's list (list definitions concatenate)
        modules.nixos.flatpak.packages = [
          "io.github.kolunmi.Bazaar"
          "com.github.tchx84.Flatseal"
        ];

        services.flatpak = {
          enable = true;
          # Not on activation: it would update on every boot and switch
          update.auto = {
            enable = true;
            onCalendar = "weekly";
          };

          inherit (cfg) packages;
          # mkOptionDefault keeps nix-flatpak's default Flathub remote
          remotes = lib.mkOptionDefault (
            lib.mapAttrsToList (name: location: { inherit name location; }) cfg.remotes
          );

          overrides = {
            writeMode = "replace";
            pruneUnmanagedOverrides = true;

            settings = {
              global = {
                Context.filesystems = [
                  "~/.icons:ro"
                  "~/.local/share/icons:ro"
                  "/nix/store:ro"
                ]
                ++ lib.optionals fonts.enable [ "~/.local/share/fonts:ro" ];

                # For Electron < 38; NIXOS_OZONE_WL is only read by nixpkgs' wrappers
                Environment.ELECTRON_OZONE_PLATFORM_HINT = "auto";
              };
            };
          };
        };

        # Needs Flathub: network-online.target can precede DNS over Wi-Fi, failing the boot-time run
        systemd.services =
          lib.genAttrs
            [
              "flatpak-managed-install"
              "flatpak-managed-install-timer"
            ]
            (_: {
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              preStart = ''
                for _ in $(seq 30); do
                  ${lib.getExe pkgs.getent} ahosts dl.flathub.org >/dev/null && break
                  sleep 1
                done
              '';
            });
      };
    };
}
