{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  lessc,
  styles ? [ ],
  flavor ? "mocha",
  accent ? "mauve",
}:

# Userstyles compiled to plain CSS, for apps that take a custom stylesheet:
# $out/share/catppuccin-userstyles/<style>.css
stdenvNoCC.mkDerivation {
  pname = "catppuccin-userstyles";
  version = "all-userstyles-export-unstable-2026-12-05";

  src = fetchFromGitHub {
    owner = "catppuccin";
    repo = "userstyles";
    rev = "27d68f7c2acc12a0a1b15f2d5a959dd6628f5d04";
    hash = "sha256-Xi1ubtBnvYSQAfWidyGRYeBodki1sAJynnYQsKHw2sw=";
  };

  nativeBuildInputs = [ lessc ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild

    for style in ${lib.escapeShellArgs styles}; do
      # Local copy of the remote std lib
      sed 's|@import "https://userstyles.catppuccin.com/lib/|@import "'"$PWD"'/lib/|' \
        styles/$style/catppuccin.user.less >$style.less
      lessc \
        --global-var=lightFlavor=${flavor} \
        --global-var=darkFlavor=${flavor} \
        --global-var=accentColor=${accent} \
        $style.less >$style.moz.css

      # Unwrap the single top-level @-moz-document block (Stylus-only at-rule)
      if [[ $(grep -c '@-moz-document' $style.moz.css) != 1 ]] \
        || ! grep -q '^@-moz-document .*{$' $style.moz.css \
        || [[ $(tail -n1 $style.moz.css) != "}" ]]; then
        echo "$style: unexpected @-moz-document layout" >&2
        exit 1
      fi
      sed -e '/^@-moz-document .*{$/d' -e '$d' $style.moz.css >$style.css
    done

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/catppuccin-userstyles
    for style in ${lib.escapeShellArgs styles}; do
      cp $style.css $out/share/catppuccin-userstyles/
    done

    runHook postInstall
  '';

  meta = {
    description = "Soothing pastel userstyles, compiled to plain CSS";
    homepage = "https://github.com/catppuccin/userstyles";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
