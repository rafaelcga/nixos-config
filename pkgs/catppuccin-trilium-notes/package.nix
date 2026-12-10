{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

# The port's theme notes, one per flavor and accent:
# $out/share/catppuccin-trilium-notes/<flavor>/catppuccin-<flavor>-<accent>.css
stdenvNoCC.mkDerivation {
  pname = "catppuccin-trilium-notes";
  version = "0-unstable-2025-03-27";

  src = fetchFromGitHub {
    owner = "catppuccin";
    repo = "trilium-notes";
    rev = "c3eb02fdf0c9bd4357371180cb4a994f72aa7f7b";
    hash = "sha256-9gSjCfYK5ZLeJd80a2dXB63/Q2K2aoOXd05b9BD/ioA=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share
    cp -r themes $out/share/catppuccin-trilium-notes

    runHook postInstall
  '';

  meta = {
    description = "Soothing pastel theme for Trilium Notes";
    homepage = "https://github.com/catppuccin/trilium-notes";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
