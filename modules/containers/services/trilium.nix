{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.containers.services.trilium;
      passwordSecret = "passwords/services";

      # The password also encrypts the protected notes' key, so it's only ever set or changed
      # through Trilium (old to new), never overwritten. The last one applied is kept to change
      # from on rotation
      setPassword = pkgs.writeShellApplication {
        name = "trilium-password";
        runtimeInputs = with pkgs; [
          coreutils
          curl
          jq
        ];
        text = ''
          url=${lib.escapeShellArg cfg.url}
          applied=$STATE_DIRECTORY/password
          jar=$RUNTIME_DIRECTORY/cookies
          export NEW CURRENT
          NEW=$(<${config.sops.secrets.${passwordSecret}.path})

          request() {
            curl --silent --show-error --max-time 60 --cookie "$jar" --cookie-jar "$jar" "$@"
          }
          # A session logged in with the password on stdin
          login() {
            rm -f "$jar"
            [[ $(request -o /dev/null -w '%{http_code}' --data-urlencode password@- "$url/login") == 302 ]]
          }
          record() { printf '%s' "$NEW" >"$applied"; }

          for _ in $(seq 60); do
            curl --silent --fail --max-time 5 "$url/api/health-check" >/dev/null && break
            sleep 5
          done
          bootstrap=$(curl --fail --silent --show-error --max-time 60 "$url/bootstrap")

          if [[ $(jq .dbInitialized <<<"$bootstrap") != true ]]; then
            echo "Not set up yet: the password is set on the next start"
            exit 0
          fi

          if [[ $(jq .passwordSet <<<"$bootstrap") == false ]]; then
            jq -rn 'env.NEW | @uri | "password1=\(.)&password2=\(.)"' |
              request --fail-with-body -o /dev/null --data-binary @- "$url/set-password"
            record
            echo "Set the password"
            exit 0
          fi

          if printf '%s' "$NEW" | login; then
            record
            exit 0
          fi

          if [[ ! -f $applied ]] || ! CURRENT=$(<"$applied") || ! printf '%s' "$CURRENT" | login; then
            echo "Trilium's password is neither the services password nor the last one applied:" \
              "change it to the services password once in Options > Password" >&2
            exit 1
          fi

          csrf=$(request --fail-with-body "$url/bootstrap" | jq -er .csrfToken)
          jq -n '{current_password: env.CURRENT, new_password: env.NEW}' |
            request --fail-with-body -H "x-csrf-token: $csrf" -H "Content-Type: application/json" \
              --data-binary @- "$url/api/password/change" |
            jq -e .success >/dev/null
          record
          echo "Changed the password"
        '';
      };
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.trilium = {
          uid = 9;
          engine = "oci";
          image = "docker.io/triliumnext/trilium:latest";
          # Runs as the host's container user (uid 2000 inside), so its files are owned by it
          ociHostId = config.modules.nixos.containers.user.uid;
          containerPort = 8080;
          dataDir = "/home/node/trilium-data";
          # Read by `setPassword`, on the host
          secrets.${passwordSecret} = { };
          environment.TRILIUM_NETWORK_TRUSTEDREVERSEPROXY = "1";
          caddy.trilium = {
            # Web form, desktop sync, token/web clipper and ETAPI logins
            loginPaths = [
              "/login"
              "/api/login/sync"
              "/api/login/token"
              "/api/sender/login"
              "/etapi/auth/login"
            ];
            extraConfig = ''
              header Content-Security-Policy "default-src 'self' 'unsafe-inline' 'unsafe-eval' data: blob:; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; font-src 'self' data:; connect-src 'self' ws: wss: http: https:; worker-src 'self' blob:; frame-src 'self' blob:; frame-ancestors 'self';"
              header -X-Frame-Options
            '';
          };
        };
      }
      (lib.mkIf cfg.enable {
        # On every container start, which a change of the secret triggers
        systemd.services.trilium-password = {
          description = "Set Trilium's password to the services password";
          after = [ cfg.unitName ];
          partOf = [ cfg.unitName ];
          # The container unit reruns it on restarts; the target starts it on switches, which
          # start new units only through active targets
          wantedBy = [
            cfg.unitName
            "multi-user.target"
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe setPassword;
            StateDirectory = "trilium-password";
            StateDirectoryMode = "0700";
            RuntimeDirectory = "trilium-password";
            RuntimeDirectoryMode = "0700";
            UMask = "0077";
          };
        };
      })
    ];
}
