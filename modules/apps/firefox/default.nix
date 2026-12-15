{
  flake.modules.homeManager.firefox =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.home-manager.firefox;
    in
    {
      options.modules.home-manager.firefox = {
        enable = lib.mkEnableOption "Enable Firefox with debloating and hardening policies";
      };

      config = lib.mkIf cfg.enable {
        programs.firefox = {
          enable = true;
          # Offered for PDFs (built-in viewer): nixpkgs' entry doesn't declare them
          package = pkgs.firefox.overrideAttrs (old: {
            buildCommand = old.buildCommand + ''
              sed -i '/^MimeType=/ s|;*$|;application/pdf;|' $out/share/applications/firefox.desktop
            '';
          });

          # Extensions come from Sync; Catppuccin through stylesheets (./catppuccin.nix)
          profiles.default = {
            # Sync: bookmarks, add-ons and settings only. Not policy prefs (`services.` isn't
            # allowed): user.js, reapplied on every start
            settings = {
              # Else another device's choices re-enable engines here until the next start
              "services.sync.perDeviceEngineChoices" = true;
              "services.sync.engine.bookmarks" = true;
              "services.sync.engine.addons" = true;
              "services.sync.engine.prefs" = true;
              "services.sync.engine.history" = false;
              "services.sync.engine.tabs" = false;
              "services.sync.engine.passwords" = false;
              "services.sync.engine.addresses" = false;
              "services.sync.engine.creditcards" = false;
            };
          };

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

            # Web apps ("Add tab to taskbar" in the URL bar): on by default only on Windows
            Preferences."browser.taskbarTabs.enabled" = {
              Value = true;
              Status = "locked";
            };
          };
        };
      };
    };
}
