# ============================================================================
# GITHUB CLI (gh) TOOLKIT - Enhanced with fzf
# Makes GitHub workflows fast and easy from the terminal!
# ============================================================================
#
# Modular architecture — each domain in its own file:
#
#   github-toolkit.d/
#     00-ui.zsh        — output helpers (_gh_rule, _gh_title, _gh_kv, _gh_flags_parse)
#     01-core.zsh      — dependency checks, ghdoctor
#     02-infra.zsh     — admin token, target parsing, error handling
#     03-profiles.zsh  — profiles, escalation, guardrails, audit log
#     04-accounts.zsh  — multi-account (ghlist, ghadd, ghswitch, gh-as)
#     04-identity.zsh  — per-session identity isolation (ghid, GH_CONFIG_DIR)
#     05-repos.zsh     — repos, PRs, issues, branches, workflows, help, aliases
#     06-variables.zsh — ghvar (list/get/set/delete/import)
#     07-secrets.zsh   — ghsecret (list/set/delete)
#     08-teams.zsh     — ghteam (list/show/add-member/remove-member/set-repo/fix)
#     09-setup.zsh     — ghsetup, ghconfig, ghtoken
#     10-properties.zsh— ghprop (custom properties: schema + repo values)
#     11-rulesets.zsh  — ghruleset (list/show/export/apply/delete/enforce/reconcile)
#
# Dependencies: gh (required), jq (required), fzf (optional)
# Run 'ghdoctor' to check dependencies.
# ============================================================================

## Load all toolkit modules in order.
##
## bash is supported for the IDENTITY half only (ghid). The other modules use
## zsh-only syntax — `read "var?prompt"`, glob qualifiers, fzf widgets — and a
## syntax error in any one of them aborts the whole `source`. So under bash we
## load an explicit allow-list of the portable modules instead of globbing.
## `local` is not valid outside a function in bash, so plain vars + unset.
if [ -n "${ZSH_VERSION:-}" ]; then
   _gh_toolkit_dir="${0:a:h}/github-toolkit.d"
else
   _gh_toolkit_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)/github-toolkit.d"
fi

if [ -d "$_gh_toolkit_dir" ]; then
   if [ -n "${ZSH_VERSION:-}" ]; then
      for _gh_mod in "$_gh_toolkit_dir"/*.zsh; do
         [ -f "$_gh_mod" ] && . "$_gh_mod"
      done
   else
      for _gh_mod in 00-ui.zsh 04-identity.zsh; do
         [ -f "$_gh_toolkit_dir/$_gh_mod" ] && . "$_gh_toolkit_dir/$_gh_mod"
      done
   fi
fi
unset _gh_mod _gh_toolkit_dir
