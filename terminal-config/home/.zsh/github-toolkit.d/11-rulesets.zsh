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
##
## Reviewed 2026-09-19: listings paginate (--paginate --slurp), repo listings
## ask for includes_parents=false so an inherited org ruleset can never be the
## one a repo-scope PUT/DELETE hits, a name that matches more than one ruleset
## is an error instead of head -1, JSON goes through printf never echo, and
## export propagates the API status instead of jq's.

## Resolve target into _GH_RS_PATH (the rulesets collection URL) and _GH_RS_LABEL.
## Org target uses the admin token; repo target uses your identity (repo admin).
_gh_ruleset_path() {
   _gh_parse_target "${1:-}" || return 1
   if [[ "$_GH_SCOPE" == "org" ]]; then
      _GH_RS_PATH="/orgs/$_GH_TARGET_LABEL/rulesets"
      _GH_RS_LIST_QS="per_page=100"
   else
      _GH_RS_PATH="/repos/$_GH_TARGET_LABEL/rulesets"
      ## -- Never let an inherited org ruleset into a repo-scope name lookup
      _GH_RS_LIST_QS="per_page=100&includes_parents=false"
   fi
   _GH_RS_LABEL="$_GH_TARGET_LABEL"
}

## gh or _gh_admin by scope, with the toolkit error handler. $1=method $2=path [$3=body]
## stdout carries only the JSON; stderr is kept aside for the error handler.
_gh_ruleset_api() {
   local method="$1" api_path="$2" body="${3:-}" context="${4:-call rulesets API}"
   local result rc errfile
   errfile=$(mktemp)
   if [[ -n "$body" ]]; then
      result=$(printf '%s' "$body" | _gh_scoped api --method "$method" "$api_path" --input - 2>"$errfile"); rc=$?
   else
      result=$(_gh_scoped api --method "$method" "$api_path" 2>"$errfile"); rc=$?
   fi
   if [[ $rc -ne 0 ]]; then
      _gh_handle_error "$result$(cat "$errfile")" "$context"
      rm -f "$errfile"
      return 1
   fi
   rm -f "$errfile"
   printf '%s\n' "$result"
}

## Every ruleset on the target, all pages, as one JSON array.
_gh_ruleset_list_all() {
   local result rc errfile
   errfile=$(mktemp)
   result=$(_gh_scoped api --method GET "$_GH_RS_PATH?$_GH_RS_LIST_QS" --paginate --slurp 2>"$errfile"); rc=$?
   if [[ $rc -ne 0 ]]; then
      _gh_handle_error "$result$(cat "$errfile")" "list rulesets for $_GH_RS_LABEL"
      rm -f "$errfile"
      return 1
   fi
   rm -f "$errfile"
   ## -- --slurp gives an array of pages; flatten. A single page without
   ## -- --slurp support is already a flat array, so handle both.
   printf '%s\n' "$result" | jq 'if (type == "array" and length > 0 and (.[0] | type) == "array") then add else . end'
}

## Turn a name-or-id into an id. Sets _GH_RS_ID. Names are matched exactly and
## must be unique; use the numeric id to pick one of several.
_gh_ruleset_resolve_id() {
   local ref="$1"
   if [[ "$ref" == <-> ]]; then
      _GH_RS_ID="$ref"
      return 0
   fi
   local listing ids n
   listing=$(_gh_ruleset_list_all) || return 1
   ids=$(printf '%s\n' "$listing" | jq -r --arg n "$ref" '.[] | select(.name==$n) | .id')
   n=$(printf '%s' "$ids" | grep -c '' 2>/dev/null)
   if [[ -z "$ids" ]]; then
      echo "✗ No ruleset named '$ref' on $_GH_RS_LABEL"
      echo "  See: ghruleset list $_GH_RS_LABEL"
      return 1
   fi
   if [[ "$n" -gt 1 ]]; then
      echo "✗ '$ref' matches $n rulesets on $_GH_RS_LABEL: $(printf '%s' "$ids" | tr '\n' ' ')"
      echo "  Use the numeric id instead"
      return 1
   fi
   _GH_RS_ID="$ids"
}

## Keep only the fields a create/update accepts (allow-list, so a new
## server-side field can never leak into the next PUT).
_gh_ruleset_clean() {
   jq '{name, target, enforcement, bypass_actors, conditions, rules} | with_entries(select(.value != null))'
}

_ghruleset_list() {
   _gh_flags_parse "$@"
   _gh_ruleset_path "${_GH_F_POS[1]:-}" || return 1
   local result
   result=$(_gh_ruleset_list_all) || return 1
   if [[ $_GH_F_JSON -eq 1 ]]; then printf '%s\n' "$result"; return 0; fi
   _gh_title "📏 Rulesets: $_GH_RS_LABEL"
   if [[ "$(printf '%s\n' "$result" | jq 'length')" -eq 0 ]]; then
      echo "  (none)"
      return 0
   fi
   printf "  %-8s %-32s %-8s %-10s %s\n" "ID" "NAME" "TARGET" "ENFORCE" "SOURCE"
   _gh_rule_light
   printf '%s\n' "$result" | jq -r '.[] | [.id, .name, (.target // "-"), .enforcement, (.source_type // "-")] | @tsv' | \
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
   if [[ $_GH_F_JSON -eq 1 ]]; then printf '%s\n' "$result"; return 0; fi
   _gh_title "📏 $_GH_RS_LABEL / $(printf '%s\n' "$result" | jq -r .name)"
   _gh_kv "ID"          "$(printf '%s\n' "$result" | jq -r .id)" 12
   _gh_kv "Target"      "$(printf '%s\n' "$result" | jq -r '.target // "-"')" 12
   _gh_kv "Enforcement" "$(printf '%s\n' "$result" | jq -r .enforcement)" 12
   _gh_kv "Bypass"      "$(printf '%s\n' "$result" | jq -r '(.bypass_actors // []) | length') actor(s)" 12
   echo ""
   echo "  Rules:"
   printf '%s\n' "$result" | jq -r '(.rules // [])[] | "    • \(.type)\(if .parameters then "  " + (.parameters | tostring | .[0:70]) else "" end)"'
   echo ""
   echo "  Conditions:"
   printf '%s\n' "$result" | jq -r '(.conditions // {}) | if type == "object" then to_entries[] | "    \(.key): \(.value | tostring | .[0:80])" else "    \(tostring | .[0:80])" end'
}

## JSON to stdout, ready for `ghruleset apply`. Redirect it to a file.
_ghruleset_export() {
   local target="${1:-}" ref="${2:-}"
   [[ -z "$target" || -z "$ref" ]] && { echo "Usage: ghruleset export <target> <name|id>  > file.json"; return 1; }
   _gh_ruleset_path "$target" || return 1
   _gh_ruleset_resolve_id "$ref" || return 1
   local result
   result=$(_gh_ruleset_api GET "$_GH_RS_PATH/$_GH_RS_ID" "" "get ruleset $ref") || return 1
   printf '%s\n' "$result" | _gh_ruleset_clean
}

## Upsert by name: the ruleset's .name in the file decides create vs update.
_ghruleset_apply() {
   _gh_flags_parse "$@"
   local target="${_GH_F_POS[1]:-}" file="${_GH_F_POS[2]:-}"
   [[ -z "$target" || -z "$file" ]] && { echo "Usage: ghruleset apply <target> <file.json> [--dry-run]"; return 1; }
   [[ -r "$file" ]] || { echo "✗ Cannot read $file"; return 1; }
   local payload name
   jq -e 'type == "object"' "$file" >/dev/null 2>&1 || { echo "✗ $file is not a JSON object"; return 1; }
   payload=$(_gh_ruleset_clean < "$file") || { echo "✗ $file is not valid JSON"; return 1; }
   name=$(printf '%s\n' "$payload" | jq -r '.name // empty')
   [[ -z "$name" ]] && { echo "✗ $file has no .name; a ruleset needs one"; return 1; }
   _gh_ruleset_path "$target" || return 1

   local listing existing_id n
   listing=$(_gh_ruleset_list_all) || return 1
   existing_id=$(printf '%s\n' "$listing" | jq -r --arg n "$name" '.[] | select(.name==$n) | .id')
   n=$(printf '%s' "$existing_id" | grep -c '' 2>/dev/null)
   if [[ "$n" -gt 1 ]]; then
      echo "✗ '$name' already matches $n rulesets on $_GH_RS_LABEL; delete the extras by id first"
      return 1
   fi

   local verb method api_path
   if [[ -n "$existing_id" ]]; then
      verb="UPDATE"; method="PUT"; api_path="$_GH_RS_PATH/$existing_id"
   else
      verb="CREATE"; method="POST"; api_path="$_GH_RS_PATH"
   fi
   if [[ $_GH_F_DRY -eq 1 ]]; then
      echo "🔍 DRY RUN: $verb '$name' on $_GH_RS_LABEL ($method $api_path)"
      printf '%s\n' "$payload" | jq '{name, target, enforcement, rules: ((.rules // []) | length), conditions}'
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
   ## -- GitHub's PUT wants the whole object, so this is a read-modify-write.
   ## -- Re-read right before the PUT keeps the window as small as it can be.
   local current payload
   current=$(_gh_ruleset_api GET "$_GH_RS_PATH/$_GH_RS_ID" "" "get ruleset $ref") || return 1
   payload=$(printf '%s\n' "$current" | _gh_ruleset_clean | jq --arg e "$level" '.enforcement = $e')
   local was
   was=$(printf '%s\n' "$current" | jq -r .enforcement)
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
   if [[ "$mode" == "apply" ]]; then
      _gh_require_admin || return 1
      bash "$script" "$@"
      local rc=$?
      _gh_audit_log "ghruleset reconcile" "apply ${*:2}" "$([[ $rc -eq 0 ]] && echo success || echo "failed rc=$rc")"
      return $rc
   fi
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
         echo "Target: org-name = org scope (admin token), owner/repo = repo, omit = current git repo"
         echo "        (outside a git repo, omit means the active profile's org)"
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
