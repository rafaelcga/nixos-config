{
  lib,
  bun,
  nodejs,
  stdenv,
  stdenvNoCC,
  fetchFromGitHub,
  fetchurl,
  zstd,
  writableTmpDirAsHomeHook,
  # The vertd conversion backend the frontend talks to (PUB_VERTD_URL); baked in at build
  # time. A URL, or a path on the frontend's own origin ("/" if its server proxies /api)
  vertdUrl ? "https://vertd.vert.sh",
}:

let
  # Copied from nixpkgs' pkgs/by-name/op/opencode/package.nix (rev 39b5f66b): fetches
  # every platform's deps into a cache the build installs from offline
  fetchBunDeps =
    {
      pname,
      src,
      version,
      hash ? lib.fakeHash,
    }:
    stdenv.mkDerivation {
      pname = "${pname}-bun-deps";
      inherit version src;

      __structuredAttrs = true;
      strictDeps = true;

      impureEnvVars = lib.fetchers.proxyImpureEnvVars ++ [
        "GIT_PROXY_COMMAND"
        "SOCKS_SERVER"
      ];

      nativeBuildInputs = [
        bun
        writableTmpDirAsHomeHook
        zstd
      ];

      dontConfigure = true;

      buildPhase = ''
        runHook preBuild

        export BUN_INSTALL_CACHE_DIR=$(mktemp -d)/bun-cache
        bun pm fetch --os='*' --cpu='*' --libc='*'
        find "$BUN_INSTALL_CACHE_DIR" -mindepth 2 -maxdepth 3 -type l -delete
        find "$BUN_INSTALL_CACHE_DIR" -mindepth 1 -maxdepth 2 -type d -empty -delete

        mkdir -p $out
        LC_ALL=C tar \
          --sort=name \
          --mtime="@$SOURCE_DATE_EPOCH" \
          --owner=0 --group=0 --numeric-owner \
          --pax-option=exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime \
          --zstd -cf $out/bun-cache.tar.zst \
          -C "$BUN_INSTALL_CACHE_DIR" .

        runHook postBuild
      '';

      outputHash = hash;
      outputHashMode = "recursive";
    };

  # paraglide loads its plugins from a CDN; the sandbox has no network, so
  # vendor them. They're ESM, so they must be copied as .mjs (a store path's
  # .js would parse as CJS and choke on the export statements)
  pluginMessageFormat = fetchurl {
    url = "https://cdn.jsdelivr.net/npm/@inlang/plugin-message-format@4.6.4/dist/index.js";
    hash = "sha256-4HWYlGjFzgggrAAwBEpkWjyXmYc0ixZXuK9tcWtq1wQ=";
  };

  pluginMFunctionMatcher = fetchurl {
    url = "https://cdn.jsdelivr.net/npm/@inlang/plugin-m-function-matcher@2.4.6/dist/index.js";
    hash = "sha256-DBW+f48mfmRbyC0vgc0Dce+r0pCMtaBBQNpjRfBqLWU=";
  };
in

# VERT's web frontend: static files at $out/share/vert-web, built with our own
# vertd and without donations or analytics
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "vert-web";
  # No release tags: versions are commits on main
  version = "0-unstable-2026-11-26";

  src = fetchFromGitHub {
    owner = "VERT-sh";
    repo = "VERT";
    rev = "5f014fb6fc9fadf17ac226741dd25058a6092c96";
    hash = "sha256-z88VVrZz8NeyzFiVTh2sk8nyKZw+MZ1nRPIOMjExv1g=";
  };

  bunDeps = fetchBunDeps {
    inherit (finalAttrs) pname version src;
    hash = "sha256-1DWA/vuYJSX2vkcy67OW52YoKxOWRGWw8KylIUpAexs=";
  };

  postPatch = ''
    mkdir -p project.inlang/plugins
    install -m644 ${pluginMessageFormat} project.inlang/plugins/message-format.mjs
    install -m644 ${pluginMFunctionMatcher} project.inlang/plugins/m-function-matcher.mjs
    substituteInPlace project.inlang/settings.json \
      --replace-fail https://cdn.jsdelivr.net/npm/@inlang/plugin-message-format@4/dist/index.js \
        "$PWD/project.inlang/plugins/message-format.mjs" \
      --replace-fail https://cdn.jsdelivr.net/npm/@inlang/plugin-m-function-matcher@2/dist/index.js \
        "$PWD/project.inlang/plugins/m-function-matcher.mjs"
  ''
  # Upstream takes a scheme-less value for a host name
  + lib.optionalString (lib.hasPrefix "/" vertdUrl) ''
    substituteInPlace src/lib/sections/settings/vertdSettings.svelte.ts \
      --replace-fail 'const trimmed = value.trim();' \
        'const trimmed = value.trim().startsWith("/") ? new URL(value.trim(), location.origin).href : value.trim();'
  '';

  nativeBuildInputs = [
    bun
    # nodejs is for patchShebangs: the npm script bins shebang `env node`
    nodejs
    zstd
    writableTmpDirAsHomeHook
  ];

  configurePhase = ''
    runHook preConfigure

    export BUN_INSTALL_CACHE_DIR="$(mktemp -d)"
    tar --zstd --no-same-owner -xf "$bunDeps/bun-cache.tar.zst" -C "$BUN_INSTALL_CACHE_DIR"

    bun install --offline --frozen-lockfile --ignore-scripts
    patchShebangs node_modules

    runHook postConfigure
  '';

  # SvelteKit bakes the public env vars (src/env.ts) into the bundle at build
  env = {
    # Shown in the about page; read from git otherwise, absent here
    SOURCE_COMMIT = finalAttrs.src.rev;
    PUB_ENV = "production";
    PUB_HOSTNAME = "";
    PUB_PLAUSIBLE_URL = "";
    PUB_VERTD_URL = vertdUrl;
    PUB_DISABLE_ALL_EXTERNAL_REQUESTS = "false";
    # Hashing needs a secure context; the app warns to disable failure blocks over plain HTTP
    PUB_DISABLE_FAILURE_BLOCKS = "true";
    PUB_DONATION_URL = "";
    PUB_STRIPE_KEY = "";
  };

  buildPhase = ''
    runHook preBuild

    bun run build

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share
    cp -r build $out/share/vert-web

    runHook postInstall
  '';

  meta = {
    description = "Web frontend of VERT, the self-hosted file converter";
    homepage = "https://github.com/VERT-sh/VERT";
    license = lib.licenses.agpl3Only;
    platforms = lib.platforms.all;
  };
})
