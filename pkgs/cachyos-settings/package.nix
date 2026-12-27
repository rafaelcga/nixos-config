{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  makeWrapper,
  bash,
  coreutils,
  gawk,
  glibc,
  gnugrep,
  gnused,
  hdparm,
  iw,
  lua5_4,
  pciutils,
  power-profiles-daemon,
  sbctl,
  sbsigntool,
  systemd,
  tzdata,
  util-linux,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "cachyos-settings";
  version = "1.4.9";

  src = fetchFromGitHub {
    owner = "CachyOS";
    repo = "CachyOS-Settings";
    tag = finalAttrs.version;
    hash = "sha256-Ez7PecXuteqHMjC22rXNafih8Gw9bVddGvrRw7jpw08=";
  };

  strictDeps = true;
  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [
    bash
    (lua5_4.withPackages (ps: [ ps.luv ])) # topmem
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share
    cp -r etc usr/bin usr/lib $out/
    cp -r usr/share/{X11,icons} $out/share/

    # They set up and check a boot entry for CachyOS' own signed kernel, installed with pacman
    rm $out/bin/eac-{setup,status}
    # They contact CachyOS' servers: debug symbols and log uploads
    rm -r $out/etc/debuginfod $out/bin/{cachyos-bugreport.sh,paste-cachyos}

    substituteInPlace $out/lib/udev/rules.d/69-hdparm.rules \
      --replace-fail /usr/bin/hdparm ${lib.getExe hdparm}
    substituteInPlace $out/lib/udev/rules.d/20-audio-pm.rules \
      --replace-fail /usr/lib/udev/audio-pm-ctl $out/lib/udev/audio-pm-ctl
    substituteInPlace $out/lib/systemd/system/pci-latency.service \
      --replace-fail /usr/bin/pci-latency $out/bin/pci-latency
    substituteInPlace $out/lib/systemd/system/cachyos-iw-set-regdomain.service \
      --replace-fail /usr/lib/iw-set-regdomain $out/lib/iw-set-regdomain
    substituteInPlace $out/lib/iw-set-regdomain \
      --replace-fail /usr/bin/iw ${lib.getExe iw} \
      --replace-fail /usr/bin/logger ${lib.getExe' util-linux "logger"} \
      --replace-fail /usr/share/zoneinfo ${tzdata}/share/zoneinfo
    substituteInPlace $out/bin/game-performance \
      --replace-fail '"powerprofilesctl"' '"${lib.getExe' power-profiles-daemon "powerprofilesctl"}"' \
      --replace-fail '-v powerprofilesctl' '-v ${lib.getExe' power-profiles-daemon "powerprofilesctl"}' \
      --replace-fail 'exec systemd-inhibit' 'exec ${lib.getExe' systemd "systemd-inhibit"}'
    substituteInPlace $out/bin/kerver \
      --replace-fail /lib64/ld-linux-x86-64.so.2 ${glibc}/lib/ld-linux-x86-64.so.2
    substituteInPlace $out/bin/zink-run \
      --replace-fail /usr/share/glvnd /run/opengl-driver/share/glvnd

    runHook postInstall
  '';

  # After patchShebangs. udev, systemd and its generators run these with a minimal PATH
  postFixup = ''
    patchShebangs --host $out/lib/iw-set-regdomain $out/lib/udev/audio-pm-ctl \
      $out/lib/systemd/{system-generators/xswap-generator,user-generators/cachyos-oomd-generator}

    wrapProgram $out/lib/iw-set-regdomain \
      --prefix PATH : ${
        lib.makeBinPath [
          coreutils
          gawk
          gnused
          systemd
        ]
      }
    wrapProgram $out/lib/udev/audio-pm-ctl \
      --prefix PATH : ${
        lib.makeBinPath [
          coreutils
          gnugrep
        ]
      }
    for generator in $out/lib/systemd/{system,user}-generators/*; do
      wrapProgram $generator --prefix PATH : ${lib.makeBinPath [ coreutils ]}
    done
    wrapProgram $out/bin/sbctl-batch-sign \
      --prefix PATH : ${
        lib.makeBinPath [
          gawk
          sbctl
          sbsigntool
        ]
      }
    wrapProgram $out/bin/pci-latency \
      --prefix PATH : ${
        lib.makeBinPath [
          coreutils
          pciutils
        ]
      }
  '';

  meta = {
    description = "Settings used for CachyOS";
    homepage = "https://github.com/CachyOS/CachyOS-Settings";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
  };
})
