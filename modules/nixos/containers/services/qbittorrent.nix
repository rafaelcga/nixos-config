{
  config,
  lib,
  pkgs,
  userName,
  ...
}:
let
  cfg = config.modules.nixos.containers.services.qbittorrent;
  servarr = config.modules.nixos.containers.services.servarr;
  inherit (config.modules.nixos.containers) user;

  # Replaced at service start with the PBKDF2 hash from sops
  passwordSecret = config.sops.secrets."qbittorrent/password_hash".path;
  passwordPlaceholder = "@QBITTORRENT_PASSWORD_HASH@";

  # Catppuccin through theme.park (the port's WebUI route, like its Docker mod): the
  # running version's WebUI, served as alternative UI with the stylesheet bundled
  webui =
    let
      inherit (config.modules.nixos.catppuccin) flavor accent;
      inherit (config.containers.qbittorrent.config.services.qbittorrent) package;
      palette = (lib.importJSON "${config.catppuccin.sources.palette}/palette.json").${flavor};
      hex = name: palette.colors.${name}.hex;
      inherit (palette.colors.${accent}) rgb;
      css = "${pkgs.local.theme-park}/share/theme-park/css";

      overrides = pkgs.writeText "qbittorrent-catppuccin-overrides.css" ''
        /* The theme options hardcode a blue accent */
        :root {
          --accent-color: ${toString rgb.r}, ${toString rgb.g}, ${toString rgb.b};
          --link-color-hover: ${hex accent};
        }

        /* qBittorrent's own palette, used by newer elements (e.g. the sticky table
           header) that the theme.park base predates; both colour schemes */
        :root,
        :root.dark {
          --color-text-default: ${hex "text"};
          --color-text-disabled: ${hex "overlay0"};
          --color-background-primary: ${hex "base"};
          --color-background-popup: ${hex "mantle"};
          --color-background-default: ${hex "surface0"};
          --color-border-default: ${hex "surface1"};
          color-scheme: ${if palette.dark then "dark" else "light"};
        }
      '';
    in
    pkgs.runCommand "qbittorrent-webui-catppuccin" { } ''
      mkdir $out
      cp -r --no-preserve=mode ${package.src}/src/webui/www/{private,public} $out

      {
        cat ${css}/defaults/{placeholders,transparent}.css
        grep -v '^@import' ${css}/base/qbittorrent/qbittorrent-base.css
        cat ${css}/community-theme-options/catppuccin-${flavor}.css ${overrides}
      } >$out/public/css/catppuccin.css
      cp $out/public/css/catppuccin.css $out/private/css/

      find $out -name '*.html' -exec \
        sed -i 's|</body>|<link rel="stylesheet" href="/css/catppuccin.css"></body>|' {} +
    '';
in
lib.mkMerge [
  {
    modules.nixos.containers.services.qbittorrent = {
      uid = 6;
      containerPort = 8080;
      dataDir = "/var/lib/qBittorrent";
      behindVpn = true;
      excludeFromBackup = [
        "downloads/**"
        "qBittorrent/data/logs/**"
      ];
    };
  }
  (lib.mkIf cfg.enable {
    sops.secrets."qbittorrent/password_hash" = {
      owner = user.name;
      restartUnits = [ cfg.unitName ];
    };

    containers.qbittorrent = {
      bindMounts.${passwordSecret}.isReadOnly = true;

      config =
        { config, pkgs, ... }:
        let
          savePath = "${cfg.dataDir}/downloads";
          tempPath = "${savePath}/incomplete";
          configFile = "${config.services.qbittorrent.profileDir}/qBittorrent/config/qBittorrent.conf";
        in
        {
          # Runs after the module has installed qBittorrent.conf from `serverConfig`
          systemd.services.qbittorrent.serviceConfig.ExecStartPre = lib.mkAfter [
            (pkgs.writeShellScript "qbittorrent-set-password" ''
              hash="$(< "${passwordSecret}")"
              ${lib.getExe pkgs.gnused} -i "s|${passwordPlaceholder}|$hash|" "${configFile}"
            '')
          ];

          services.qbittorrent = {
            enable = true;
            inherit (user) user group;

            webuiPort = cfg.containerPort;
            profileDir = cfg.dataDir;
            openFirewall = true;

            serverConfig = {
              LegalNotice.Accepted = true;

              BitTorrent.Session = {
                AlternativeGlobalDLSpeedLimit = 0;
                AlternativeGlobalUPSpeedLimit = 0;
                QueueingSystemEnabled = true;
                IgnoreSlowTorrentsForQueueing = true;
                SlowTorrentsDownloadRate = 100;
                SlowTorrentsUploadRate = 100;
                AnonymousModeEnabled = true;
                DefaultSavePath = savePath;
                Preallocation = true;
                TempPath = tempPath;
                TempPathEnabled = true;
              };

              Preferences = {
                General.Locale = "en";
                Downloads = {
                  SavePath = savePath;
                  TempPath = tempPath;
                };
                WebUI = {
                  AlternativeUIEnabled = true;
                  RootFolder = "${webui}";
                  Username = userName;
                  Password_PBKDF2 = passwordPlaceholder;
                  HostHeaderValidation = false;
                  CSRFProtection = false;
                }
                # The *arr apps (servarr container) skip the login
                // lib.optionalAttrs servarr.enable {
                  AuthSubnetWhitelistEnabled = true;
                  AuthSubnetWhitelist = "${servarr.address}/32";
                };
              };
            };
          };
        };
    };
  })
]
