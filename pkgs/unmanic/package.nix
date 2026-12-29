{
  lib,
  stdenv,
  python3,
  fetchPypi,
  buildNpmPackage,
  fetchFromGitHub,
  autoPatchelfHook,
  ffmpeg-full,
  git,
}:
let
  version = "0.4.1";

  src = fetchFromGitHub {
    owner = "Unmanic";
    repo = "unmanic";
    tag = version;
    hash = "sha256-1qbRs9iG1AEogaAa7QUQlLpKx0NXgqYe2VU4/J7vH5E=";
    fetchSubmodules = true;
  };

  frontend = buildNpmPackage {
    pname = "unmanic-frontend";
    inherit version src;
    sourceRoot = "${src.name}/unmanic/webserver/frontend";
    npmDepsHash = "sha256-is6vKdhsL8QJKZXF3tcj2g7RNIoGrHKgz8R2QXeOjHI=";

    nativeBuildInputs = [ autoPatchelfHook ];
    buildInputs = [ stdenv.cc.cc.lib ];
    autoPatchelfIgnoreMissingDeps = [ "libc.musl-x86_64.so.1" ];

    buildPhase = ''
      runHook preBuild
      autoPatchelf node_modules
      npm run build:publish
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -r dist/spa/* $out/
      runHook postInstall
    '';
  };

  # Missing from nixpkgs, or a major version past Unmanic's requirements.txt
  mkPythonDep =
    {
      pname,
      version,
      hash,
      pypiName ? pname,
      ...
    }@args:
    python3.pkgs.buildPythonPackage (
      removeAttrs args [
        "hash"
        "pypiName"
      ]
      // {
        pyproject = true;
        src = fetchPypi {
          pname = pypiName;
          inherit version hash;
        };
        pythonImportsCheck = [ (lib.replaceStrings [ "-" ] [ "_" ] pname) ];
      }
    );

  pythonDeps = with python3.pkgs; {
    json-log-formatter = mkPythonDep {
      pname = "json-log-formatter";
      pypiName = "JSON-log-formatter";
      version = "0.5.2";
      hash = "sha256-exka5AVkaLryt0RcXOZRvZ7mt2tBYqR5p9hdtq4Cny0=";
      build-system = [ setuptools ];
    };

    marshmallow = mkPythonDep {
      pname = "marshmallow";
      version = "3.22.0";
      hash = "sha256-SXL1KRBKIgu4Y31ZWqTJdir75/enfYLcWMFhXXDFgj4=";
      build-system = [ flit-core ];
      # Builds with flit-core 4 too, which nixpkgs moved to
      postPatch = ''
        substituteInPlace pyproject.toml --replace-fail 'flit_core<4' 'flit_core'
      '';
      dependencies = [ packaging ];
    };

    peewee-migrate = mkPythonDep {
      pname = "peewee-migrate";
      pypiName = "peewee_migrate";
      version = "1.13.0";
      hash = "sha256-GrZ/cqCTYAYVXhsxDBijL3nk3/ORfP6xARLKklGHIeU=";
      build-system = [ poetry-core ];
      # Pins an older peewee than nixpkgs ships
      pythonRelaxDeps = [ "peewee" ];
      dependencies = [
        click
        peewee
      ];
    };
  };
in
python3.pkgs.buildPythonApplication {
  pname = "unmanic";
  inherit version src;
  pyproject = true;

  # Took files still being copied in: wrong size metrics, and could have processed part of a film.
  # On reviews: drop once upstream's `EventMonitorManager` waits for new files to stop changing
  patches = [ ./settle.patch ];

  build-system = [ python3.pkgs.setuptools ];

  nativeBuildInputs = [ git ];

  # Tornado: the pinned 6.3.3 misses years of security fixes
  pythonRelaxDeps = [
    "psutil"
    "tornado"
  ];

  dependencies =
    (with python3.pkgs; [
      inquirer
      peewee
      psutil
      py-cpuinfo
      requests
      requests-toolbelt
      schedule
      sentry-sdk
      swagger-ui-py
      tornado
      watchdog
      xxhash
    ])
    ++ lib.attrValues pythonDeps;

  pythonImportsCheck = [ "unmanic" ];

  postPatch = ''
    # Skip the Node.js build step; the frontend is built separately
    substituteInPlace setup.py \
      --replace-fail "self.run_command('build-frontend')" "" \
      --replace-fail "versioninfo.version()" "'${version}'" \
      --replace-fail "versioninfo.full_version()" "'${version}'"
    # peewee 4 only takes these from the class: the first start crashed
    substituteInPlace unmanic/libs/session.py \
      --replace-fail "db_installation.delete()" "Installation.delete()"
  '';

  postInstall =
    let
      webServerPath = "$out/${python3.sitePackages}/unmanic/webserver";
    in
    ''
      mkdir -p ${webServerPath}/public
      cp -r ${frontend}/* ${webServerPath}/public
      rm -rf ${webServerPath}/frontend
    '';

  makeWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [ ffmpeg-full ])
  ];

  # Lets nix-update refresh the frontend's npmDepsHash on version bumps
  passthru.npmDeps = frontend.npmDeps;

  meta = {
    description = "Unmanic - Library Optimiser";
    homepage = "https://github.com/Unmanic/unmanic";
    license = lib.licenses.gpl3Only;
    mainProgram = "unmanic";
  };
}
