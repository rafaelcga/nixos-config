{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

# The stylesheets jellyfin.catppuccin.com serves (its main branch):
# $out/share/catppuccin-jellyfin/{theme,catppuccin-<flavor>}.css
stdenvNoCC.mkDerivation {
  pname = "catppuccin-jellyfin";
  version = "0-unstable-2026-09-11";

  src = fetchFromGitHub {
    owner = "catppuccin";
    repo = "jellyfin";
    rev = "7a87501233b9cea2a7bf985a08e3cd237393c5e8";
    hash = "sha256-zfzcrSFzjEbzo5Awbnk29OE9r3G4hTC2ZgCbRHsbQHg=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/catppuccin-jellyfin
    cp themes/*.css $out/share/catppuccin-jellyfin/

    runHook postInstall
  '';

  meta = {
    description = "Soothing pastel theme for Jellyfin";
    homepage = "https://github.com/catppuccin/jellyfin";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
