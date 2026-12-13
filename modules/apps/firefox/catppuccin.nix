# Catppuccin for Firefox as userChrome.css/userContent.css instead of Firefox Color:
# stylesheets apply before the first window is drawn, an extension only once its
# startup is over. Same colours (catppuccin/firefox's Firefox Color themes).
#
# They recolour Alpenglow, the built-in theme Firefox treats like an installed one
# (`[lwtheme]`, unlike Light/Dark's `[theme-in-app]`), so its stylesheets style the
# window as for a real Catppuccin theme: pixel-identical on Firefox 161
{
  flake.modules.homeManager.firefox =
    { config, lib, ... }:
    let
      inherit (config.catppuccin) flavor accent sources;
      colors = lib.mapAttrs (
        _: c: if builtins.isAttrs c then "rgb(${toString c.r}, ${toString c.g}, ${toString c.b})" else c
      ) (lib.importJSON "${sources.firefox}/themes.json").${flavor}.${accent}.colors;
      palette =
        lib.mapAttrs (_: color: color.hex)
          (lib.importJSON "${sources.palette}/palette.json").${flavor}.colors;

      # Theme colour -> the CSS variables Firefox sets from it (toolkit/modules/
      # LightweightThemeConsumer.sys.mjs, browser/themes/ThemeVariableMap.sys.mjs)
      chromeVariables = {
        frame = [ "--lwt-accent-color" ];
        frame_inactive = [ "--lwt-accent-color-inactive" ];
        tab_background_text = [ "--lwt-text-color" ];
        tab_selected = [ "--tab-background-color-selected" ];
        tab_text = [ "--tab-text-color-selected" ];
        tab_line = [ "--lwt-tab-line-color" ];
        tab_loading = [ "--tab-icon-fill-loading" ];
        tab_background_separator = [ "--lwt-background-tab-separator-color" ];
        toolbar = [ "--toolbar-background-color" ];
        toolbar_text = [ "--toolbar-text-color" ];
        toolbar_top_separator = [ "--tabs-navbar-separator-color" ];
        toolbar_bottom_separator = [ "--chrome-content-separator-color" ];
        toolbar_vertical_separator = [ "--toolbarseparator-color" ];
        toolbar_field = [ "--toolbar-field-background-color" ];
        toolbar_field_text = [ "--toolbar-field-text-color" ];
        toolbar_field_border = [ "--toolbar-field-border-color" ];
        toolbar_field_focus = [ "--toolbar-field-background-color-focus" ];
        toolbar_field_text_focus = [ "--toolbar-field-text-color-focus" ];
        toolbar_field_border_focus = [ "--toolbar-field-border-color-focus" ];
        toolbar_field_highlight = [ "--lwt-toolbar-field-highlight" ];
        toolbar_field_highlight_text = [ "--lwt-toolbar-field-highlight-text" ];
        icons = [ "--toolbarbutton-icon-fill" ];
        icons_attention = [ "--toolbarbutton-icon-fill-attention" ];
        button_background_hover = [ "--toolbarbutton-background-color-hover" ];
        button_background_active = [ "--toolbarbutton-background-color-active" ];
        popup = [ "--panel-background-color" ];
        popup_text = [ "--panel-text-color" ];
        popup_border = [ "--panel-border-color" ];
        popup_highlight = [ "--urlbarview-background-color-selected" ];
        popup_highlight_text = [ "--urlbarview-text-color-selected" ];
        sidebar = [ "--sidebar-background-color" ];
        sidebar_text = [ "--sidebar-text-color" ];
        sidebar_border = [ "--sidebar-border-color" ];
        ntp_background = [ "--tabpanel-background-color" ];
      };
      # New tab page (content, so userContent.css)
      newTabVariables = {
        ntp_background = [ "--newtab-background-color" ];
        ntp_card_background = [ "--newtab-background-color-secondary" ];
        ntp_text = [ "--newtab-text-primary-color" ];
      };
      # { variable = colour; } of the theme colours Catppuccin sets
      themed =
        variables:
        lib.concatMapAttrs (key: lib.flip lib.genAttrs (_: colors.${key})) (
          lib.intersectAttrs colors variables
        );

      # Alpenglow colours Catppuccin doesn't set: what Firefox uses without them
      alpenglowOnly = {
        toolbar_field_text_focus."--toolbar-field-text-color-focus" = colors.toolbar_field_text;
        button_background_hover."--toolbarbutton-background-color-hover" =
          "var(--button-background-color-ghost-hover)";
        toolbar_top_separator = {
          "--tabs-navbar-separator-color" = "light-dark(rgba(0, 0, 0, 0.1), rgba(0, 0, 0, 0.3))";
          "--tabs-navbar-separator-style" = "solid";
        };
      };

      # Firefox's own pages (settings, add-ons...), dialogs and PDF viewer: themes don't
      # reach them, but they share these design tokens. As in Firefox's design, the page
      # is darker than the toolbar (mantle), its boxes lighter (base), and buttons filled
      # only on hover
      pageTokens =
        let
          accentHex = palette.${accent};
          # Hover and press: mixed towards the text colour
          mix = percent: "color-mix(in srgb, ${accentHex} ${toString percent}%, ${palette.text})";
          withStates = name: {
            ${name} = accentHex;
            "${name}-hover" = mix 85;
            "${name}-active" = mix 70;
          };
        in
        with palette;
        {
          "--background-color-canvas" = mantle;
          "--background-color-box" = base;
          "--background-color-box-info" = surface0;
          "--table-row-background-color-alternate" = crust;
          "--border-color" = surface1;
          "--border-color-deemphasized" = surface0;
          "--border-color-interactive" = overlay0;
          "--text-color" = text;
          "--text-color-deemphasized" = subtext0;
          "--button-text-color" = text;
          "--button-background-color-hover" = surface1;
          "--button-background-color-active" = surface2;
          "--button-text-color-primary" = crust;
          "--focus-outline-color" = accentHex;
        }
        // withStates "--button-background-color-primary"
        // withStates "--color-accent-primary"
        // withStates "--link-color";

      # !important: Firefox sets theme variables as inline styles on the root element
      rule = selector: declarations: ''
        ${selector} {
        ${
          lib.concatLines (lib.mapAttrsToList (name: value: "  ${name}: ${value} !important;") declarations)
        }}
      '';
    in
    {
      catppuccin.firefox.enable = false;

      programs.firefox = lib.mkIf config.programs.firefox.enable {
        profiles.default = {
          userChrome = ''
            ${rule ":root" (
              themed chromeVariables
              // lib.mergeAttrsList (lib.attrValues (removeAttrs alpenglowOnly (lib.attrNames colors)))
              // {
                "--lwt-additional-images" = "none";
                # Tab-modal dialogs' frame (prompts, print...), as the popups
                "--dialog-background-color" = "var(--panel-background-color)";
                "--dialog-border-color" = "var(--panel-border-color)";
              }
            )}
            /* Without a favicon (hidden in horizontal tabs), the title would start at the
               edge of the rounded tab */
            ${rule ''
              #tabbrowser-tabs[orient="horizontal"]
                .tabbrowser-tab:not([image], [pendingicon], [pinned], [busy], [crashed], [sharing], [pictureinpicture])
                > .tab-stack
                > .tab-content'' { "padding-inline-start" = "calc(var(--tab-padding-inline) * 2)"; }}
            /* Print preview, behind the pages */
            ${rule ".previewStack" {
              background-color = palette.mantle;
              color = palette.text;
            }}
            /* Dialogs and other windows: Firefox's pages' tokens, on the popups' colour
               rather than the system's (-moz-Dialog) */
            @-moz-document regexp("chrome://(?!browser/content/browser\\.xhtml$).*") {
            ${rule ":root" pageTokens}
            ${
              rule ":root:is(window, dialog)" {
                background-color = "var(--background-color-box)";
                color = "var(--text-color)";
              }
            }}
          '';
          userContent = ''
            @-moz-document url("about:newtab"), url("about:home") {
            ${rule ":root" (themed newTabVariables)}}

            @-moz-document regexp("about:(?!blank|newtab|home)[^?#]*([?#].*)?") {
            ${rule ":root" pageTokens}}

            /* PDF viewer: its document has the PDF's URL, so matched by its markup. Its
               toolbar as the browser's, the pages on the window frame's colour */
            ${rule ":root[mozdisallowselectionprint]" (
              pageTokens
              // themed (lib.getAttrs [ "toolbar" "icons" "button_background_active" ] chromeVariables)
              // {
                "--body-bg-color" = colors.frame;
              }
            )}
          '';
        };

        # Policies, so that the Windows bundle gets them too. Not the pref enabling the
        # stylesheets: as a policy it is set too late for existing profiles, so it goes in
        # user.js (home-manager adds it there; modules/flake/windows-bundle.nix does too)
        policies.Preferences = {
          # Read only when Firefox (re)installs its built-in themes, so for new profiles:
          # existing ones need Alpenglow enabled once in about:addons > Themes
          "extensions.activeThemeID" = {
            Value = "firefox-alpenglow@mozilla.org";
            Status = "locked";
          };
          # Alpenglow's variant follows the system's; pin the flavor's (light for Latte)
          "ui.systemUsesDarkTheme" = {
            Value = if flavor == "latte" then 0 else 1;
            Status = "locked";
          };
        };
      };
    };
}
