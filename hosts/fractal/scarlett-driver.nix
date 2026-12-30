# Scarlett 2i2 (4th Gen) firmware 2449+ moved its settings, and the driver in Linux before 7.5
# reads and writes the wrong ones, crashing alsa-scarlett-gui. Rebuild only the USB audio modules
# with the upstream fix: https://github.com/geoffreybennett/alsa-scarlett-gui/issues/278
# Drop once the patches fail as already applied: the fix is also tagged for stable kernels.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.boot.kernelPackages) kernel kernelModuleMakeFlags;

  upstreamCommit =
    rev: hash:
    pkgs.fetchpatch {
      url = "https://github.com/torvalds/linux/commit/${rev}.patch";
      inherit hash;
    };

  driver = pkgs.stdenv.mkDerivation {
    pname = "snd-usb-audio-scarlett";
    inherit (kernel) version src;

    # The rest of the kernel comes from its `dev` output
    unpackPhase = ''
      runHook preUnpack
      mkdir source
      tar -xf $src -C source --strip-components=1 --wildcards '*/sound/usb'
      runHook postUnpack
    '';
    sourceRoot = "source";

    patches = [
      (upstreamCommit "2992cc5b646f1375c0f9bef807da970fa85cba0b" "sha256-P5P9tE4YTP+bVF5WJKjl0LhZPi95f9YYLBLFpG2QpSI=")
      (upstreamCommit "848a68e764a7ec6ac7d87b3193ed20dd1c351e58" "sha256-4/lavDBF/B9/sPJt4z1N3niIRWxbLMd+3PaIgIPHQkc=")
    ];

    nativeBuildInputs = kernel.moduleBuildDependencies;

    makeFlags = kernelModuleMakeFlags ++ [
      "-C"
      "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
      "M=$(PWD)/sound/usb"
    ];
    enableParallelBuilding = true;
    buildFlags = [ "modules" ];
    installTargets = [ "modules_install" ];
    # depmod prefers `updates` over the kernel's own modules
    installFlags = [
      "INSTALL_MOD_PATH=${placeholder "out"}"
      "INSTALL_MOD_DIR=updates"
    ];
  };
in
{
  boot.extraModulePackages = lib.optional (lib.versionOlder kernel.version "7.5") driver;
}
