{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchPnpmDeps,
  nodejs,
  pnpm_10,
  pnpmConfigHook,
  # API the frontend sends requests to (`WEB_DEFAULT_API`); baked in at build time
  defaultApi ? "https://api.cobalt.tools/",
  # Default of Settings > Local processing; false leaves all processing to the API
  localProcessing ? true,
}:

# cobalt's web frontend: static files at $out/share/cobalt-web. No analytics
# (`WEB_PLAUSIBLE_HOST` unset) nor sitemap (`WEB_HOST` unset)
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "cobalt-web";
  # No release tags: versions are commits on main
  version = "0-unstable-2026-04-06";

  src = fetchFromGitHub {
    owner = "imputnet";
    repo = "cobalt";
    rev = "a636575b09de1fc55d9b8cd98cac88f5f2f16b42";
    hash = "sha256-FvVr0uBko/32cFGHW550kZiT8Qgm+OuhTbmbi/WCLQg=";
  };

  pnpmWorkspaces = [
    "@imput/cobalt-web"
    "@imput/version-info"
  ];

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs)
      pname
      version
      src
      pnpmWorkspaces
      ;
    pnpm = pnpm_10;
    fetcherVersion = 5;
    hash = "sha256-FgkYHH1ttKEdRkds8Wd3iVBlgubQhj+4JDlA0c3PWug=";
  };

  nativeBuildInputs = [
    nodejs
    pnpm_10
    pnpmConfigHook
  ];

  postPatch = lib.optionalString (!localProcessing) ''
    substituteInPlace web/src/lib/settings/defaults.ts \
      --replace-fail 'device.supports.defaultLocalProcessing ? "preferred" : "disabled"' '"disabled"'
  '';

  env.WEB_DEFAULT_API = defaultApi;

  buildPhase = ''
    runHook preBuild

    # @imput/version-info reads the commit, branch and remote from .git
    mkdir -p .git/logs
    echo "0000000000000000000000000000000000000000 ${finalAttrs.src.rev} nix <nix> 0 +0000" >.git/logs/HEAD
    echo "ref: refs/heads/main" >.git/HEAD
    printf '[remote "origin"]\n\turl = https://github.com/imputnet/cobalt.git\n' >.git/config

    pnpm --filter=@imput/cobalt-web build

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share
    cp -r web/build $out/share/cobalt-web

    runHook postInstall
  '';

  meta = {
    description = "Web frontend of cobalt, the media downloader";
    homepage = "https://github.com/imputnet/cobalt";
    license = lib.licenses.cc-by-nc-sa-40;
    platforms = lib.platforms.all;
  };
})
