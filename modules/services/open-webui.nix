{
  flake.modules.nixos.open-webui =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.open-webui;
      llama = config.modules.nixos.llama-cpp;
    in
    {
      options.modules.nixos.open-webui = {
        enable = lib.mkEnableOption "Enable Open WebUI as the chat UI of the local llama.cpp server";

        port = lib.mkOption {
          type = lib.types.port;
          default = 8013; # Next to llama-server's
          description = "Port Open WebUI listens on (localhost only)";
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
          inherit (cfg) port;
          environment = {
            # These on every start; else the first start's are kept in its database
            ENABLE_PERSISTENT_CONFIG = "False";
            # One user, on localhost only
            WEBUI_AUTH = "False";
            # llama-server only; its model preselected
            ENABLE_OLLAMA_API = "False";
            OPENAI_API_BASE_URL = "http://127.0.0.1:${toString llama.port}/v1";
            DEFAULT_MODELS = llama.model.name;
            # Nothing leaves the machine: no update checks, Hugging Face downloads (HF_HUB_OFFLINE),
            # telemetry or sharing to openwebui.com
            OFFLINE_MODE = "True";
            SCARF_NO_ANALYTICS = "True";
            DO_NOT_TRACK = "True";
            ANONYMIZED_TELEMETRY = "False";
            ENABLE_COMMUNITY_SHARING = "False";
            # Documents go whole into the model's context, so no embedding model to download or
            # load (an empty name skips it at start)
            BYPASS_EMBEDDING_AND_RETRIEVAL = "True";
            RAG_EMBEDDING_MODEL = "";
            # Model-written code runs in the browser's Pyodide, which can reach the internet
            ENABLE_CODE_INTERPRETER = "False";
            ENABLE_CODE_EXECUTION = "False";
            # Tool and function requirements would be fetched from PyPI
            ENABLE_PIP_INSTALL_FRONTMATTER_REQUIREMENTS = "False";
            # The page loads nothing from elsewhere: a reply's remote image or link preview could
            # carry chat text out (inline scripts and styles are the app's own)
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

        # The backend talks to llama-server only; the kernel drops anything else
        systemd.services.open-webui.serviceConfig = {
          IPAddressAllow = "localhost";
          IPAddressDeny = "any";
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
