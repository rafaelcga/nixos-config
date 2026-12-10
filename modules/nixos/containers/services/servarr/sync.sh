# Brings Radarr, Sonarr and Prowlarr in line with the declared state, through their APIs.
# Usage: servarr-sync STATE_JSON [SECRET_NAME=PATH...]
#
# Per app, STATE_JSON holds:
#   url, key        API base URL, and the API key
#   config          { section: values } merged into GET/PUT config/<section>
#   rootFolders     paths created when missing
#   tags            labels created when missing; `tags` in resources name them
#   resources       { endpoint: [items] }, each matched to an existing one by `match`
#                   (or created from the endpoint's schema), with `fields` by name
# A value `{ "_secret": NAME }` is replaced by that secret's content.
# Nothing undeclared is removed.

state_file=$1
shift
secret_args=()
for secret in "$@"; do
  secret_args+=(--rawfile "${secret%%=*}" "${secret#*=}")
done

state=$(
  jq "${secret_args[@]}" '
    walk(if type == "object" and has("_secret") then $ARGS.named[._secret] | rtrimstr("\n") else . end)
  ' "$state_file"
)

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

sync_config() {
  local app=$1 section cur new
  for section in $(jq -r --arg a "$app" '.[$a].config // {} | keys[]' <<<"$state"); do
    cur=$(call "$app" GET "config/$section") || {
      fail "$app: could not read config/$section"
      continue
    }
    new=$(jq --arg a "$app" --arg s "$section" --argjson state "$state" '. * $state[$a].config[$s]' <<<"$cur")
    [[ $(jq -S . <<<"$cur") == $(jq -S . <<<"$new") ]] && continue
    if call "$app" PUT "config/$section/$(jq -r .id <<<"$cur")" --data-binary "$new" >/dev/null; then
      echo "$app: updated config/$section"
    else
      fail "$app: could not update config/$section"
    fi
  done
}

sync_root_folders() {
  local app=$1 existing path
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

# Sets tag_ids to { label: id }, after creating the missing tags
sync_tags() {
  local app=$1 tags label
  tag_ids='{}'
  tags=$(call "$app" GET tag) || {
    fail "$app: could not read tags"
    return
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
  tag_ids=$(call "$app" GET tag | jq -c 'map({(.label): .id}) | add // {}') || fail "$app: could not read tags"
}

sync_resources() {
  local app=$1 tag_ids=$2 endpoint list schema want match cur base item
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
        if call "$app" POST "$endpoint?forceSave=true" --data-binary "$item" >/dev/null; then
          echo "$app: added $endpoint $(jq -r .name <<<"$item")"
        else
          fail "$app: could not add $endpoint $(jq -r .name <<<"$item")"
        fi
      elif [[ $(jq -S . <<<"$cur") != $(jq -S . <<<"$item") ]]; then
        # Masked secrets read back as "********": those items are rewritten on every run
        if call "$app" PUT "$endpoint/$(jq -r .id <<<"$cur")?forceSave=true" --data-binary "$item" >/dev/null; then
          echo "$app: updated $endpoint $(jq -r .name <<<"$item")"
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
  sync_tags "$app"
  sync_resources "$app" "$tag_ids"
done

exit "$failed"
