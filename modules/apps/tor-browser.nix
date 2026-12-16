{
  flake.modules.nixos.tor-browser =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.tor-browser;
      tbb = "${pkgs.tor-browser}/share/tor-browser";

      # Only what the Tor Browser 16.0.4 UI itself sets, or it'd stand out from other users.
      # Safer: JavaScript only on HTTPS and without its JIT, media click-to-play. The level alone
      # makes a new profile start as custom, JIT on until a restart: also its values
      # (kSecuritySettings in SecurityLevel.sys.mjs)
      prefs = {
        "browser.security_level.security_slider" = 2;
        "javascript.options.ion" = false;
        "javascript.options.baselinejit" = false;
        "javascript.options.native_regexp" = false;
        "javascript.options.asmjs" = false;
        "javascript.options.wasm" = true;
        "mathml.disabled" = true;
        "gfx.font_rendering.graphite.enabled" = false;
        "gfx.font_rendering.opentype_svg.enabled" = false;
        "svg.disabled" = false;
      };
      userJs = pkgs.writeText "tor-browser-user.js" (
        lib.concatStrings (
          lib.mapAttrsToList (
            name: value: "user_pref(${builtins.toJSON name}, ${builtins.toJSON value});\n"
          ) prefs
        )
      );

      launcher = pkgs.writeShellApplication {
        name = "tor-browser";
        runtimeInputs = [ pkgs.bubblewrap ];
        text = ''
          # A new profile and Tor state in RAM every time, deleted on exit (and at logout, with
          # $XDG_RUNTIME_DIR): nothing of a session reaches the unencrypted disk
          dir=$(mktemp -d "''${XDG_RUNTIME_DIR:?}/tor-browser.XXXXXX")
          # Nor through crashes: systemd-coredump keeps no memory dump with a limit of 0
          ulimit -c 0
          cleanup() {
            kill ''${browser:-} ''${tor:-} 2>/dev/null || true
            wait
            rm -rf "$dir"
          }
          trap cleanup EXIT
          trap 'exit 130' INT TERM HUP
          mkdir -m 700 "$dir"/{tor,sock,home,xdg,profile}
          cp ${userJs} "$dir/profile/user.js"
          # The one place the browser can keep files in
          downloads="$HOME/Downloads/Tor Browser"
          mkdir -p "$downloads"

          # Tor outside the browser's sandbox, as Tor Browser would run it (TorProcess.sys.mjs,
          # its torrc-defaults), plus tor's own seccomp sandbox
          cat >"$dir/torrc" <<EOF
          DataDirectory $dir/tor
          SocksPort unix:$dir/sock/socks ExtendedErrors IPv6Traffic PreferIPv6 KeepAliveIsolateSOCKSAuth
          ControlPort unix:$dir/sock/control
          CookieAuthentication 1
          CookieAuthFile $dir/sock/control_auth_cookie
          AvoidDiskWrites 1
          ClientOnly 1
          Sandbox 1
          GeoIPFile ${tbb}/TorBrowser/Tor/geoip
          GeoIPv6File ${tbb}/TorBrowser/Tor/geoip6
          Log notice file $dir/tor/log
          EOF
          # Its own sandbox too: it parses what relays send, so it sees only its files
          bwrap \
            --unshare-all --share-net --die-with-parent --new-session --cap-drop ALL \
            --ro-bind /nix/store /nix/store \
            --ro-bind-try /etc/resolv.conf /etc/resolv.conf \
            --dev /dev \
            --proc /proc \
            --bind "$dir/tor" "$dir/tor" \
            --bind "$dir/sock" "$dir/sock" \
            --ro-bind "$dir/torrc" "$dir/torrc" \
            --clearenv \
            -- ${lib.getExe pkgs.tor} --defaults-torrc /dev/null -f "$dir/torrc" >/dev/null &
          tor=$!
          for _ in $(seq 100); do
            [ -S "$dir/sock/control" ] && [ -s "$dir/sock/control_auth_cookie" ] && break
            sleep 0.1
          done

          # The browser has no network, only Tor's sockets: an exploit can't reveal the real
          # address by connecting around Tor, nor read anything of $HOME
          gpu=()
          for dev in /dev/dri /dev/nvidia*; do
            if [ -e "$dev" ]; then gpu+=(--dev-bind "$dev" "$dev"); fi
          done
          bwrap \
            --unshare-all --die-with-parent --new-session --cap-drop ALL \
            --ro-bind /nix/store /nix/store \
            --ro-bind-try /run/opengl-driver /run/opengl-driver \
            --ro-bind /sys /sys \
            --dev /dev "''${gpu[@]}" \
            --proc /proc \
            --tmpfs /tmp \
            --bind "$dir/home" "$dir/home" \
            --bind "$downloads" "$dir/home/Downloads" \
            --bind "$dir/xdg" "$dir/xdg" \
            --bind "$dir/profile" "$dir/profile" \
            --ro-bind "$dir/sock" "$dir/sock" \
            --ro-bind "$XDG_RUNTIME_DIR/''${WAYLAND_DISPLAY:?}" "$dir/xdg/$WAYLAND_DISPLAY" \
            --ro-bind-try "$XDG_RUNTIME_DIR/pulse/native" "$dir/xdg/pulse/native" \
            --clearenv \
            --setenv HOME "$dir/home" \
            --setenv XDG_RUNTIME_DIR "$dir/xdg" \
            --setenv WAYLAND_DISPLAY "$WAYLAND_DISPLAY" \
            --setenv TOR_SKIP_LAUNCH 1 \
            --setenv TOR_CONTROL_IPC_PATH "$dir/sock/control" \
            --setenv TOR_CONTROL_COOKIE_AUTH_FILE "$dir/sock/control_auth_cookie" \
            --setenv TOR_SOCKS_IPC_PATH "$dir/sock/socks" \
            -- ${lib.getExe pkgs.tor-browser} --profile "$dir/profile" "$@" >/dev/null 2>&1 &
          # Its output would go to the journal, on disk. In the background, so a signal reaches the
          # cleanup: its own session wouldn't get it
          browser=$!
          wait "$browser"
        '';
      };
    in
    {
      options.modules.nixos.tor-browser = {
        enable = lib.mkEnableOption "Enable amnesic, sandboxed Tor Browser";
      };

      config = lib.mkIf cfg.enable {
        environment.systemPackages = [
          # Tor Browser's launcher and icons, its `tor-browser` replaced by the sandboxed one
          (pkgs.symlinkJoin {
            name = "tor-browser-sandboxed";
            paths = [ pkgs.tor-browser ];
            postBuild = ''
              rm $out/bin/tor-browser
              ln -s ${lib.getExe launcher} $out/bin/tor-browser
            '';
          })
        ];
      };
    };
}
