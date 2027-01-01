#!/usr/bin/env bash
# Brings Radarr, Sonarr and Prowlarr in line with the declared state, through their APIs.
# Usage: servarr-sync STATE_JSON
#
# Per app, STATE_JSON holds:
#   url, key        API base URL, and the API key
#   config          { section: values } merged into GET/PUT config/<section>
#   rootFolders     paths created when missing
#   tags            labels created when missing; `tags` in resources name them
#   resources       { endpoint: [items] }, each matched to an existing one by `match`
#                   (or created from the endpoint's schema), with `fields` by name
# Secrets already filled in. Nothing undeclared is removed.

set -euo pipefail

state=$(jq -c . "$1")

failed=0
declare -A url key

call() {
  local app=$1 method=$2 path=$3
  shift 3
  curl --fail-with-body --silent --show-error --max-time 60 -X "$method" \
    -H "X-Api-Key: ${key[$app]}" -H "Content-Type: application/json" \
    "${url[$app]}/$path" "$@"
}

fail() {
  echo "$*" >&2
  failed=1
}

wait_ready() {
  local app=$1
  for _ in $(seq 60); do
    call "$app" GET system/status >/dev/null 2>&1 && return 0
    sleep 5
  done
  return 1
}

# Paths where the app's copy differs from ours: names only, as values may be secrets
changed_fields() {
  printf '%s\n%s\n' "$1" "$2" | jq -rs '
    map(if (.fields | type) == "array" then .fields |= (map({(.name): .value}) | add // {}) else . end)
    | .[0] as $cur | .[1] as $new
    | [$cur, $new | paths] | unique
    | map(select(. as $p | ($cur | try getpath($p) catch null) != ($new | try getpath($p) catch null)))
    | . as $all | map(select(. as $p | any($all[]; length > ($p | length) and .[:($p | length)] == $p) | not))
    | map(. as $p | (map(tostring) | join(".")) + (if ($cur | try getpath($p) catch null) == "********" then " (masked)" else "" end))
    | join(", ")
  '
}

# Not `[[ ]]`: it takes the right side as a glob. Stdin: indexers exceed the argument size limit
same_json() {
  printf '%s\n%s\n' "$1" "$2" | jq -se '.[0] == .[1]' >/dev/null
}

sync_config() {
  local app=$1 section cur new
  for section in $(jq -r --arg a "$app" '.[$a].config // {} | keys[]' <<<"$state"); do
    cur=$(call "$app" GET "config/$section") || {
      fail "$app: could not read config/$section"
      continue
    }
    new=$(jq --arg a "$app" --arg s "$section" --argjson state "$state" '. * $state[$a].config[$s]' <<<"$cur")
    same_json "$cur" "$new" && continue
    if call "$app" PUT "config/$section/$(jq -r .id <<<"$cur")" --data-binary "$new" >/dev/null; then
      echo "$app: updated config/$section: $(changed_fields "$cur" "$new")"
    else
      fail "$app: could not update config/$section"
    fi
  done
}

sync_root_folders() {
  local app=$1 existing path
  # Prowlarr has no root folders (404)
  jq -e --arg a "$app" '.[$a].rootFolders // [] | length > 0' <<<"$state" >/dev/null || return 0
  existing=$(call "$app" GET rootfolder) || {
    fail "$app: could not read root folders"
    return
  }
  while IFS= read -r path; do
    [[ -z $path ]] && continue
    jq -e --arg p "$path" 'any(.[]; .path == $p)' <<<"$existing" >/dev/null && continue
    if call "$app" POST rootfolder --data-binary "$(jq -n --arg p "$path" '{path: $p}')" >/dev/null; then
      echo "$app: added root folder $path"
    else
      fail "$app: could not add root folder $path"
    fi
  done < <(jq -r --arg a "$app" '.[$a].rootFolders // [] | .[]' <<<"$state")
}

# Sets tag_ids to { label: id }, after creating the missing tags. Fails if they can't be read
sync_tags() {
  local app=$1 tags label
  tag_ids='{}'
  tags=$(call "$app" GET tag) || {
    fail "$app: could not read tags"
    return 1
  }
  while IFS= read -r label; do
    [[ -z $label ]] && continue
    jq -e --arg l "$label" 'any(.[]; .label == $l)' <<<"$tags" >/dev/null && continue
    if call "$app" POST tag --data-binary "$(jq -n --arg l "$label" '{label: $l}')" >/dev/null; then
      echo "$app: added tag $label"
    else
      fail "$app: could not add tag $label"
    fi
  done < <(jq -r --arg a "$app" '.[$a].tags // [] | .[]' <<<"$state")
  tag_ids=$(call "$app" GET tag | jq -c 'map({(.label): .id}) | add // {}') || {
    fail "$app: could not read tags"
    return 1
  }
}

sync_resources() {
  local app=$1 tag_ids=$2 endpoint list schema want match cur base item changes stamp hash
  local masked_only='^([^,]+ \(masked\)(, |$))+$'
  for endpoint in $(jq -r --arg a "$app" '.[$a].resources // {} | keys[]' <<<"$state"); do
    list=$(call "$app" GET "$endpoint") || {
      fail "$app: could not read $endpoint"
      continue
    }
    schema=""
    while IFS= read -r want; do
      match=$(jq -r '.match' <<<"$want")
      cur=$(jq -c --argjson w "$want" --arg m "$match" 'first(.[] | select(.[$m] == $w[$m])) // empty' <<<"$list")
      if [[ -n $cur ]]; then
        base=$cur
      else
        if [[ -z $schema ]]; then
          schema=$(call "$app" GET "$endpoint/schema") || {
            fail "$app: could not read $endpoint/schema"
            break
          }
        fi
        base=$(jq -c --argjson w "$want" '
          first(.[] | select(.implementation == $w.implementation
            and ($w.definitionName == null or .definitionName == $w.definitionName))) // empty
        ' <<<"$schema")
        if [[ -z $base ]]; then
          fail "$app: no $endpoint schema for $(jq -r '.name' <<<"$want")"
          continue
        fi
      fi
      # Through stdin: an indexer's capabilities exceed the argument size limit
      item=$(jq -c --argjson w "$want" --argjson tags "$tag_ids" '
        . as $base
        | ($base * ($w | del(.match, .fields, .tags)))
        | .fields = [$base.fields[] | . as $f
            | if ($w.fields // {} | has($f.name)) then .value = $w.fields[$f.name] else . end]
        | if $w.tags then .tags = [$w.tags[] | $tags[.] // empty] else . end
      ' <<<"$base")
      if [[ -z $cur ]]; then
        if call "$app" POST "$endpoint?forceSave=true" --data-binary @- <<<"$item" >/dev/null; then
          echo "$app: added $endpoint $(jq -r .name <<<"$item")"
        else
          fail "$app: could not add $endpoint $(jq -r .name <<<"$item")"
        fi
      elif ! same_json "$cur" "$item"; then
        changes=$(changed_fields "$cur" "$item")
        # Masked secrets read back as "********": skip them unless what we send changed since the
        # last write (root-only hash, as it covers secrets)
        stamp="$STATE_DIRECTORY/$app-$endpoint-$(jq -r .id <<<"$cur")"
        hash=$(sha256sum <<<"$item" | cut -d ' ' -f 1)
        if [[ $changes =~ $masked_only && -f $stamp && $(<"$stamp") == "$hash" ]]; then
          continue
        fi
        if call "$app" PUT "$endpoint/$(jq -r .id <<<"$cur")?forceSave=true" --data-binary @- <<<"$item" >/dev/null; then
          echo "$hash" >"$stamp"
          echo "$app: updated $endpoint $(jq -r .name <<<"$item"): $changes"
        else
          fail "$app: could not update $endpoint $(jq -r .name <<<"$item")"
        fi
      fi
    done < <(jq -c --arg a "$app" --arg e "$endpoint" '.[$a].resources[$e][]' <<<"$state")
  done
}

for app in $(jq -r 'keys[]' <<<"$state"); do
  url[$app]=$(jq -r --arg a "$app" '.[$a].url' <<<"$state")
  key[$app]=$(jq -r --arg a "$app" '.[$a].key' <<<"$state")
  if ! wait_ready "$app"; then
    fail "$app: API not reachable"
    continue
  fi
  sync_config "$app"
  sync_root_folders "$app"
  # Without the tags' IDs, resources would lose theirs
  sync_tags "$app" || continue
  sync_resources "$app" "$tag_ids"
done

exit "$failed"
