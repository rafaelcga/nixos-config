#!/usr/bin/env nix-shell
# shellcheck shell=bash
#!nix-shell --quiet -i bash -p coreutils findutils nix openssh

set -euo pipefail

REPO_DIR="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
SERVER_HOST="beelink"

function usage() {
  echo "Usage: $(basename "${BASH_SOURCE[0]}") [-s <user@host>] [config.json]"
  echo ""
  echo "Installs a Firefly III Data Importer config on the server, e.g. after renewing the"
  echo "Enable Banking authorization: copies it over and runs firefly-iii-install-config there."
  echo ""
  echo "Options:"
  echo "  -s <user@host>  Server to install to (default: $SERVER_HOST's static IP from the flake)."
  echo "  config.json     Config to install (default: newest ~/Downloads/import_config_*.json)."
  exit 1
}

server=""
while getopts ":s:" opt; do
  case $opt in
    s) server="$OPTARG" ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[[ $# -le 1 ]] || usage

config="${1:-}"
if [[ -z "$config" ]]; then
  config="$(find "$HOME/Downloads" -maxdepth 1 -name 'import_config_*.json' -printf '%T@ %p\n' \
    | sort -rn | head -1 | cut -d' ' -f2-)"
  if [[ -z "$config" ]]; then
    echo "[❌] No import_config_*.json in ~/Downloads" >&2
    exit 1
  fi
fi
if [[ ! -f "$config" ]]; then
  echo "[❌] $config not found" >&2
  exit 1
fi

if [[ -z "$server" ]]; then
  ip="$(nix eval --raw "$REPO_DIR#nixosConfigurations.$SERVER_HOST.config.modules.nixos.networking.staticIp")"
  server="$USER@$ip"
fi

echo "Installing $config ($(date -r "$config" '+%F %R')) on $server"

# One connection for the three steps: a single login
control="$(mktemp -u "${XDG_RUNTIME_DIR:-/tmp}/renew_firefly_import.XXXXXX")"
ssh_opts=(-o ControlMaster=auto -o "ControlPath=$control" -o ControlPersist=60)
trap 'ssh "${ssh_opts[@]}" -O exit "$server" 2>/dev/null || true' EXIT

remote="$(ssh "${ssh_opts[@]}" "$server" mktemp --suffix=.json)"
scp -q "${ssh_opts[@]}" "$config" "$server:$remote"
# -t: sudo asks for the password; the copy is removed either way
ssh -t "${ssh_opts[@]}" "$server" \
  "firefly-iii-install-config $(printf %q "$remote"); s=\$?; rm -f $(printf %q "$remote"); exit \$s"
