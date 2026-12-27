{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

# $out/share/theme-park/css, laid out as served from theme-park.dev
stdenvNoCC.mkDerivation {
  pname = "theme-park";
  version = "1.24.1-unstable-2026-12-27";

  src = fetchFromGitHub {
    owner = "themepark-dev";
    repo = "theme.park";
    rev = "3cb985b3b563f70d9c4c4e0d2db43bbe166bebae";
    hash = "sha256-QHTSQilbWmbHIHeFS64I9ve1R1AfJMQYDlnxnTEPGIY=";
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
