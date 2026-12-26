{
  flake.modules.nixos.open-webui =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.open-webui;
      llama = config.modules.nixos.llama-cpp;
      proxy = "open-webui-proxy";
    in
    {
      options.modules.nixos.open-webui = {
        enable = lib.mkEnableOption "Enable Open WebUI as the chat UI of the local llama.cpp server";

        port = lib.mkOption {
          type = lib.types.port;
          default = 8013; # Next to llama-server's
          description = "Port of Open WebUI's on-demand socket (localhost only)";
        };

        backendPort = lib.mkOption {
          type = lib.types.port;
          default = 18013;
          description = "Port Open WebUI itself listens on, behind the socket (localhost only)";
        };

        idleTime = lib.mkOption {
          type = lib.types.str;
          default = "10min";
          description = "Time without connections after which Open WebUI and SearXNG stop";
        };

        searxPort = lib.mkOption {
          type = lib.types.port;
          default = 8014;
          description = "Port of its SearXNG (localhost only)";
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = llama.enable;
            message = "modules.nixos.open-webui needs modules.nixos.llama-cpp";
          }
        ];

        # Settings as of open-webui v0.13.4 (backend/open_webui/env.py, config.py)
        services.open-webui = {
          enable = true;
          port = cfg.backendPort;
          # OPENAI_API_KEY: llama-server's key, read by systemd before dropping to its DynamicUser
          environmentFile = llama.apiKey.envFile;
          environment = {
            # The socket's address, not the backend's (upstream derives it from `port`)
            WEBUI_URL = "http://localhost:${toString cfg.port}";
            # These on every start; else the first start's are kept in its database
            ENABLE_PERSISTENT_CONFIG = "False";
            # One user, on localhost only
            WEBUI_AUTH = "False";
            # Default `*`: with no login, any website could call the API as admin
            CORS_ALLOW_ORIGIN = "http://localhost:${toString cfg.port};http://127.0.0.1:${toString cfg.port}";
            # llama-server only; its default model preselected
            ENABLE_OLLAMA_API = "False";
            OPENAI_API_BASE_URL = "http://127.0.0.1:${toString llama.port}/v1";
            DEFAULT_MODELS = llama.defaultModel;
            # No update checks, telemetry or sharing to openwebui.com
            ENABLE_VERSION_UPDATE_CHECK = "False";
            SCARF_NO_ANALYTICS = "True";
            DO_NOT_TRACK = "True";
            ANONYMIZED_TELEMETRY = "False";
            HF_HUB_DISABLE_TELEMETRY = "1";
            ENABLE_COMMUNITY_SHARING = "False";
            # Web search through the local SearXNG, which sends engines the query only
            ENABLE_WEB_SEARCH = "True";
            WEB_SEARCH_ENGINE = "searxng";
            SEARXNG_QUERY_URL = "http://127.0.0.1:${toString cfg.searxPort}/search?q=<query>";
            WEB_SEARCH_RESULT_COUNT = "5";
            # Documents and speech stay local: their models (all-MiniLM-L6-v2, Whisper base) come
            # from Hugging Face once, on first use, and aren't checked for updates on every start
            RAG_EMBEDDING_MODEL_AUTO_UPDATE = "False";
            RAG_EMBEDDING_MODEL_TRUST_REMOTE_CODE = "False";
            # Its environment is in the store: tools needing more packages can't install them
            ENABLE_PIP_INSTALL_FRONTMATTER_REQUIREMENTS = "False";
            # The page loads nothing from elsewhere: a reply's remote image could carry chat text
            # out. Also confines the code interpreter's Pyodide (inline scripts are the app's own)
            CONTENT_SECURITY_POLICY = lib.concatStringsSep "; " [
              "default-src 'self'"
              "script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'"
              "style-src 'self' 'unsafe-inline'"
              "img-src 'self' data: blob:"
              "media-src 'self' data: blob:"
              "font-src 'self' data:"
              "worker-src 'self' blob:"
              "frame-src 'self' blob: data:"
              "object-src 'none'"
              "base-uri 'self'"
              "form-action 'self'"
            ];
            REFERRER_POLICY = "no-referrer";
          };
        };

        # Metasearch for Open WebUI: no cookies or accounts, results from several engines
        services.searx = {
          enable = true;
          settings = {
            server = {
              bind_address = "127.0.0.1";
              port = cfg.searxPort;
              secret_key = "$SEARX_SECRET_KEY";
            };
            search.formats = [
              "html"
              "json"
            ];
            # Its results link through a cloaked redirect; upstream disabled it too (searxng#6971)
            engines = [
              {
                name = "brave";
                disabled = true;
              }
            ];
          };
        };
        # Signs only its own links: a new one each boot, so none to keep in secrets
        systemd.services.searx-init.script = lib.mkBefore ''
          SEARX_SECRET_KEY=$(head -c 32 /dev/urandom | base64 -w0)
          export SEARX_SECRET_KEY
        '';

        # Started on the first connection, stopped after `idleTime` without any: neither
        # holds RAM or slows boot while unused
        systemd.sockets.${proxy} = {
          description = "Open WebUI on-demand socket";
          wantedBy = [ "sockets.target" ];
          listenStreams = [ "127.0.0.1:${toString cfg.port}" ];
        };

        systemd.services = {
          ${proxy} = rec {
            description = "Proxy to Open WebUI, started by its socket";
            requires = [ "open-webui.service" ];
            after = requires;
            serviceConfig = {
              ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd --exit-idle-time=${cfg.idleTime} 127.0.0.1:${toString cfg.backendPort}";
              DynamicUser = true;
              PrivateTmp = true;
            };
          };

          open-webui = {
            wantedBy = lib.mkForce [ ];
            wants = [ "searx.service" ];
            requires = [ llama.apiKey.unit ];
            after = [
              "searx.service"
              llama.apiKey.unit
            ];
            unitConfig.StopWhenUnneeded = true;
            serviceConfig = {
              # The proxy starts once this does: hold it until the app accepts connections
              ExecStartPost = pkgs.writeShellScript "open-webui-wait" ''
                until (exec 3<>/dev/tcp/127.0.0.1/${toString cfg.backendPort}) 2>/dev/null; do
                  sleep 0.5
                done
              '';
              TimeoutStartSec = "5min";
            };
          };

          searx = {
            wantedBy = lib.mkForce [ ];
            unitConfig.StopWhenUnneeded = true;
          };
        };
      };
    };

  # As a Firefox web app (modules/apps/firefox/web-apps.nix)
  flake.modules.homeManager.open-webui =
    { lib, osConfig, ... }:
    let
      cfg = osConfig.modules.nixos.open-webui;
    in
    lib.mkIf cfg.enable {
      modules.home-manager.firefox.webApps.open-webui = {
        name = "Open WebUI";
        url = "http://127.0.0.1:${toString cfg.port}/";
        # Its own favicon, from the package it serves
        icon = "${osConfig.services.open-webui.package.frontend}/share/open-webui/static/favicon.svg";
      };
    };
}
