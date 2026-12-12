{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

# Trilium's client stylesheets at a release, for themes generated from them:
# $out/share/trilium-stylesheets/theme-next-{dark,light}.css, ...
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "trilium-stylesheets";
  version = "0.108.1";

  src = fetchFromGitHub {
    owner = "TriliumNext";
    repo = "Trilium";
    tag = "v${finalAttrs.version}";
    sparseCheckout = [ "apps/client/src/stylesheets" ];
    hash = "sha256-B9Wp8DTsGfk6OhIG1kmelFvBMsjL6LpIJYIYCpb7PBM=";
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
