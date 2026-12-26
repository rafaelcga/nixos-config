# Stylesheets rather than Firefox Color: they apply before the first window draws. They recolour
# Alpenglow, which Firefox treats as an installed theme (`[lwtheme]`)
{
  flake.modules.homeManager.firefox =
    { config, lib, ... }:
    let
      inherit (config.catppuccin) flavor accent sources;
      colors = lib.mapAttrs (
        _: c: if builtins.isAttrs c then "rgb(${toString c.r}, ${toString c.g}, ${toString c.b})" else c
      ) (lib.importJSON "${sources.firefox}/themes.json").${flavor}.${accent}.colors;
      flavorColors = (lib.importJSON "${sources.palette}/palette.json").${flavor}.colors;
      palette = lib.mapAttrs (_: c: c.hex) flavorColors;
      rgb = lib.mapAttrs (_: c: c.rgb) flavorColors;
      color = import ../../external/catppuccin/_color.nix lib;
      dark = flavor != "latte";
      # Colours with text on them: the hue moved towards the text colour until it reads at 4.5:1
      onFillRgb = if dark then rgb.crust else rgb.base;
      onFill = color.toHex onFillRgb;
      fillRgb = hue: color.towards rgb.text 4.5 [ onFillRgb rgb.mantle ] rgb.${hue};
      fill = hue: color.toHex (fillRgb hue);
      accentHex = fill accent;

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
        sidebar_highlight = [ "--lwt-sidebar-highlight-background-color" ];
        sidebar_highlight_text = [ "--lwt-sidebar-highlight-text-color" ];
        ntp_background = [ "--tabpanel-background-color" ];
      };
      # New tab page (content, so userContent.css)
      newTabVariables = {
        ntp_background = [ "--newtab-background-color" ];
        ntp_card_background = [
          "--newtab-background-color-secondary"
          "--newtab-background-card"
        ];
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

      # Firefox's colour names -> Catppuccin's (tab groups, containers)
      hues = {
        blue = "blue";
        purple = "mauve";
        violet = "lavender";
        cyan = "teal";
        orange = "peach";
        yellow = "yellow";
        pink = "pink";
        green = "green";
        red = "red";
        gray = "overlay1";
      };
      # Accent and status colours: the design tokens keep Firefox's own palette under a theme
      accentTokens =
        let
          # Hover and press: mixed towards the text colour
          withStates = name: c: {
            ${name} = c;
            "${name}-hover" = "color-mix(in srgb, ${c} 85%, ${palette.text})";
            "${name}-active" = "color-mix(in srgb, ${c} 70%, ${palette.text})";
          };
          status = name: hue: {
            "--background-color-${name}" = "color-mix(in srgb, ${palette.${hue}} 20%, ${palette.base})";
            "--icon-color-${name}" = fill hue;
          };
        in
        with palette;
        {
          "--button-text-color-primary" = onFill;
          "--button-text-color-destructive" = onFill;
          "--text-color-accent-primary-selected" = onFill;
          "--focus-outline-color" = accentHex;
          "--color-accent-attention" = accentHex;
          "--toolbarbutton-icon-fill-attention-text" = onFill;
          "--toolbarbutton-badge-background-color" = fill "red";
          "--icon-color-accent-primary-desaturated" = "color-mix(in srgb, ${accentHex} 50%, ${overlay2})";
          "--text-color-error" = fill "red";
          "--border-color-error" = fill "red";
        }
        // withStates "--button-background-color-primary" accentHex
        // withStates "--color-accent-primary" accentHex
        // withStates "--link-color" accentHex
        // withStates "--button-background-color-destructive" (fill "red")
        // status "critical" "red"
        // status "warning" "yellow"
        // status "success" "green"
        // status "information" "blue";

      # Tab groups (browser/themes/shared/tabbrowser/tab.tokens.css): labels on the hue
      tabGroupTokens = lib.concatMapAttrs (
        name: hue:
        let
          c = fillRgb hue;
          invert = color.towards onFillRgb 4.5 [ rgb.text ] c;
        in
        {
          "--tab-group-${name}" = color.toHex c;
          "--tab-group-${name}-hover" = color.toHex (color.mix c rgb.text 0.15);
          "--tab-group-${name}-invert" = color.toHex invert;
          "--tab-group-${name}-pale" = color.toHex (color.mix c rgb.base 0.85);
          "--tab-group-${name}-text" = onFill;
          "--tab-group-${name}-text-invert" = palette.text;
        }
      ) (removeAttrs hues [ "violet" ]);

      # Containers' colours (browser/components/contextualidentity/content/usercontext.css)
      identityRules = lib.concatLines (
        lib.mapAttrsToList (
          name: hue:
          rule ".identity-color-${name}" (
            lib.genAttrs [
              "--identity-tab-color"
              "--identity-icon-color"
              "--identity-color"
            ] (_: fill hue)
          )
        ) hues
      );

      # Firefox's own pages, dialogs and PDF viewer, which themes don't reach
      pageTokens =
        with palette;
        {
          "--background-color-canvas" = mantle;
          "--background-color-box" = base;
          "--background-color-box-info" = surface0;
          "--table-background-color" = base;
          "--table-row-background-color-alternate" = crust;
          "--table-header-text-color" = onFill;
          "--popup-border-color" = surface0;
          "--border-color" = surface1;
          "--border-color-deemphasized" = surface0;
          "--border-color-interactive" = overlay0;
          "--text-color" = text;
          "--text-color-deemphasized" = subtext0;
          "--button-text-color" = text;
          "--button-background-color-hover" = surface1;
          "--button-background-color-active" = surface2;
          "--in-content-zap-gradient" = zapGradient;
        }
        // accentTokens
        // tabGroupTokens;

      # Firefox's brand gradient (violet, pink, orange) on menus' separators
      zapGradient = with palette; "linear-gradient(90deg, ${mauve} 0%, ${pink} 52.08%, ${peach} 100%)";

      # System colours, which no theme sets
      systemColors =
        let
          scheme = lib.optionalString dark ".dark";
        in
        with palette;
        {
          "ui.highlight" = accentHex;
          "ui.highlighttext" = onFill;
          "ui.selecteditem" = accentHex;
          "ui.selecteditemtext" = onFill;
          "ui.accentcolor" = accentHex;
          "ui.accentcolortext" = onFill;
          "ui.infobackground" = mantle;
          "ui.infotext" = text;
          "ui.-moz_menuhover" = colors.popup_highlight;
          "ui.-moz_menuhovertext" = colors.popup_highlight_text;
          # Find in page: all matches, and the current one
          "ui.textHighlightBackground" = fill "yellow";
          "ui.textHighlightForeground" = onFill;
          "ui.textSelectAttentionBackground" = fill "peach";
          "ui.textSelectAttentionForeground" = onFill;
          # Text fragment links (#:~:text=)
          "ui.targetTextBackground" = fill "yellow";
          "ui.targetTextForeground" = onFill;
          "ui.SpellCheckerUnderline" = red;
          "browser.display.background_color${scheme}" = base;
          "browser.display.foreground_color${scheme}" = text;
          "browser.anchor_color${scheme}" = fill "blue";
          "browser.active_color${scheme}" = fill "sky";
          "browser.visited_color${scheme}" = fill "mauve";
        };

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
          # Reader view. In user.js (also in the Windows bundle): policies can't set these prefs
          settings = with palette; {
            "reader.color_scheme" = "custom";
            "reader.custom_colors.foreground" = text;
            "reader.custom_colors.background" = base;
            "reader.custom_colors.unvisited-links" = fill "blue";
            "reader.custom_colors.visited-links" = fill "mauve";
            "reader.custom_colors.selection-highlight" = surface2;
          };
          userChrome = ''
            ${rule ":root" (
              themed chromeVariables
              // lib.mergeAttrsList (lib.attrValues (removeAttrs alpenglowOnly (lib.attrNames colors)))
              // {
                "--lwt-additional-images" = "none";
                # Alpenglow's (and the private windows' theme's) own colours
                "--panel-icon-fill" = "var(--toolbarbutton-icon-fill)";
                "--panel-separator-zap-gradient" = zapGradient;
                "--tab-border-color-selected-leading" = "var(--tab-border-color-selected)";
                "--tab-border-color-selected-trailing" = "var(--tab-border-color-selected)";
                # Tab-modal dialogs' frame (prompts, print...), as the popups
                "--dialog-background-color" = "var(--panel-background-color)";
                "--dialog-border-color" = "var(--panel-border-color)";
              }
              // accentTokens
              // tabGroupTokens
            )}
            ${identityRules}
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
            @-moz-document url("about:newtab"), url("about:home"), url("about:privatebrowsing") {
            ${
              rule ":root" (
                themed newTabVariables
                # Cards: not a Catppuccin colour, so the toolbar's
                // lib.optionalAttrs (!colors ? ntp_card_background) {
                  "--newtab-background-color-secondary" = colors.toolbar;
                  "--newtab-background-card" = colors.toolbar;
                }
              )
            }}

            /* Also chrome:// documents in content frames, such as the settings' dialogs:
               userChrome.css doesn't reach them */
            @-moz-document regexp("about:(?!blank|newtab|home)[^?#]*([?#].*)?"), url-prefix("chrome://") {
            ${rule ":root" pageTokens}
            ${rule ":root:is(window, dialog)" {
              background-color = "var(--background-color-box)";
              color = "var(--text-color)";
            }}
            ${identityRules}}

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

        # Policies, so the Windows bundle gets them too. The stylesheets' pref is in user.js: a
        # policy sets it too late for existing profiles
        policies.Preferences = {
          # Read only for new profiles: existing ones enable Alpenglow once in about:addons > Themes
          "extensions.activeThemeID" = {
            Value = "firefox-alpenglow@mozilla.org";
            Status = "locked";
          };
          # Alpenglow's variant follows the system's; pin the flavor's (light for Latte)
          "ui.systemUsesDarkTheme" = {
            Value = if dark then 1 else 0;
            Status = "locked";
          };
        }
        // lib.mapAttrs (_: Value: {
          inherit Value;
          Status = "locked";
        }) systemColors;
      };
    };
}
