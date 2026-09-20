# ============================================================================
# GitHub CLI Toolkit — Custom Properties (ghprop)
# ============================================================================
## Adopted 2026-09-19 from clauda-workspaces/ghe/buildout/lib/ghprop.sh and
## rewired onto the toolkit's helpers: _gh_admin for org scope, _gh_parse_target
## for the repo default, _gh_require_admin as the guardrail on ORG writes
## (repo-scope writes run as your own identity, like ghvar), and _gh_audit_log
## so every mutation lands in ~/.gh-toolkit-audit.log.
## JSON travels through printf, never echo: zsh's echo rewrites "\n" inside a
## JSON string into a real newline (reviewed 2026-09-19).
## Subcommand names match the GHE library on purpose, so muscle memory carries
## between this shell and the reconcilers that source ghprop.sh directly.
##
## API surface (docs.github.com, "Custom properties"):
##   GET/PATCH        /orgs/{org}/properties/schema
##   GET/PUT/DELETE   /orgs/{org}/properties/schema/{name}
##   GET/PATCH        /repos/{owner}/{repo}/properties/values
##   PATCH            /orgs/{org}/properties/values          (bulk)

## Run one API call. $1=admin|repo (which gh to use), $2=method, $3=path, $4=body
## Prints the JSON body on success. On failure prints the toolkit error and returns 1.
_ghprop_api() {
   local who="$1" method="$2" api_path="$3" body="${4:-}" context="${5:-call GitHub}"
   local result rc errfile
   errfile=$(mktemp)
   ## -- stdout is the JSON; stderr goes to a file so a gh warning on a
   ## -- SUCCESSFUL call cannot pollute what jq parses next.
   if [[ "$who" == "admin" ]]; then
      if [[ -n "$body" ]]; then
         result=$(printf '%s' "$body" | _gh_admin api --method "$method" "$api_path" --input - 2>"$errfile"); rc=$?
      else
         result=$(_gh_admin api --method "$method" "$api_path" 2>"$errfile"); rc=$?
      fi
   else
      if [[ -n "$body" ]]; then
         result=$(printf '%s' "$body" | gh api --method "$method" "$api_path" --input - 2>"$errfile"); rc=$?
      else
         result=$(gh api --method "$method" "$api_path" 2>"$errfile"); rc=$?
      fi
   fi
   if [[ $rc -ne 0 ]]; then
      _gh_handle_error "$result$(cat "$errfile")" "$context"
      rm -f "$errfile"
      return 1
   fi
   rm -f "$errfile"
   printf '%s\n' "$result"
}

## Resolve "owner/repo" from the argument or, when empty, from the git remote.
## Sets _GHPROP_REPO. Uses _gh_parse_target so the rules match ghvar.
_ghprop_repo_target() {
   local target="${1:-}"
   _gh_parse_target "$target" || return 1
   if [[ "$_GH_SCOPE" != "repo" ]]; then
      echo "✗ Need an owner/repo target for this command (got org '$_GH_TARGET_LABEL')"
      return 1
   fi
   _GHPROP_REPO="$_GH_TARGET_LABEL"
}

# --- schema (org level) ---

_ghprop_schema_list() {
   _gh_flags_parse "$@"
   local org="${_GH_F_POS[1]:-}"
   [[ -z "$org" ]] && { echo "Usage: ghprop schema-list <org> [--json]"; return 1; }

   local result
   result=$(_ghprop_api admin GET "/orgs/$org/properties/schema" "" "list property schema for $org") || return 1
   if [[ $_GH_F_JSON -eq 1 ]]; then printf '%s\n' "$result"; return 0; fi

   _gh_title "🏷  Custom property schema: $org"
   printf "  %-22s %-14s %-8s %-12s %s\n" "NAME" "TYPE" "REQ" "DEFAULT" "ALLOWED"
   _gh_rule_light
   printf '%s\n' "$result" | jq -r '.[] | [.property_name, .value_type, (.required|tostring), (.default_value // "-"), ((.allowed_values // []) | join(","))] | @tsv' | \
      while IFS=$'\t' read -r name type req def allowed; do
         printf "  %-22s %-14s %-8s %-12s %s\n" "$name" "$type" "$req" "$def" "${allowed:0:40}"
      done
   _gh_rule
   echo "  $(printf '%s\n' "$result" | jq 'length') properties"
}

_ghprop_schema_get() {
   _gh_flags_parse "$@"
   local org="${_GH_F_POS[1]:-}" name="${_GH_F_POS[2]:-}"
   [[ -z "$org" || -z "$name" ]] && { echo "Usage: ghprop schema-get <org> <name> [--json]"; return 1; }
   local result
   result=$(_ghprop_api admin GET "/orgs/$org/properties/schema/$name" "" "get property $name in $org") || return 1
   if [[ $_GH_F_JSON -eq 1 ]]; then printf '%s\n' "$result"; return 0; fi
   _gh_title "🏷  $org / $name"
   _gh_kv "Type"        "$(printf '%s\n' "$result" | jq -r '.value_type')" 12
   _gh_kv "Required"    "$(printf '%s\n' "$result" | jq -r '.required')" 12
   _gh_kv "Default"     "$(printf '%s\n' "$result" | jq -r '.default_value // "-"')" 12
   _gh_kv "Allowed"     "$(printf '%s\n' "$result" | jq -r '(.allowed_values // []) | join(", ") | if . == "" then "-" else . end')" 12
   _gh_kv "Editable by" "$(printf '%s\n' "$result" | jq -r '.values_editable_by // "-"')" 12
   _gh_kv "Description" "$(printf '%s\n' "$result" | jq -r '.description // "-"')" 12
}

## Define or update one property. Single property per call; the reconciler loops.
_ghprop_schema_set() {
   local org="${1:-}" name="${2:-}"
   if [[ -z "$org" || -z "$name" ]]; then
      echo "Usage: ghprop schema-set <org> <name> [--type string|single_select|multi_select|true_false]"
      echo "                                    [--description TEXT] [--required true|false]"
      echo "                                    [--default VALUE] [--allowed-values V1,V2,V3] [--dry-run]"
      return 1
   fi
   shift 2
   local type="string" description="" required="false" default_value="" allowed_csv="" dry=0
   while [[ $# -gt 0 ]]; do
      case "$1" in
         --type|--description|--required|--default|--allowed-values)
            [[ $# -ge 2 && "$2" != --* ]] || { echo "✗ $1 needs a value"; return 1; } ;;
      esac
      case "$1" in
         --type)           type="$2"; shift 2 ;;
         --description)    description="$2"; shift 2 ;;
         --required)       required="$2"; shift 2 ;;
         --default)        default_value="$2"; shift 2 ;;
         --allowed-values) allowed_csv="$2"; shift 2 ;;
         --dry-run)        dry=1; shift ;;
         *)                echo "✗ Unknown flag: $1"; return 1 ;;
      esac
   done
   case "$type" in string|single_select|multi_select|true_false) ;; *) echo "✗ --type must be string|single_select|multi_select|true_false"; return 1 ;; esac
   case "$required" in true|false) ;; *) echo "✗ --required must be true or false"; return 1 ;; esac

   local prop_json
   prop_json=$(jq -n --arg name "$name" --arg type "$type" --arg desc "$description" --argjson req "$required" \
      '{property_name: $name, value_type: $type, description: $desc, required: $req}')
   ## GitHub quirk: default_value is only accepted when required=true (422 otherwise).
   if [[ -n "$default_value" ]]; then
      if [[ "$required" == "true" ]]; then
         prop_json=$(printf '%s\n' "$prop_json" | jq --arg v "$default_value" '. + {default_value: $v}')
      else
         echo "  (note: --default '$default_value' skipped, GitHub only accepts it with --required true)"
      fi
   fi
   if [[ -n "$allowed_csv" ]]; then
      local values_json
      values_json=$(printf '%s\n' "$allowed_csv" | tr ',' '\n' | jq -R . | jq -s .)
      prop_json=$(printf '%s\n' "$prop_json" | jq --argjson v "$values_json" '. + {allowed_values: $v}')
   fi
   local payload
   payload=$(jq -n --argjson p "$prop_json" '{properties: [$p]}') || { echo "✗ could not build the JSON payload"; return 1; }

   if [[ $dry -eq 1 ]]; then
      echo "🔍 DRY RUN: PATCH /orgs/$org/properties/schema"
      printf '%s\n' "$payload" | jq .
      return 0
   fi
   _gh_require_admin || return 1
   _ghprop_api admin PATCH "/orgs/$org/properties/schema" "$payload" "set property $name in $org" >/dev/null || {
      _gh_audit_log "ghprop schema-set" "$org/$name" "failed"; return 1; }
   _gh_audit_log "ghprop schema-set" "$org/$name type=$type required=$required"
   echo "✓ Property '$name' set in $org ($type, required=$required)"
}

_ghprop_schema_delete() {
   _gh_flags_parse "$@"
   local org="${_GH_F_POS[1]:-}" name="${_GH_F_POS[2]:-}"
   [[ -z "$org" || -z "$name" ]] && { echo "Usage: ghprop schema-delete <org> <name> [--yes]"; return 1; }
   if [[ $_GH_F_YES -ne 1 ]]; then
      echo "⚠  This removes the property '$name' AND its value from every repo in $org."
      read -q "REPLY?   Delete? (y/n) "; echo ""
      [[ "$REPLY" != "y" ]] && { echo "✗ Cancelled"; return 1; }
   fi
   _gh_require_admin || return 1
   _ghprop_api admin DELETE "/orgs/$org/properties/schema/$name" "" "delete property $name in $org" >/dev/null || {
      _gh_audit_log "ghprop schema-delete" "$org/$name" "failed"; return 1; }
   _gh_audit_log "ghprop schema-delete" "$org/$name"
   echo "✓ Property '$name' deleted from $org"
}

# --- repo values ---

_ghprop_repo_list() {
   _gh_flags_parse "$@"
   _ghprop_repo_target "${_GH_F_POS[1]:-}" || return 1
   local result
   result=$(_ghprop_api repo GET "/repos/$_GHPROP_REPO/properties/values" "" "list properties on $_GHPROP_REPO") || return 1
   if [[ $_GH_F_JSON -eq 1 ]]; then printf '%s\n' "$result"; return 0; fi
   _gh_title "🏷  Properties: $_GHPROP_REPO"
   if [[ "$(printf '%s\n' "$result" | jq 'length')" -eq 0 ]]; then
      echo "  (none set)"
      return 0
   fi
   printf '%s\n' "$result" | jq -r '.[] | [.property_name, ((.value // "-") | if type=="array" then join(",") else . end)] | @tsv' | \
      while IFS=$'\t' read -r name value; do
         printf "  %-22s %s\n" "$name" "$value"
      done
}

## repo-set <owner/repo> <name> <value> [--multi] [--dry-run]
## Flags may appear anywhere. A value is never inferred as an array from a
## comma any more (a string with a comma was being sent as a list); pass
## --multi to split on commas for a multi_select property.
_ghprop_repo_set() {
   _gh_flags_parse "$@"
   local target="${_GH_F_POS[1]:-}" name="${_GH_F_POS[2]:-}" value="${_GH_F_POS[3]:-}"
   local multi=0 a
   for a in "$@"; do [[ "$a" == "--multi" ]] && multi=1; done
   ## -- _gh_flags_parse leaves --multi in _GH_F_POS; drop it
   if [[ "$target" == "--multi" || "$name" == "--multi" || "$value" == "--multi" ]]; then
      local -a pos; pos=(); for a in "${_GH_F_POS[@]}"; do [[ "$a" == "--multi" ]] || pos+=("$a"); done
      target="${pos[1]:-}"; name="${pos[2]:-}"; value="${pos[3]:-}"
   fi
   if [[ -z "$target" || -z "$name" || -z "$value" || "$value" == --* ]]; then
      echo "Usage: ghprop repo-set <owner/repo> <name> <value> [--multi] [--dry-run]"
      echo "       --multi: split the value on commas for a multi_select property"
      return 1
   fi
   _ghprop_repo_target "$target" || return 1
   local payload
   if [[ $multi -eq 1 ]]; then
      payload=$(jq -n --arg n "$name" --arg v "$value" '{properties: [{property_name: $n, value: ($v | split(","))}]}')
   else
      payload=$(jq -n --arg n "$name" --arg v "$value" '{properties: [{property_name: $n, value: $v}]}')
   fi
   if [[ $_GH_F_DRY -eq 1 ]]; then
      echo "🔍 DRY RUN: PATCH /repos/$_GHPROP_REPO/properties/values"
      printf '%s\n' "$payload" | jq .
      return 0
   fi
   _ghprop_api repo PATCH "/repos/$_GHPROP_REPO/properties/values" "$payload" "set $name on $_GHPROP_REPO" >/dev/null || {
      _gh_audit_log "ghprop repo-set" "$_GHPROP_REPO $name" "failed"; return 1; }
   _gh_audit_log "ghprop repo-set" "$_GHPROP_REPO $name=$value"
   echo "✓ $_GHPROP_REPO: $name = $value"
}

## One call, many repos. Either --repos r1,r2 with <name> <value>, or --payload FILE
## holding the raw {repository_names:[...], properties:[...]} body the API expects.
_ghprop_bulk_set() {
   local org="${1:-}"; shift 2>/dev/null
   local name="" value="" repos_csv="" payload_file="" dry=0 multi=0
   while [[ $# -gt 0 ]]; do
      case "$1" in
         --repos|--payload) [[ $# -ge 2 && "$2" != --* ]] || { echo "✗ $1 needs a value"; return 1; } ;;
      esac
      case "$1" in
         --repos)   repos_csv="$2"; shift 2 ;;
         --payload) payload_file="$2"; shift 2 ;;
         --dry-run) dry=1; shift ;;
         --multi)   multi=1; shift ;;
         --*)       echo "✗ Unknown flag: $1"; return 1 ;;
         *) if [[ -z "$name" ]]; then name="$1"; elif [[ -z "$value" ]]; then value="$1"; else echo "✗ Unexpected argument: $1"; return 1; fi; shift ;;
      esac
   done
   if [[ -n "$payload_file" && ( -n "$name" || -n "$repos_csv" ) ]]; then
      echo "✗ --payload cannot be combined with <name> <value> or --repos"
      return 1
   fi
   if [[ -z "$org" || ( -z "$payload_file" && ( -z "$name" || -z "$value" || -z "$repos_csv" ) ) ]]; then
      echo "Usage: ghprop bulk-set <org> <name> <value> --repos r1,r2,r3 [--multi] [--dry-run]"
      echo "       ghprop bulk-set <org> --payload FILE.json [--dry-run]"
      return 1
   fi
   local payload
   if [[ -n "$payload_file" ]]; then
      [[ -r "$payload_file" ]] || { echo "✗ Cannot read $payload_file"; return 1; }
      payload=$(jq . -- "$payload_file") || { echo "✗ $payload_file is not valid JSON"; return 1; }
      printf '%s\n' "$payload" | jq -e '(.repository_names | type == "array" and length > 0) and (.properties | type == "array" and length > 0)' >/dev/null 2>&1 \
         || { echo "✗ payload needs non-empty repository_names[] and properties[]"; return 1; }
   elif [[ $multi -eq 1 ]]; then
      payload=$(jq -n --arg n "$name" --arg v "$value" --arg r "$repos_csv" \
         '{repository_names: ($r | split(",")), properties: [{property_name: $n, value: ($v | split(","))}]}')
   else
      payload=$(jq -n --arg n "$name" --arg v "$value" --arg r "$repos_csv" \
         '{repository_names: ($r | split(",")), properties: [{property_name: $n, value: $v}]}')
   fi
   if [[ $dry -eq 1 ]]; then
      echo "🔍 DRY RUN: PATCH /orgs/$org/properties/values"
      printf '%s\n' "$payload" | jq .
      return 0
   fi
   _gh_require_admin || return 1
   local count
   count=$(printf '%s\n' "$payload" | jq '.repository_names | length')
   _ghprop_api admin PATCH "/orgs/$org/properties/values" "$payload" "bulk-set properties in $org" >/dev/null || {
      _gh_audit_log "ghprop bulk-set" "$org repos=$count" "failed"; return 1; }
   _gh_audit_log "ghprop bulk-set" "$org repos=$count ${name:+$name=$value}"
   echo "✓ Properties applied to $count repos in $org"
}

# --- dispatcher ---

ghprop() {
   _gh_check || return 1
   _gh_require_jq || return 1
   local subcmd="${1:-}"
   shift 2>/dev/null
   case "$subcmd" in
      schema-list)   _ghprop_schema_list "$@" ;;
      schema-get)    _ghprop_schema_get "$@" ;;
      schema-set)    _ghprop_schema_set "$@" ;;
      schema-delete) _ghprop_schema_delete "$@" ;;
      repo-list|list) _ghprop_repo_list "$@" ;;
      repo-set|set)  _ghprop_repo_set "$@" ;;
      bulk-set)      _ghprop_bulk_set "$@" ;;
      *)
         echo "🏷  ghprop — GitHub Custom Properties"
         echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
         echo ""
         echo "Usage: ghprop <command> [arguments]"
         echo ""
         echo "Schema (org level, admin token):"
         echo "  schema-list   <org> [--json]                    List property definitions"
         echo "  schema-get    <org> <name> [--json]             Show one definition"
         echo "  schema-set    <org> <name> [flags] [--dry-run]  Define or update a property"
         echo "  schema-delete <org> <name> [--yes]              Remove a definition (and all its values)"
         echo ""
         echo "Values (repo level, your identity):"
         echo "  repo-list     [owner/repo] [--json]             Values on a repo (omit = current git repo)"
         echo "  repo-set      <owner/repo> <name> <value> [--multi] [--dry-run]  Set one value"
         echo "                                                  --multi splits a,b,c for multi_select"
         echo "  bulk-set      <org> <name> <value> --repos a,b  One call, many repos (--multi as above)"
         echo "  bulk-set      <org> --payload FILE.json         Raw API body"
         echo ""
         echo "schema-set flags:"
         echo "  --type string|single_select|multi_select|true_false   (default string)"
         echo "  --description TEXT   --required true|false   --default VALUE   --allowed-values a,b,c"
         echo ""
         echo "Examples:"
         echo "  ghprop schema-set alvaria-bu tier --type single_select --required true --allowed-values critical,high,normal"
         echo "  ghprop repo-set alvaria-bu/scrm-core-actions team scrm"
         echo "  ghprop bulk-set alvaria-bu tier normal --repos repo-a,repo-b --dry-run"
         echo ""
         echo "Org-level writes need admin (ghadmin); repo-set runs as your identity. Every write is logged: ghaudit log"
         return 1
         ;;
   esac
}
