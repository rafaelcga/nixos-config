{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

# For themes generated from them: $out/share/trilium-stylesheets/theme-next-{dark,light}.css, ...
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "trilium-stylesheets";
  version = "0.109.1";

  src = fetchFromGitHub {
    owner = "TriliumNext";
    repo = "Trilium";
    tag = "v${finalAttrs.version}";
    sparseCheckout = [ "apps/client/src/stylesheets" ];
    hash = "sha256-jT4da2enyThuQG9LEby0IScTWHmF5Fkkd68HmjQDurI=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share
    cp -r apps/client/src/stylesheets $out/share/trilium-stylesheets

    runHook postInstall
  '';

  meta = {
    description = "Trilium Notes' client stylesheets";
    homepage = "https://github.com/TriliumNext/Trilium";
    license = lib.licenses.agpl3Plus;
    platforms = lib.platforms.all;
  };
})
