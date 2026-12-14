{
  flake.modules.homeManager.firefox =
    {
      config,
      lib,
      osConfig,
      ...
    }:
    let
      cfg = config.modules.home-manager.firefox;
      inherit (osConfig.modules.nixos) fonts;
    in
    {
      options.modules.home-manager.firefox = {
        enable = lib.mkEnableOption "Enable Firefox with debloating and hardening policies";
      };

      config = lib.mkIf cfg.enable {
        programs.firefox = {
          enable = true;

          # Extensions come from Sync; Catppuccin through stylesheets (./catppuccin.nix)
          profiles.default.settings = lib.mkIf fonts.enable (
            # The UI's system fonts at Windows' size (Segoe UI 9 pt, 12 px; the same x-height
            # as Atkinson Hyperlegible Next) instead of GTK's (16 px at COSMIC's 12 pt).
            # Firefox sizes much of its UI from them: menus, panels, vertical tabs. Sizes are
            # CSS px, as strings: Firefox reads them as floats, which prefs store as strings.
            # Not the form controls' (-moz-button, -moz-field, -moz-list): web pages use
            # those. Not provisioned to Windows (modules/flake/windows-bundle.nix)
            lib.mergeAttrsList (
              map
                (id: {
                  "ui.font.${id}" = fonts.sansSerif.family;
                  "ui.font.${id}.size" = "12";
                })
                [
                  "caption"
                  "icon"
                  "menu"
                  "message-box"
                  "small-caption"
                  "status-bar"
                  "-moz-pull-down-menu"
                ]
            )
          );

          # https://mozilla.github.io/policy-templates/
          policies = {
            DisableAppUpdate = true; # Updated by Nix (default of the NixOS module)

            # Privacy
            DisableTelemetry = true;
            DisableFirefoxStudies = true;
            DisableFeedbackCommands = true;
            DisableRemoteImprovements = true;
            NetworkPrediction = false;
            HttpsOnlyMode = "force_enabled";
            # Use the system resolver (AdGuard Home, Quad9 as resolved's fallback)
            DNSOverHTTPS = {
              Enabled = false;
              Locked = true;
            };
            EnableTrackingProtection = {
              Value = true;
              Category = "strict";
              Cryptomining = true;
              Fingerprinting = true;
              SuspectedFingerprinting = true;
              EmailTracking = true;
              BaselineExceptions = true; # Minimal fixes for major site breakage
              ConvenienceExceptions = false;
              Locked = true;
            };

            # AI: everything blocked except on-device translations
            AIControls = {
              Default = {
                Value = "blocked";
                Locked = true;
              };
              Translations = {
                Value = "available";
                Locked = true;
              };
            };

            # Passwords and forms
            PasswordManagerEnabled = false;
            OfferToSaveLogins = false;
            AutofillAddressEnabled = false;
            AutofillCreditCardEnabled = false;
            DisableFormHistory = true;

            # Search: built-in engines for en-US/en-GB in Spain
            SearchEngines = {
              Default = "Google";
              PreventInstalls = true;
              Remove = [
                "Bing"
                "eBay"
                "Perplexity"
                "Reddit"
                "Wikipedia (en)"
                "YouTube"
              ];
            };
            SearchSuggestEnabled = false;
            FirefoxSuggest = {
              WebSuggestions = false;
              SponsoredSuggestions = false;
              ImproveSuggest = false;
              Locked = true;
            };

            # Startup and new tab
            Homepage = {
              StartPage = "none";
              Locked = true;
            };
            NewTabPage = false;
            FirefoxHome = {
              Search = false;
              TopSites = false;
              SponsoredTopSites = false;
              Highlights = false;
              Pocket = false;
              SponsoredPocket = false;
              Stories = false;
              SponsoredStories = false;
              Weather = false;
              Widgets.Enabled = false;
              Locked = true;
            };
            OverrideFirstRunPage = "";
            OverridePostUpdatePage = "";
            UserMessaging = {
              WhatsNew = false;
              ExtensionRecommendations = false;
              FeatureRecommendations = false;
              UrlbarInterventions = false;
              MoreFromMozilla = false;
              FirefoxLabs = false;
              SkipOnboarding = true;
              Locked = true;
            };
            DisableSetDesktopBackground = true;
          };
        };
      };
    };
}
