{
  config,
  lib,
  userName,
  ...
}:
let
  cfg = config.modules.nixos.firefox;
in
{
  options.modules.nixos.firefox = {
    enable = lib.mkEnableOption "Enable Firefox with debloating and hardening policies";
  };

  config = lib.mkIf cfg.enable {
    programs.firefox = {
      enable = true;
      # https://mozilla.github.io/policy-templates/
      policies = {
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

    # Profile only: the package and policies stay system-wide (above). Lets
    # catppuccin/nix theme it via Firefox Color; extensions come from Sync
    home-manager.users.${userName}.programs.firefox = {
      enable = true;
      package = null;
      configPath = ".mozilla/firefox"; # The nixpkgs wrapper sets MOZ_LEGACY_PROFILES
      profiles.default = {
        id = 0;
        isDefault = true;
      };
    };
  };
}
