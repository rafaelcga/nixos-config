#!/usr/bin/env nix-shell
# shellcheck shell=bash
#!nix-shell --quiet -i bash -p sops gawk

# Stores a Proton VPN WireGuard config as the secrets of `modules.nixos.containers.vpns.<name>`:
#   wireguard/proton/<name>/{private_key,public_key,endpoint}
#
#   provision_proton_vpn.sh <name> <proton.conf> [secrets file]
#       From a config downloaded from Proton's dashboard (delete it afterwards).
#       Port-forwarding VPNs (qbittorrent, slskd) need a P2P server and NAT-PMP on
#   provision_proton_vpn.sh --migrate [secrets file]
#       Moves the pre-instances wireguard/proton/* secrets to wireguard/proton/mask/*
#
# Values are only passed through stdin. Secrets file defaults to secrets/beelink.yaml

set -euo pipefail

REPO_DIR="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
KEYS=(private_key public_key endpoint)
ENDPOINT_PORT=51820 # Fixed in modules/nixos/containers/vpn/proton.nix

usage() {
  sed -n '6,10s/^# \{0,1\}//p' "${BASH_SOURCE[0]}" >&2
  exit 1
}

fail() {
  echo "[❌] $*" >&2
  exit 1
}

index() { # <name> <key>
  printf '["wireguard"]["proton"]["%s"]["%s"]' "$1" "$2"
}

store() { # <secrets file> <index> <value>
  printf '"%s"' "$3" | sops set --value-stdin "$1" "$2"
  echo "[✔️] Set $2"
}

# Fields of an INI section: `get <file> <section> <key>`
get() {
  awk -v section="[$2]" -v key="$3" '
    /^[[:space:]]*\[/ { in_section = ($1 == section); next }
    in_section && $1 == key { sub(/^[^=]*=[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print; exit }
  ' "$1"
}

migrate() {
  local secrets_file="$1" key value
  for key in "${KEYS[@]}"; do
    local old="[\"wireguard\"][\"proton\"][\"$key\"]"
    value="$(sops decrypt --extract "$old" "$secrets_file" 2>/dev/null)" ||
      fail "$old not found: nothing to migrate"
    store "$secrets_file" "$(index mask "$key")" "$value"
    sops unset "$secrets_file" "$old"
    echo "[✔️] Removed $old"
  done
}

provision() {
  local name="$1" config="$2" secrets_file="$3"
  [[ $name =~ ^[a-z0-9_-]+$ ]] || fail "Invalid VPN name: $name"
  [[ -f $config ]] || fail "$config not found"

  local private_key public_key endpoint host port
  private_key="$(get "$config" Interface PrivateKey)"
  public_key="$(get "$config" Peer PublicKey)"
  endpoint="$(get "$config" Peer Endpoint)"
  host="${endpoint%:*}"
  port="${endpoint##*:}"

  local base64_key='^[A-Za-z0-9+/]{43}=$'
  [[ $private_key =~ $base64_key ]] || fail "No valid [Interface] PrivateKey in $config"
  [[ $public_key =~ $base64_key ]] || fail "No valid [Peer] PublicKey in $config"
  [[ $host =~ ^[A-Za-z0-9.:-]+$ ]] || fail "No valid [Peer] Endpoint in $config"
  [[ $port == "$ENDPOINT_PORT" ]] || fail "Endpoint port $port, but the module uses $ENDPOINT_PORT"

  # Proton notes its options as comments, e.g. "# NAT-PMP (Port Forwarding) = on"
  if ! grep -qiE '^#[[:space:]]*NAT-PMP.*=[[:space:]]*on' "$config"; then
    echo "[⚠️] NAT-PMP doesn't look enabled in $config: fine only for masking VPNs" >&2
  fi

  store "$secrets_file" "$(index "$name" private_key)" "$private_key"
  store "$secrets_file" "$(index "$name" public_key)" "$public_key"
  store "$secrets_file" "$(index "$name" endpoint)" "$host"
}

case "${1:-}" in
  --migrate)
    (($# <= 2)) || usage
    cd "$REPO_DIR"
    secrets_file="${2:-secrets/beelink.yaml}"
    [[ -f $secrets_file ]] || fail "$secrets_file not found"
    migrate "$secrets_file"
    ;;
  "" | -h | --help) usage ;;
  *)
    (($# == 2 || $# == 3)) || usage
    [[ -f $2 ]] || fail "$2 not found"
    config="$(realpath "$2")" # Relative to where it was called from
    cd "$REPO_DIR"
    secrets_file="${3:-secrets/beelink.yaml}"
    [[ -f $secrets_file ]] || fail "$secrets_file not found"
    provision "$1" "$config" "$secrets_file"
    ;;
esac
