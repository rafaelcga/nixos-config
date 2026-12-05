{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation {
  pname = "catppuccin-cosmic";
  version = "0-unstable-2025-04-22";

  src = fetchFromGitHub {
    owner = "catppuccin";
    repo = "cosmic-desktop";
    rev = "95e81098042dd2102f0b258f6990f886c5759692";
    hash = "sha256-NAQnHS+XrMJ/rPgSS5nEQOMBhQtF6mP1i/0QP5arQ64=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/catppuccin-cosmic
    cp -r themes/* $out/share/catppuccin-cosmic/

    runHook postInstall
  '';

  meta = {
    description = "Soothing pastel theme for COSMIC Desktop Environment";
    homepage = "https://github.com/catppuccin/cosmic-desktop";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
