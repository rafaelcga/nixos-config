{
  # Firefox web apps ("Taskbar Tabs"), provisioned instead of added from the URL bar
  flake.modules.homeManager.firefox =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.home-manager.firefox;
      inherit (config.programs) firefox;
      profileDir = "${config.home.homeDirectory}/${firefox.profilesPath}/${firefox.profiles.default.path}";
      registryDir = "${profileDir}/taskbartabs";
      # Marks the entries this module owns; Firefox names its own `firefox.webapp-<id>`
      prefix = "firefox-webapp-";
      # hicolor's fixed sizes (hicolor-icon-theme's index.theme)
      iconSizes = [
        16
        22
        24
        32
        48
        64
        96
        128
        256
        512
      ];

      apps = lib.mapAttrs (
        name: app:
        let
          hash = builtins.hashString "sha256" "firefox-web-app-${name}";
          part = start: len: builtins.substring start len hash;
          # Rendered per size: launchers scale a lone SVG's embedded raster badly
          icons = pkgs.runCommand "${prefix}${name}-icons" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
            for size in ${lib.concatMapStringsSep " " toString iconSizes}; do
              dir=$out/share/icons/hicolor/''${size}x$size/apps
              mkdir -p $dir
              rsvg-convert -w $size -h $size ${app.icon} -o $dir/${name}.png
            done
          '';
        in
        app
        // {
          # Fixed per app, so the launcher keeps matching its registry entry
          id = "${part 0 8}-${part 8 4}-${part 12 4}-${part 16 4}-${part 20 12}";
          desktopId = "${prefix}${name}";
          # By name, so an icon theme can replace it (Papirus falls back to hicolor)
          iconName = name;
          inherit icons;
          png = "${icons}/share/icons/hicolor/256x256/apps/${name}.png";
        }
      ) cfg.webApps;

      # Entries in Firefox's registry format (browser/components/taskbartabs/
      # TaskbarTabs.1.schema.json, FIREFOX_162_0_RELEASE)
      entries = pkgs.writeText "firefox-webapps.json" (
        builtins.toJSON (
          lib.mapAttrsToList (_: app: {
            inherit (app) id name;
            startUrl = app.url;
            userContextId = 0;
            scopes = [ { hostname = lib.head (builtins.match "https?://([^/:]+).*" app.url); } ];
            # Also the window's class: it groups under this launcher
            shortcutRelativePath = "${app.desktopId}.desktop";
          }) apps
        )
      );

      jq = "${lib.getExe pkgs.jq} --arg prefix ${prefix} --slurpfile apps ${entries}";
      owned = ''(.shortcutRelativePath // "" | startswith($prefix))'';
      # The declared apps after every other entry
      merge = ".taskbarTabs |= map(select(${owned} | not)) + $apps[0]";
      # IDs of owned entries no longer declared
      stale = "($apps[0] | map(.id)) as $ids | .taskbarTabs[] | select(${owned} and (.id as $id | $ids | index($id) | not)) | .id";
    in
    {
      options.modules.home-manager.firefox.webApps = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption {
                type = lib.types.str;
                description = "Name of the launcher and window";
              };
              url = lib.mkOption {
                type = lib.types.strMatching "https?://[^/:]+([:/].*)?";
                example = "http://127.0.0.1:8012/";
                description = "Start URL; its host is the app's scope";
              };
              icon = lib.mkOption {
                type = lib.types.path;
                description = "SVG icon, installed as the icon named after the app's attribute";
              };
            };
          }
        );
        default = { };
        description = "Firefox web apps in the default profile, with their launchers";
      };

      config = lib.mkIf cfg.enable {
        home.packages = lib.mapAttrsToList (_: app: app.icons) apps;

        xdg.desktopEntries = lib.mapAttrs' (
          _: app:
          lib.nameValuePair app.desktopId {
            inherit (app) name;
            icon = app.iconName;
            # What Firefox's own launchers run (TaskbarTabsPin.sys.mjs); an ID missing from the
            # registry would be recreated with a new one and a second launcher
            exec = "firefox -taskbar-tab ${app.id} -new-window ${app.url} -profile ${profileDir} -container 0";
            settings.StartupWMClass = app.desktopId;
          }
        ) apps;

        # Copied: Firefox rewrites the registry and reads the icons itself. Replaces the entries
        # this module owns (dropping removed apps and their icons) and keeps the rest
        home.activation.firefoxWebApps = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          registry=${registryDir}/taskbartabs.json
          if [ -e "$registry" ] && ! ${jq} -e '.version == 1' "$registry" >/dev/null 2>&1; then
            warnEcho "Not provisioning Firefox web apps: $registry isn't a version 1 registry"
          elif [ -e "$registry" ] || ${lib.boolToString (apps != { })}; then
            old=$(if [ -e "$registry" ]; then ${jq} -c . "$registry"; else echo '{"version":1,"taskbarTabs":[]}'; fi)
            new=$(${jq} -c '${merge}' <<<"$old")
            for id in $(${jq} -r '${stale}' <<<"$old"); do
              run rm -f ${registryDir}/icons/$id.png
            done
            ${lib.concatMapStrings (app: ''
              run install -Dm644 ${app.png} ${registryDir}/icons/${app.id}.png
            '') (lib.attrValues apps)}
            if [ "$new" != "$old" ]; then
              tmp=$(mktemp)
              printf '%s\n' "$new" >"$tmp"
              run install -Dm600 "$tmp" "$registry"
              rm "$tmp"
              # Read at startup only, and rewritten from memory when its web apps change
              if [ -L ${profileDir}/lock ]; then
                warnEcho "Firefox is running: restart it to load the provisioned web apps"
              fi
            fi
          fi
        '';
      };
    };
}
