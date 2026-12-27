{
  flake.modules.nixos.boot =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.boot;
    in
    {
      options.modules.nixos.boot = {
        configurationLimit = lib.mkOption {
          type = lib.types.int;
          # Bounds ESP use: a kernel and initrd pair is ~60 MiB, or ~115 with NVIDIA's firmware
          default = 10;
          description = "Maximum number of latest generations in the boot menu.";
        };
      };

      config = {
        boot = {
          loader = {
            efi = {
              canTouchEfiVariables = true;
              efiSysMountPoint = "/boot";
            };
            systemd-boot = {
              enable = true;
              editor = false;
              inherit (cfg) configurationLimit;

              # Servers reboot unattended: fall back after 3 failed boots of a new generation
              bootCounting.enable = lib.mkDefault config.modules.nixos.upgrade.enable;

              # Highlight the last booted entry (`@saved`, which bypasses boot counting), or the new
              # generation after a rebuild. Store paths only: nh (>= 4.5) gives a minimal PATH
              extraInstallCommands =
                let
                  sed = lib.getExe pkgs.gnused;
                  chattr = lib.getExe' pkgs.e2fsprogs "chattr";
                  loaderConf = "${config.boot.loader.efi.efiSysMountPoint}/loader/loader.conf";
                  # systemd-boot's vendor GUID (Boot Loader Interface spec)
                  loaderGuid = "4a67b082-0a4c-41cf-b6c7-440b29bb8c4f";
                  # What `@saved` reads; bootctl can't set it, and a oneshot boot isn't saved
                  savedEntryVar = "/sys/firmware/efi/efivars/LoaderEntryLastBooted-${loaderGuid}";
                in
                lib.mkIf (!config.boot.loader.systemd-boot.bootCounting.enable) ''
                  generation=$(${sed} -n 's/^default[[:space:]]\+//p' ${lib.escapeShellArg loaderConf})
                  if [[ -n $generation && $generation != @saved ]]; then
                    ${sed} -i 's/^default[[:space:]].*/default @saved/' ${lib.escapeShellArg loaderConf}

                    # Entry IDs are ASCII ([a-z0-9.-]): in UTF-16LE, each byte plus a NUL
                    id_utf16=$(${sed} 's/./&\\x00/g' <<<"$generation")
                    # A single write: attributes (non-volatile, boot, runtime), then ID + NUL
                    ${chattr} -i ${savedEntryVar} 2>/dev/null || true
                    printf '\x07\x00\x00\x00%b\x00\x00' "$id_utf16" > ${savedEntryVar} || true
                  fi
                '';
            };
          };

          tmp = {
            useTmpfs = true; # /tmp on RAM
            cleanOnBoot = true;
          };
        };

        # Builds go to $TMPDIR: large ones could fill the RAM-backed /tmp
        systemd.services.nix-daemon.environment.TMPDIR = lib.mkIf config.boot.tmp.useTmpfs "/var/tmp";

        services.fwupd.enable = true; # firmware updates

        # github:CachyOS/CachyOS-Settings/blob/master/usr/lib/systemd/zram-generator.conf
        zramSwap = {
          enable = true;
          memoryPercent = 100; # amount of ZRAM == system RAM
          priority = 100;
          algorithm = "zstd";
        };
      };
    };
}
