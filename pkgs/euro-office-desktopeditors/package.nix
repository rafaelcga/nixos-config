{
  lib,
  stdenv,
  fetchurl,
  euro-office-desktopeditors,
}:
let
  version = "9.3.10";
  # Hotfix releases (e.g. 9.3.5-2) carry their build number in the tag
  build = if lib.hasInfix "-" version then version else "${version}-0";

  src = fetchurl {
    url = "https://github.com/Euro-Office/DesktopEditors/releases/download/v${version}/euro-office-euro-office_${build}_amd64.deb";
    hash = "sha256-3DNddXnW1KAcK1Xpq7zxTimrSBCx+Fevjlekou5K6ys=";
  };
in
# nixpkgs forces X11, where the app can't see COSMIC's fractional scale and draws too small.
# The app is an inner derivation that `overrideAttrs` can't reach, so patch it through `stdenv`.
(euro-office-desktopeditors.override {
  stdenv = stdenv // {
    mkDerivation =
      args:
      (stdenv.mkDerivation args).overrideAttrs (old: {
        inherit version src;
        preFixup = lib.replaceString ''QT_QPA_PLATFORM "xcb"'' ''QT_QPA_PLATFORM "wayland"'' old.preFixup;
      });
  };
}).overrideAttrs
  { inherit version src; } # Where nix-update looks for them
