{
  lib,
  stdenv,
  euro-office-desktopeditors,
}:
let
  forced = ''--set QT_QPA_PLATFORM "xcb"'';
in
# nixpkgs forces X11, where the app can't see COSMIC's fractional scale and draws too small.
# The app is an inner derivation that `overrideAttrs` can't reach, so patch it through `stdenv`.
euro-office-desktopeditors.override {
  stdenv = stdenv // {
    mkDerivation =
      args:
      (stdenv.mkDerivation args).overrideAttrs (old: {
        preFixup =
          lib.throwIfNot (lib.hasInfix forced old.preFixup)
            "euro-office-desktopeditors: nixpkgs no longer forces X11, drop this override"
            (lib.replaceString forced ''--set QT_QPA_PLATFORM "wayland"'' old.preFixup);
      });
  };
}
