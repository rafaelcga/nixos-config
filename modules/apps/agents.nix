{ inputs, ... }:
{
  flake.modules.homeManager.agents =
    {
      config,
      lib,
      osConfig,
      ...
    }:
    let
      cfg = config.modules.home-manager.agents;
      inherit (osConfig.networking) hostName;
      inherit (osConfig.system.nixos) release;
      inherit (osConfig.modules.nixos.agent-access) user keyFile;

      # Other hosts letting agents in; `name` first, so this host's config isn't forced
      remoteHosts = lib.filterAttrs (
        name: host: name != hostName && host.config.modules.nixos.agent-access.enable
      ) inputs.self.nixosConfigurations;
      hostAddress =
        host:
        let
          inherit (host.config.modules.nixos.networking) staticIp;
        in
        if staticIp != null then staticIp else host.config.networking.hostName;

      instructions = ''
        # Host: ${hostName} (NixOS ${release})

        A project's own instructions (AGENTS.md, CLAUDE.md, GEMINI.md) override these.

        ## Environment

        - NixOS: no FHS, no `apt`/`dnf`, no global installs. Never `pip install --user`,
          `npm -g`, `curl | sh`, `nix-env -i` or `nix profile install`; system state is
          declarative and the user deploys it.
        ${
          if osConfig.modules.nixos.uv.enable then
            ''
              - No system `python`/`python3`: use `uv run script.py` (deps:
                `uv run --with <pkg> ...`), `uv run python -c '...'` or `uvx <tool>`.''
          else
            "- No system `python`: use `nix shell nixpkgs#python3 -c python3 ...`."
        }
        - Run any other missing tool with `nix shell nixpkgs#<pkg> -c <cmd>`; find the
          package with `nix search nixpkgs <term>`. Don't build a derivation just to run
          something once.
        ${
          if osConfig.programs.nix-ld.enable then
            "- Prebuilt dynamic binaries run through nix-ld, but prefer the nixpkgs package."
          else
            "- Prebuilt dynamic binaries don't run (no `/lib64` loader): use the nixpkgs package."
        }
        - Never run `sudo`, `nixos-rebuild`, `home-manager switch`, `systemctl start/stop/restart`
          or anything else that changes system or user state: say what to run instead.
        - Never read or print secrets: `sops` files, `/run/secrets`, `~/.ssh`, keyrings,
          tokens. Ask the user to add a secret instead.
        - Run slow commands (big downloads, builds) in the background and say what is
          running. Add a timeout to commands that may never exit.
        - Put throwaway files in a fresh `mktemp -d` dir, never in the project.
        ${lib.optionalString osConfig.boot.tmp.useTmpfs "- `/tmp` is RAM-backed: use `mktemp -d -p /var/tmp` for large throwaway files."}
        - Don't repeat a command or search whose result is already known.

        ## Nix projects

        - Flakes only see tracked files: `git add` new files before building or evaluating.
        - Check a change by building it (`nix build <installable> --no-link`). Run it with
          `--dry-run` first: if a big package would build from source, find a cheaper route.
        - In builders, outputs go under `$out`; store paths are read-only, so stream them
          (`sed ... src >$out/file`) rather than edit in place.
        - Format Nix with `nixfmt`.

        ## Research

        - Decide from source, not memory or docs alone: the module that defines an option,
          and the app's code, at the version actually pinned (`flake.lock`, store paths).
          Local nixpkgs of a flake:
          `nix eval --raw --impure --expr '(builtins.getFlake (toString ./.)).inputs.nixpkgs.outPath'`.
        - Online, fetch single raw files at a pinned rev:
          `https://raw.githubusercontent.com/<owner>/<repo>/<rev>/<path>`; locate them with
          `gh search code --repo <owner>/<repo> <term> --limit 10`. Never fetch repo trees or
          API listings; they overflow the context.
        - When something looks broken, search upstream issues and PRs for known bugs and
          accepted fixes.
        - When a choice rests on upstream code, name the file and rev in the reply.

        ${lib.optionalString (remoteHosts != { }) ''
          ## Other hosts

          - Read-only SSH as `${user}`: `ssh -i ${keyFile} ${user}@<host> <cmd>`. ssh reads the
            key; never read or print it yourself.
          - Hosts: ${
            lib.concatStringsSep ", " (
              lib.mapAttrsToList (name: host: "${name} (`${hostAddress host}`)") remoteHosts
            )
          }.
          - The same rules apply there: inspect, never change state. No sudo.
          - Services: `systemctl status <unit>`, `machinectl list`. Logs: `journalctl -u <unit>`;
            OCI containers in `podman-<name>`. nspawn containers' own: `journalctl -D
            /var/lib/nixos-containers/<name>/var/log/journal -u <unit>` (`-m` can't follow
            their links, which point into nspawn's mount namespace).
        ''}
        ## Style

        - Comments say why, not what, in one line where possible.
        - Replies short; don't summarise what the diff already shows.
        - Commit only when asked.
      '';
    in
    {
      options.modules.home-manager.agents = {
        enable = lib.mkEnableOption "Host-level instructions for coding agents" // {
          default = true;
        };
      };

      config = lib.mkIf cfg.enable {
        # Each agent's user-wide instructions file; Zed's native agent reads its own
        home.file =
          lib.genAttrs
            [
              ".claude/CLAUDE.md"
              ".gemini/GEMINI.md"
              ".codex/AGENTS.md"
              ".config/opencode/AGENTS.md"
              ".config/zed/AGENTS.md"
            ]
            (_: {
              text = instructions;
            });
      };
    };
}
