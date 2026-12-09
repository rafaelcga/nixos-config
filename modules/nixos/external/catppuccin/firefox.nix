# Catppuccin for Firefox as userChrome.css/userContent.css instead of Firefox Color:
# stylesheets apply before the first window is drawn, an extension only once its
# startup is over. Same colours (catppuccin/firefox's Firefox Color themes).
#
# They recolour Alpenglow, the built-in theme Firefox treats like an installed one
# (`[lwtheme]`, unlike Light/Dark's `[theme-in-app]`), so its stylesheets style the
# window as for a real Catppuccin theme: pixel-identical on Firefox 161
{ config, lib, ... }:
let
  inherit (config.catppuccin) flavor accent sources;
  colors = (lib.importJSON "${sources.firefox}/themes.json").${flavor}.${accent}.colors;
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

  # Alpenglow colours Catppuccin doesn't set: what Firefox uses without them
  alpenglowOnly = {
    toolbar_field_text_focus."--toolbar-field-text-color-focus" = toCss colors.toolbar_field_text;
    button_background_hover."--toolbarbutton-background-color-hover" =
      "var(--button-background-color-ghost-hover)";
    toolbar_top_separator = {
      "--tabs-navbar-separator-color" = "light-dark(rgba(0, 0, 0, 0.1), rgba(0, 0, 0, 0.3))";
      "--tabs-navbar-separator-style" = "solid";
    };
  };

  # Firefox's own pages (settings, add-ons...): themes don't reach them, but they
  # share these design tokens. As in Firefox's design, the page is darker than the
  # toolbar (mantle), its boxes lighter (base), and buttons filled only on hover
  pageTokens = with palette; {
    "--background-color-canvas" = mantle;
    "--background-color-box" = base;
    "--table-row-background-color-alternate" = crust;
    "--border-color" = surface1;
    "--text-color" = text;
    "--text-color-deemphasized" = subtext0;
    "--button-text-color" = text;
    "--button-background-color-hover" = surface1;
    "--button-background-color-active" = surface2;
    "--button-text-color-primary" = crust;
    "--button-background-color-primary" = palette.${accent};
    "--button-background-color-primary-hover" = "color-mix(in srgb, ${palette.${accent}} 85%, ${text})";
    "--button-background-color-primary-active" =
      "color-mix(in srgb, ${palette.${accent}} 70%, ${text})";
    "--color-accent-primary" = palette.${accent};
    "--color-accent-primary-hover" = "color-mix(in srgb, ${palette.${accent}} 85%, ${text})";
    "--color-accent-primary-active" = "color-mix(in srgb, ${palette.${accent}} 70%, ${text})";
    "--link-color" = palette.${accent};
    "--link-color-hover" = "color-mix(in srgb, ${palette.${accent}} 85%, ${text})";
    "--link-color-active" = "color-mix(in srgb, ${palette.${accent}} 70%, ${text})";
    "--focus-outline-color" = palette.${accent};
  };

  toCss =
    c: if builtins.isAttrs c then "rgb(${toString c.r}, ${toString c.g}, ${toString c.b})" else c;
  # !important: Firefox sets theme variables as inline styles on the root element
  declarations =
    variables:
    lib.concatLines (
      lib.concatLists (
        lib.mapAttrsToList (key: names: map (name: "  ${name}: ${toCss colors.${key}} !important;") names) (
          lib.intersectAttrs colors variables
        )
      )
    );
  unsetDeclarations = lib.concatLines (
    lib.concatLists (
      lib.mapAttrsToList (_: lib.mapAttrsToList (name: value: "  ${name}: ${value} !important;")) (
        removeAttrs alpenglowOnly (lib.attrNames colors)
      )
    )
  );
in
{
  catppuccin.firefox.enable = false;

  programs.firefox = {
    profiles.default = {
      userChrome = ''
        :root {
        ${declarations chromeVariables}${unsetDeclarations}  --lwt-additional-images: none !important;
        }
      '';
      userContent = ''
        @-moz-document url("about:newtab"), url("about:home") {
          :root {
        ${declarations newTabVariables}  }
        }

        @-moz-document regexp("about:(?!blank|newtab|home)[^?#]*([?#].*)?") {
          :root {
        ${
          lib.concatLines (lib.mapAttrsToList (name: value: "    ${name}: ${value} !important;") pageTokens)
        }  }
        }
      '';
    };

    # Policies, so that the Windows bundle gets them too
    policies.Preferences = {
      "toolkit.legacyUserProfileCustomizations.stylesheets" = {
        Value = true;
        Status = "locked";
      };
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
}
