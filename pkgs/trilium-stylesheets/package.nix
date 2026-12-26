{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

# For themes generated from them: $out/share/trilium-stylesheets/theme-next-{dark,light}.css, ...
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "trilium-stylesheets";
  version = "0.109.0";

  src = fetchFromGitHub {
    owner = "TriliumNext";
    repo = "Trilium";
    tag = "v${finalAttrs.version}";
    sparseCheckout = [ "apps/client/src/stylesheets" ];
    hash = "sha256-8mppGbNWRfZ8l3w/d/SRYw6w9LUn84KQgM1k/ZnL7/M=";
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
