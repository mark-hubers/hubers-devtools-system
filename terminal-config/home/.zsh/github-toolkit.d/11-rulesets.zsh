# ============================================================================
# GitHub CLI Toolkit — Rulesets (ghruleset)
# ============================================================================
## Adopted 2026-09-19. The generic primitives (list/show/export/apply/delete/
## enforce) come from the upsert-by-name logic in
## clauda-workspaces/ghe/buildout/governance/reconcilers/reconcile-rulesets.sh.
## The 4-layer reconcile itself stays in the GHE workspace, because it is bound
## to that workspace's YAML roster; `ghruleset reconcile` just runs it.
##
## Stock `gh ruleset` only does list/view/check. Create, update, delete and the
## enforcement dial all go through `gh api` here.
##
## API surface (docs.github.com, "Rules"):
##   GET/POST            /orgs/{org}/rulesets          /repos/{owner}/{repo}/rulesets
##   GET/PUT/DELETE      /orgs/{org}/rulesets/{id}     /repos/{owner}/{repo}/rulesets/{id}

## Resolve target into _GH_RS_PATH (the rulesets collection URL) and _GH_RS_LABEL.
## Org target uses the admin token; repo target uses your identity (repo admin).
_gh_ruleset_path() {
   _gh_parse_target "${1:-}" || return 1
   if [[ "$_GH_SCOPE" == "org" ]]; then
      _GH_RS_PATH="/orgs/$_GH_TARGET_LABEL/rulesets"
   else
      _GH_RS_PATH="/repos/$_GH_TARGET_LABEL/rulesets"
   fi
   _GH_RS_LABEL="$_GH_TARGET_LABEL"
}

## gh or _gh_admin by scope, with the toolkit error handler. $1=method $2=path [$3=body]
_gh_ruleset_api() {
   local method="$1" api_path="$2" body="${3:-}" context="${4:-call rulesets API}"
   local result rc
   if [[ -n "$body" ]]; then
      result=$(echo "$body" | _gh_scoped api --method "$method" "$api_path" --input - 2>&1); rc=$?
   else
      result=$(_gh_scoped api --method "$method" "$api_path" 2>&1); rc=$?
   fi
   if [[ $rc -ne 0 ]]; then
      _gh_handle_error "$result" "$context"
      return 1
   fi
   echo "$result"
}

## Turn a name-or-id into an id. Sets _GH_RS_ID. Names are matched exactly.
_gh_ruleset_resolve_id() {
   local ref="$1"
   if [[ "$ref" == <-> ]]; then
      _GH_RS_ID="$ref"
      return 0
   fi
   local listing
   listing=$(_gh_ruleset_api GET "$_GH_RS_PATH?per_page=100" "" "list rulesets for $_GH_RS_LABEL") || return 1
   _GH_RS_ID=$(echo "$listing" | jq -r --arg n "$ref" '.[] | select(.name==$n) | .id' | head -1)
   if [[ -z "$_GH_RS_ID" ]]; then
      echo "✗ No ruleset named '$ref' on $_GH_RS_LABEL"
      echo "  See: ghruleset list $_GH_RS_LABEL"
      return 1
   fi
}

## Strip the server-side fields so an exported ruleset can be re-applied as-is.
_gh_ruleset_clean() {
   jq 'del(.id, .node_id, .created_at, .updated_at, ._links, .source, .source_type, .current_user_can_bypass)'
}

_ghruleset_list() {
   _gh_flags_parse "$@"
   _gh_ruleset_path "${_GH_F_POS[1]:-}" || return 1
   local result
   result=$(_gh_ruleset_api GET "$_GH_RS_PATH?per_page=100" "" "list rulesets for $_GH_RS_LABEL") || return 1
   if [[ $_GH_F_JSON -eq 1 ]]; then echo "$result"; return 0; fi
   _gh_title "📏 Rulesets: $_GH_RS_LABEL"
   if [[ "$(echo "$result" | jq 'length')" -eq 0 ]]; then
      echo "  (none)"
      return 0
   fi
   printf "  %-8s %-32s %-8s %-10s %s\n" "ID" "NAME" "TARGET" "ENFORCE" "SOURCE"
   _gh_rule_light
   echo "$result" | jq -r '.[] | [.id, .name, (.target // "-"), .enforcement, (.source_type // "-")] | @tsv' | \
      while IFS=$'\t' read -r id name target enf src; do
         printf "  %-8s %-32s %-8s %-10s %s\n" "$id" "${name:0:32}" "$target" "$enf" "$src"
      done
   _gh_rule
}

_ghruleset_show() {
   _gh_flags_parse "$@"
   local target="${_GH_F_POS[1]:-}" ref="${_GH_F_POS[2]:-}"
   [[ -z "$target" || -z "$ref" ]] && { echo "Usage: ghruleset show <target> <name|id> [--json]"; return 1; }
   _gh_ruleset_path "$target" || return 1
   _gh_ruleset_resolve_id "$ref" || return 1
   local result
   result=$(_gh_ruleset_api GET "$_GH_RS_PATH/$_GH_RS_ID" "" "get ruleset $ref") || return 1
   if [[ $_GH_F_JSON -eq 1 ]]; then echo "$result"; return 0; fi
   _gh_title "📏 $_GH_RS_LABEL / $(echo "$result" | jq -r .name)"
   _gh_kv "ID"          "$(echo "$result" | jq -r .id)" 12
   _gh_kv "Target"      "$(echo "$result" | jq -r '.target // "-"')" 12
   _gh_kv "Enforcement" "$(echo "$result" | jq -r .enforcement)" 12
   _gh_kv "Bypass"      "$(echo "$result" | jq -r '(.bypass_actors // []) | length') actor(s)" 12
   echo ""
   echo "  Rules:"
   echo "$result" | jq -r '(.rules // [])[] | "    • \(.type)\(if .parameters then "  " + (.parameters | tostring | .[0:70]) else "" end)"'
   echo ""
   echo "  Conditions:"
   echo "$result" | jq -r '(.conditions // {}) | to_entries[] | "    \(.key): \(.value | tostring | .[0:80])"'
}

## JSON to stdout, ready for `ghruleset apply`. Redirect it to a file.
_ghruleset_export() {
   local target="${1:-}" ref="${2:-}"
   [[ -z "$target" || -z "$ref" ]] && { echo "Usage: ghruleset export <target> <name|id>  > file.json"; return 1; }
   _gh_ruleset_path "$target" || return 1
   _gh_ruleset_resolve_id "$ref" || return 1
   _gh_ruleset_api GET "$_GH_RS_PATH/$_GH_RS_ID" "" "get ruleset $ref" | _gh_ruleset_clean
}

## Upsert by name: the ruleset's .name in the file decides create vs update.
_ghruleset_apply() {
   _gh_flags_parse "$@"
   local target="${_GH_F_POS[1]:-}" file="${_GH_F_POS[2]:-}"
   [[ -z "$target" || -z "$file" ]] && { echo "Usage: ghruleset apply <target> <file.json> [--dry-run]"; return 1; }
   [[ -r "$file" ]] || { echo "✗ Cannot read $file"; return 1; }
   local payload name
   payload=$(_gh_ruleset_clean < "$file") || { echo "✗ $file is not valid JSON"; return 1; }
   name=$(echo "$payload" | jq -r '.name // empty')
   [[ -z "$name" ]] && { echo "✗ $file has no .name; a ruleset needs one"; return 1; }
   _gh_ruleset_path "$target" || return 1

   local listing existing_id
   listing=$(_gh_ruleset_api GET "$_GH_RS_PATH?per_page=100" "" "list rulesets for $_GH_RS_LABEL") || return 1
   existing_id=$(echo "$listing" | jq -r --arg n "$name" '.[] | select(.name==$n) | .id' | head -1)

   local verb method api_path
   if [[ -n "$existing_id" ]]; then
      verb="UPDATE"; method="PUT"; api_path="$_GH_RS_PATH/$existing_id"
   else
      verb="CREATE"; method="POST"; api_path="$_GH_RS_PATH"
   fi
   if [[ $_GH_F_DRY -eq 1 ]]; then
      echo "🔍 DRY RUN: $verb '$name' on $_GH_RS_LABEL ($method $api_path)"
      echo "$payload" | jq '{name, target, enforcement, rules: (.rules | length), conditions}'
      return 0
   fi
   [[ "$_GH_SCOPE" == "org" ]] && { _gh_require_admin || return 1; }
   _gh_ruleset_api "$method" "$api_path" "$payload" "$verb ruleset $name" >/dev/null || {
      _gh_audit_log "ghruleset apply" "$_GH_RS_LABEL $name" "failed"; return 1; }
   _gh_audit_log "ghruleset apply" "$_GH_RS_LABEL $name ($verb)"
   echo "✓ $verb: '$name' on $_GH_RS_LABEL"
}

_ghruleset_delete() {
   _gh_flags_parse "$@"
   local target="${_GH_F_POS[1]:-}" ref="${_GH_F_POS[2]:-}"
   [[ -z "$target" || -z "$ref" ]] && { echo "Usage: ghruleset delete <target> <name|id> [--yes]"; return 1; }
   _gh_ruleset_path "$target" || return 1
   _gh_ruleset_resolve_id "$ref" || return 1
   if [[ $_GH_F_YES -ne 1 ]]; then
      read -q "REPLY?⚠  Delete ruleset '$ref' (id $_GH_RS_ID) on $_GH_RS_LABEL? (y/n) "; echo ""
      [[ "$REPLY" != "y" ]] && { echo "✗ Cancelled"; return 1; }
   fi
   [[ "$_GH_SCOPE" == "org" ]] && { _gh_require_admin || return 1; }
   _gh_ruleset_api DELETE "$_GH_RS_PATH/$_GH_RS_ID" "" "delete ruleset $ref" >/dev/null || {
      _gh_audit_log "ghruleset delete" "$_GH_RS_LABEL $ref" "failed"; return 1; }
   _gh_audit_log "ghruleset delete" "$_GH_RS_LABEL $ref (id $_GH_RS_ID)"
   echo "✓ Deleted '$ref' from $_GH_RS_LABEL"
}

## The safety dial. evaluate = log only, active = blocks, disabled = off.
_ghruleset_enforce() {
   _gh_flags_parse "$@"
   local target="${_GH_F_POS[1]:-}" ref="${_GH_F_POS[2]:-}" level="${_GH_F_POS[3]:-}"
   case "$level" in active|evaluate|disabled) ;; *)
      echo "Usage: ghruleset enforce <target> <name|id> active|evaluate|disabled [--dry-run]"; return 1 ;;
   esac
   _gh_ruleset_path "$target" || return 1
   _gh_ruleset_resolve_id "$ref" || return 1
   local current payload
   current=$(_gh_ruleset_api GET "$_GH_RS_PATH/$_GH_RS_ID" "" "get ruleset $ref") || return 1
   payload=$(echo "$current" | _gh_ruleset_clean | jq --arg e "$level" '.enforcement = $e')
   local was
   was=$(echo "$current" | jq -r .enforcement)
   if [[ $_GH_F_DRY -eq 1 ]]; then
      echo "🔍 DRY RUN: '$ref' on $_GH_RS_LABEL: $was → $level"
      return 0
   fi
   [[ "$_GH_SCOPE" == "org" ]] && { _gh_require_admin || return 1; }
   _gh_ruleset_api PUT "$_GH_RS_PATH/$_GH_RS_ID" "$payload" "set enforcement on $ref" >/dev/null || {
      _gh_audit_log "ghruleset enforce" "$_GH_RS_LABEL $ref $was→$level" "failed"; return 1; }
   _gh_audit_log "ghruleset enforce" "$_GH_RS_LABEL $ref $was→$level"
   echo "✓ '$ref' on $_GH_RS_LABEL: $was → $level"
}

## Run the GHE 4-layer reconciler (plan is read-only).
_ghruleset_reconcile() {
   local mode="${1:-plan}"
   case "$mode" in plan|apply) ;; *) echo "Usage: ghruleset reconcile plan|apply [--repo NAME]"; return 1 ;; esac
   local script
   script=$(_gh_ghe_script governance/reconcilers/reconcile-rulesets.sh) || return 1
   [[ "$mode" == "apply" ]] && { _gh_require_admin || return 1; _gh_audit_log "ghruleset reconcile" "apply ${*:2}"; }
   bash "$script" "$@"
}

ghruleset() {
   _gh_check || return 1
   _gh_require_jq || return 1
   local subcmd="${1:-}"
   shift 2>/dev/null
   case "$subcmd" in
      list|ls)   _ghruleset_list "$@" ;;
      show|view) _ghruleset_show "$@" ;;
      export)    _ghruleset_export "$@" ;;
      apply)     _ghruleset_apply "$@" ;;
      delete|rm) _ghruleset_delete "$@" ;;
      enforce)   _ghruleset_enforce "$@" ;;
      reconcile) _ghruleset_reconcile "$@" ;;
      *)
         echo "📏 ghruleset — GitHub Rulesets (org or repo)"
         echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
         echo ""
         echo "Usage: ghruleset <command> [arguments]"
         echo ""
         echo "  list    [target] [--json]                       Rulesets on an org or repo"
         echo "  show    <target> <name|id> [--json]             Rules, conditions, enforcement"
         echo "  export  <target> <name|id>  > file.json         Clean JSON, ready to apply elsewhere"
         echo "  apply   <target> <file.json> [--dry-run]        Create or update by .name"
         echo "  delete  <target> <name|id> [--yes]              Remove a ruleset"
         echo "  enforce <target> <name|id> active|evaluate|disabled [--dry-run]"
         echo "  reconcile plan|apply [--repo NAME]              Run the GHE 4-layer reconciler"
         echo ""
         echo "Target: org-name = org scope (admin token), owner/repo = repo, omit = current repo"
         echo ""
         echo "Examples:"
         echo "  ghruleset list alvaria-bu"
         echo "  ghruleset export alvaria-bu/scrm-core-actions scrm-baseline > baseline.json"
         echo "  ghruleset apply alvaria-bu/other-repo baseline.json --dry-run"
         echo "  ghruleset enforce alvaria-bu/other-repo scrm-baseline evaluate"
         echo ""
         echo "Stock gh only lists/views rulesets; this adds the writes. Writes are logged: ghaudit log"
         return 1
         ;;
   esac
}
