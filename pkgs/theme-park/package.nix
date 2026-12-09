{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

# theme.park stylesheets (the WebUI route of some Catppuccin ports, e.g. qBittorrent):
# $out/share/theme-park/css, laid out as served from theme-park.dev
stdenvNoCC.mkDerivation {
  pname = "theme-park";
  version = "1.24.0-unstable-2026-11-17";

  src = fetchFromGitHub {
    owner = "themepark-dev";
    repo = "theme.park";
    rev = "722485d78664c6592ced94493cdaf4330923a20e";
    hash = "sha256-nF4zAWicvFgmzYvf6pZz5RxeJtl9mJO6TP87SCqytFY=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/theme-park
    cp -r css $out/share/theme-park/

    runHook postInstall
  '';

  meta = {
    description = "Custom themes for self-hosted web apps";
    homepage = "https://github.com/themepark-dev/theme.park";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
