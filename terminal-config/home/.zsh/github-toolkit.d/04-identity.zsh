# ============================================================================
# GitHub CLI Toolkit — Per-Session Identity Isolation (ghid)
# ============================================================================
# Problem this solves:
#   `gh auth switch` / ghauto / gh-as all rewrite ONE shared file
#   (~/.config/gh/hosts.yml). That state is global — every terminal and every
#   tool sees it. You cannot hold "personal" in one session and "work" in
#   another at the same time; the last switch wins and clobbers the others.
#
# How ghid fixes it:
#   gh reads its auth state from $GH_CONFIG_DIR (default ~/.config/gh). Point
#   each shell at its OWN config dir and the sessions become fully independent
#   — no shared hosts.yml, no clobbering.
#
#   git push over HTTPS uses this identity ONLY when git's credential helper is
#   `gh auth git-credential` (the default after `gh auth setup-git`). SSH
#   remotes, an osxkeychain helper, or a preset GH_TOKEN bypass GH_CONFIG_DIR.
#   `ghid show` reports whether push is actually wired to gh — don't assume.
#
# Two layers:
#   1. Per-terminal:  ghid use <name>      (binds THIS shell only)
#   2. Per-repo:      .gh-id file in repo  (auto-binds via opt-in chpwd hook,
#                     on cd, in a shell that ran `ghid auto on`). Child
#                     processes inherit the binding (GH_CONFIG_DIR is
#                     exported). Scripts and CI do NOT read .gh-id on their
#                     own: run `ghid use NAME` or export GH_CONFIG_DIR there.
#
# Identity homes live under $GH_ID_HOME (default ~/.config/gh-identities),
# one isolated gh config dir per identity.
# ============================================================================

## Root dir holding one isolated gh config per identity
: ${GH_ID_HOME:=$HOME/.config/gh-identities}

# --- Internal helpers -------------------------------------------------------

## Validate an identity name (no path traversal, safe charset only)
## Returns 0 if valid, 1 otherwise.
_gh_id_valid_name() {
   local name="${1:-}"
   [[ -n "$name" ]] || return 1
   ## Reject bare "." / ".." and any path traversal
   [[ "$name" == "." || "$name" == ".." ]] && return 1
   [[ "$name" == *".."* ]] && return 1
   [[ "$name" == /* ]] && return 1
   ## A leading "-" is a flag, not a name: `ghid import --help` once made an
   ## identity called "--help" (2026-12-02).
   [[ "$name" == -* ]] && return 1
   ## Engine/locale-independent charset check: reject if ANY char is outside
   ## [A-Za-z0-9._-]. This also catches newline, glob, and unicode bytes.
   [[ "$name" == *[!A-Za-z0-9._-]* ]] && return 1
   return 0
}

## Echo the config dir path for an identity name
_gh_id_dir() {
   echo "$GH_ID_HOME/$1"
}

## Echo the identity bound to THIS shell (basename of GH_CONFIG_DIR if it
## lives under GH_ID_HOME), or empty if unbound / pointed elsewhere.
_gh_id_current_name() {
   local cfg="${GH_CONFIG_DIR:-}"
   [[ -n "$cfg" ]] || return 0
   case "$cfg" in
      "$GH_ID_HOME"/*) echo "${cfg##*/}" ;;
      *)               return 0 ;;
   esac
}

## Echo the gh account logged into a given config dir (active one preferred,
## else first found). Empty if none / dir not logged in.
_gh_id_account_in_dir() {
   local dir="${1:-}"
   [[ -n "$dir" && -d "$dir" ]] || return 0
   ## 1Password identity: report the login it is pinned to. No op call here,
   ## so listing never pops up Touch ID.
   if _gh_id_is_op "$dir"; then
      _gh_id_read_line "$dir/expect"
      return 0
   fi
   ## Handle both gh wordings ("...account NAME" and older "...as NAME") and any
   ## host (not just github.com), so GitHub Enterprise dirs parse too.
   ## GH_TOKEN/GITHUB_TOKEN outrank the dir in gh, so drop them for this
   ## lookup, or every row reads as whatever token this shell holds.
   ( unset GH_TOKEN GITHUB_TOKEN; GH_CONFIG_DIR="$dir" gh auth status 2>/dev/null ) | awk '
      /Logged in to .* account / { for (i=1;i<=NF;i++) if ($i=="account") { a=$(i+1); gsub(/\(.*/,"",a) } if (first=="") first=a }
      /Logged in to .* as /      { for (i=1;i<=NF;i++) if ($i=="as")      { a=$(i+1); gsub(/\(.*/,"",a) } if (first=="") first=a }
      /Active account: true/     { print a; found=1; exit }
      END { if (!found && first!="") print first }
   '
}

## True only if git push in THIS shell will honor the bound identity, i.e. git's
## credential helper routes through gh. (Finding 1: verify, never assume.)
_gh_id_push_helper_ok() {
   local helpers
   helpers="$(git config --get-all credential.helper 2>/dev/null
              git config --system --get-all credential.helper 2>/dev/null)"
   [[ "$helpers" == *"gh auth git-credential"* ]]
}

# --- Per-shell git push routing (Option C, opt-in) ---------------------------
## Route github.com git credentials through `gh auth git-credential` for THIS
## shell only, using git's GIT_CONFIG_* env vars (NO ~/.gitconfig change, no
## effect on other shells/keychain). gh resolves the identity from
## GH_CONFIG_DIR, so `git push` follows whatever `ghid use` bound.

_gh_id_push_route_apply() {
   ## Never clobber a GIT_CONFIG_* block we don't own.
   if [[ -n "${GIT_CONFIG_COUNT:-}" && "${GH_ID_GIT_CONFIG_OWNED:-}" != "1" ]]; then
      echo "✗ GIT_CONFIG_COUNT is already set by something else — not overriding it." >&2
      echo "  Use 'gh auth setup-git' for global routing instead." >&2
      return 1
   fi
   ## Entry 0 resets the helper (drops keychain for this process); entry 1 adds gh.
   export GIT_CONFIG_COUNT=2
   export GIT_CONFIG_KEY_0='credential.https://github.com.helper'
   export GIT_CONFIG_VALUE_0=''
   export GIT_CONFIG_KEY_1='credential.https://github.com.helper'
   export GIT_CONFIG_VALUE_1='!gh auth git-credential'
   export GH_ID_GIT_CONFIG_OWNED=1
   export GH_ID_PUSH_ROUTE=1
   return 0
}

_gh_id_push_route_clear() {
   ## Only tear down the block if WE set it.
   if [[ "${GH_ID_GIT_CONFIG_OWNED:-}" == "1" ]]; then
      unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 \
            GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1 GH_ID_GIT_CONFIG_OWNED
   fi
   unset GH_ID_PUSH_ROUTE
   return 0
}

## Core bind: point this shell at identity <name>. Creates the dir (700) if new.
## Quiet (no output); returns 1 on invalid name. Used by ghid + autodetect.
## Every identity name, one per line. The one place that walks GH_ID_HOME.
## Portable: a bare glob qualifier (*(N/)) needs zsh's BARE_GLOB_QUAL, which
## is NOT on in every zsh (off in some non-interactive shells) and does not
## exist in bash. The -d test also absorbs the unmatched-glob literal on an
## empty dir.
_gh_id_names() {
   ## zsh NOMATCH would abort the loop on an empty home ("no matches found").
   [ -n "${ZSH_VERSION:-}" ] && setopt localoptions nullglob
   local d nm
   for d in "$GH_ID_HOME"/*; do
      [ -d "$d" ] || continue
      nm="${d##*/}"
      case "$nm" in .*) continue ;; esac   ## staging dirs, even under GLOB_DOTS
      echo "$nm"
   done
   return 0
}

## Create or refresh identity NAME by running a gh login in a PRIVATE staging
## dir, and only on success move the result into place (2026-12-22, from a
## two-model Copilot review). Until it succeeds nothing changes: not this
## shell's binding or token, not an existing identity, not one another shell
## just made. The old code bound first and cleaned up after, and lost all three.
##   _gh_id_seed NAME EXPECT -- <gh auth login ...>
## EXPECT may be empty (browser login: whoever logs in is the account).
## Stdin passes through to the login command (import pipes the token in).
## Returns 1 if the login fails, 2 on an --expect mismatch. Does NOT bind:
## the caller binds, so this is safe in a bash pipeline subshell.
## Note: gh still writes the system keychain, keyed by host + login. That is
## gh's design and the reason `ghid add` (1Password) exists.
_gh_id_seed() {
   [ -n "${ZSH_VERSION:-}" ] && setopt localoptions nullglob
   local name="$1" expect="$2"
   shift 2
   [[ "${1:-}" == "--" ]] && shift
   local dir stage acct f
   dir="$(_gh_id_dir "$name")"
   [[ -d "$GH_ID_HOME" ]] || mkdir -p "$GH_ID_HOME" || return 1
   chmod 700 "$GH_ID_HOME" || return 1
   stage="$(mktemp -d "$GH_ID_HOME/.seed.XXXXXX")" || return 1
   chmod 700 "$stage" || { rm -rf "$stage"; return 1; }
   ## The login sees only the staging dir. GH_TOKEN/GITHUB_TOKEN would make
   ## `gh auth login` refuse, and GH_HOST/enterprise tokens would send it
   ## elsewhere, so the subshell drops them. This shell keeps all of it.
   if ! ( unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
          export GH_CONFIG_DIR="$stage"
          "$@" ); then
      rm -rf "$stage"
      return 1
   fi
   acct="$(_gh_id_account_in_dir "$stage")"
   if [[ -n "$expect" && "$acct" != "$expect" ]]; then
      rm -rf "$stage"
      echo "✗ That token logs in as '${acct:-nobody}', expected '$expect'. Nothing was saved."
      return 2
   fi
   ## Commit. mkdir, never `mv stage dir`: if another shell made the dir in
   ## the meantime, mv would nest the stage INSIDE it. Files move one by one
   ## (a rename on the same filesystem), so a reader never sees half a file.
   mkdir -m 700 "$dir" 2>/dev/null || [[ -d "$dir" ]] || { rm -rf "$stage"; return 1; }
   for f in "$stage"/*; do
      [ -f "$f" ] && { mv -f "$f" "$dir/" || { rm -rf "$stage"; return 1; }; }
   done
   rm -rf "$stage"
   return 0
}

_gh_id_use_quiet() {
   local name="${1:-}"
   _gh_id_valid_name "$name" || return 1
   ## Keep the identity home private so other local users can't enumerate names.
   [[ -d "$GH_ID_HOME" ]] || mkdir -p "$GH_ID_HOME" || return 1
   local dir
   dir="$(_gh_id_dir "$name")"
   mkdir -p "$dir" || return 1
   ## Enforce 700 on EVERY bind, not just creation (a restored/backup dir or a
   ## different umask could otherwise leave hosts.yml world-readable). If it
   ## cannot be enforced, do not bind: the privacy promise would be a lie.
   if ! chmod 700 "$GH_ID_HOME" "$dir" 2>/dev/null; then
      echo "✗ Cannot make $dir private (chmod 700 failed). Not bound." >&2
      return 1
   fi
   ## A GH_TOKEN from a 1Password identity outranks GH_CONFIG_DIR in gh, so it
   ## must go, or the new identity is a lie. Only now, once nothing above can
   ## fail: a failed bind must keep the old token with the old binding.
   _gh_id_token_drop
   export GH_CONFIG_DIR="$dir"
   export GH_ACTIVE_IDENTITY="$name"
   return 0
}

# --- 1Password-backed identities (your own token, keychain untouched) ------
## An identity dir that holds an "op-ref" file is 1Password-backed. Its token
## is read with `op read` when you bind, and exported as GH_TOKEN for THIS
## shell only. It never goes through `gh auth login`, so nothing is written to
## disk or to the macOS keychain.
##
## Why: gh keeps tokens in the keychain keyed by host + login, and every
## identity with the same login shares that one entry. On 2026-12-02 a classic
## token for Mark-Hubers_alvaria, imported the normal way, overwrote the
## `work` login. Some API calls (adding repos to a GitHub App install) refuse
## the gh login and need that classic token, so both must live side by side.
##
## Files in the identity dir (no secrets): op-ref = the op:// reference,
## expect = the GitHub login the token must belong to, op-account = which
## 1Password account holds it (only when there is more than one; an op://
## reference does not name the account, and op picks one on its own).

## True if identity dir $1 is 1Password-backed
_gh_id_is_op() {
   [[ -f "${1:-}/op-ref" ]]
}

## True if identity dir $1 has BOTH ways in: a gh (SSO) login and a 1Password
## token for the same account. `ghid use NAME` takes the login (no Touch ID);
## `ghid use NAME --token` takes the token. Mark, 2026-12-14: test both ways.
_gh_id_has_both() {
   [[ -f "${1:-}/op-ref" && -f "${1:-}/hosts.yml" ]]
}

## Echo the first line of a small file (empty if missing)
_gh_id_read_line() {
   local line=""
   [[ -r "${1:-}" ]] && IFS= read -r line < "$1"
   echo "$line"
}

## Run "$@" with xtrace OFF, then put it back. Every line that touches the
## token goes through here. A bash `trap ... RETURN` is not enough: under
## `set -T` it fires on every nested function return and turns tracing back
## on halfway (Copilot, 2026-12-14, reproduced: 2 trace lines held the token).
_gh_id_untraced() {
   if [ -n "${ZSH_VERSION:-}" ]; then
      setopt localoptions no_xtrace 2>/dev/null
      "$@"
      return $?
   fi
   local _gh_id_was_x=0 _gh_id_rc
   case "$-" in *x*) _gh_id_was_x=1; set +x ;; esac
   "$@"; _gh_id_rc=$?
   [ "$_gh_id_was_x" = 1 ] && set -x
   return $_gh_id_rc
}

## Checksum of the current GH_TOKEN. GH_ID_TOKEN_OWNED holds it, so ghid can
## tell its own token from one something else exported later. A CRC, not a
## secret: it marks which token, it does not protect one. Call untraced.
_gh_id_token_fp() {
   printf '%s' "${GH_TOKEN:-}" | cksum | awk '{print $1}'
}

## Drop a GH_TOKEN that ghid exported. Never touches one set by anything else,
## including one exported over ours after the bind: then only our marker goes.
_gh_id_token_drop() {
   [[ -n "${GH_ID_TOKEN_OWNED:-}" ]] || return 0
   _gh_id_untraced _gh_id_token_drop_impl
   return 0
}
_gh_id_token_drop_impl() {
   if [[ -n "${GH_TOKEN:-}" && "$(_gh_id_token_fp)" == "$GH_ID_TOKEN_OWNED" ]]; then
      unset GH_TOKEN
   fi
   unset GH_ID_TOKEN_OWNED
}

## True if this shell holds the 1Password token ghid exported (not a later one)
_gh_id_token_owned() {
   [[ -n "${GH_ID_TOKEN_OWNED:-}" ]] || return 1
   _gh_id_untraced _gh_id_token_owned_impl
}
_gh_id_token_owned_impl() {
   [[ -n "${GH_TOKEN:-}" && "$(_gh_id_token_fp)" == "$GH_ID_TOKEN_OWNED" ]]
}

## Bind THIS shell to 1Password-backed identity $1. The token is read and its
## owner checked BEFORE anything changes, so a failure leaves the old binding
## exactly as it was. The token travels only in variables and env, never argv.
_gh_id_op_bind() {
   _gh_id_untraced _gh_id_op_bind_impl "$@"
}
_gh_id_op_bind_impl() {
   local name="${1:-}"
   local dir ref expect account tok login errf operr
   dir="$(_gh_id_dir "$name")"
   ref="$(_gh_id_read_line "$dir/op-ref")"
   expect="$(_gh_id_read_line "$dir/expect")"
   account="$(_gh_id_read_line "$dir/op-account")"
   if [[ -z "$ref" || -z "$expect" ]]; then
      echo "✗ Identity '$name' is missing op-ref or expect in $dir" >&2
      return 1
   fi
   if ! command -v op >/dev/null 2>&1; then
      echo "✗ 1Password CLI 'op' not found (brew install 1password-cli)" >&2
      return 1
   fi
   echo "🔑 Reading the token from 1Password${account:+ ($account)}. It may ask for Touch ID." >&2
   ## op's error goes to a file, never to the screen with the token: an error
   ## names the reference and the reason, never the secret.
   errf="$(mktemp "${TMPDIR:-/tmp}/ghid-op.XXXXXX")" || return 1
   if [[ -n "$account" ]]; then
      tok="$(op read "$ref" --account "$account" 2>"$errf" | tr -d '\r\n')"
   else
      tok="$(op read "$ref" 2>"$errf" | tr -d '\r\n')"
   fi
   operr="$(head -c 300 "$errf" 2>/dev/null)"; rm -f "$errf"
   if [[ -z "$tok" ]]; then
      echo "✗ 1Password returned nothing for: $ref${account:+ (account $account)}" >&2
      [[ -n "$operr" ]] && echo "  1Password said: $operr" >&2
      if [[ -z "$account" ]]; then
         echo "  More than one 1Password account? Name the one that holds it:" >&2
         echo "    ghid add $name --op \"$ref\" --op-account <account> --expect $expect" >&2
         echo "  Accounts:  op account list" >&2
      fi
      return 1
   fi
   ## A token for the wrong account still authenticates. Check the owner.
   ## On a refused token gh prints GitHub's error JSON to stdout: never treat that as a login.
   ## Pin github.com and drop GH_HOST / enterprise tokens: with GH_HOST set,
   ## gh asked the enterprise host with ITS token and the check passed for a
   ## token it never looked at (Copilot review, 2026-12-22).
   login="$(unset GITHUB_TOKEN GH_HOST GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
            GH_TOKEN="$tok" gh api --hostname github.com user --jq .login 2>/dev/null)" || login=""
   if [[ -z "$login" ]]; then
      echo "✗ GitHub refused the token from 1Password (bad, expired or revoked). Expected '$expect'" >&2
      echo "  Is that field a GitHub token (ghp_... or github_pat_...)? A password does not work." >&2
      return 1
   fi
   if [[ "$login" != "$expect" ]]; then
      echo "✗ The 1Password token logs in as '${login:-nobody (expired or revoked?)}', expected '$expect'" >&2
      return 1
   fi
   _gh_id_use_quiet "$name" || return 1
   export GH_TOKEN="$tok"
   export GH_ID_TOKEN_OWNED="$(_gh_id_token_fp)"
   return 0
}

## Walk up from PWD looking for a .gh-id file; echo its trimmed contents.
_gh_id_find_marker() {
   local dir="$PWD"
   while [[ -n "$dir" ]]; do
      if [[ -f "$dir/.gh-id" ]]; then
         ## First non-empty, non-comment line
         local line
         while IFS= read -r line || [[ -n "$line" ]]; do
            ## Trim leading/trailing whitespace (no extendedglob needed)
            line="${line#"${line%%[![:space:]]*}"}"
            line="${line%"${line##*[![:space:]]}"}"
            [[ -z "$line" || "$line" == \#* ]] && continue
            echo "$line"
            return 0
         done < "$dir/.gh-id"
         return 0
      fi
      [[ "$dir" == "/" ]] && break
      dir="${dir%/*}"
      [ -n "$dir" ] || dir="/"
   done
   return 0
}

## chpwd hook: bind identity from nearest .gh-id (opt-in via `ghid auto on`).
## SECURITY: .gh-id lives inside repos (possibly cloned/untrusted). Auto-bind
## only ever selects an identity you ALREADY created — it never materializes a
## new identity dir from a repo-supplied name. Unknown names just warn.
_gh_id_chpwd_hook() {
   local marker
   marker="$(_gh_id_find_marker)"
   [[ -z "$marker" ]] && return 0
   ## Only rebind if it differs from the current binding (avoid churn)
   [[ "$marker" == "$(_gh_id_current_name)" ]] && return 0
   if ! _gh_id_valid_name "$marker"; then
      ## %q: a cloned repo's .gh-id could carry terminal escape bytes.
      printf '⚠ ghid: .gh-id names an invalid identity %q, ignored\n' "$marker"
      return 0
   fi
   if [[ ! -d "$(_gh_id_dir "$marker")" ]]; then
      echo "⚠ ghid: .gh-id wants identity '$marker', which doesn't exist."
      echo "  Create it first:  ghid import $marker [account]   (or: ghid login $marker)"
      return 0
   fi
   ## A cd must never pop up a 1Password / Touch ID prompt. Ask instead.
   ## An identity with both ways binds its login quietly, like any login.
   if _gh_id_is_op "$(_gh_id_dir "$marker")" && ! _gh_id_has_both "$(_gh_id_dir "$marker")"; then
      echo "🔐 ghid: .gh-id wants '$marker' (a 1Password identity). Bind it with: ghid use $marker"
      return 0
   fi
   if _gh_id_use_quiet "$marker"; then
      echo "🔐 ghid: bound to '$marker' (from .gh-id)"
   fi
}

## Prompt/script helper: short identity tag, e.g. [id:personal]. Empty if none.
_gh_id_prompt_info() {
   local name
   name="$(_gh_id_current_name)"
   [[ -n "$name" ]] && echo "[id:$name]"
   ## Always succeed — this feeds prompts; must not pollute $?
   return 0
}

# --- ghid command -----------------------------------------------------------

ghid() {
   local subcmd="${1:-show}"
   ## A bare `shift` with no args fails, and killed a `set -e` caller.
   if [[ $# -gt 0 ]]; then shift; fi

   case "$subcmd" in
      use)
         local name="" way=""
         while [[ $# -gt 0 ]]; do
            case "$1" in
               --token) way=token; shift ;;
               --sso)   way=sso;   shift ;;
               -*)      echo "✗ Unknown option: $1 (use --token or --sso)"; return 1 ;;
               *)       [[ -z "$name" ]] && name="$1"; shift ;;
            esac
         done
         if [[ -z "$name" ]]; then
            echo "Usage: ghid use <name> [--token | --sso]"
            echo "  Binds THIS shell to an isolated gh identity."
            echo "  An identity with both ways in: no option or --sso = its gh (SSO) login,"
            echo "  --token = its token from 1Password (Touch ID)."
            return 1
         fi
         if ! _gh_id_valid_name "$name"; then
            echo "✗ Invalid identity name: '$name'"
            echo "  Allowed: letters, digits, dot, underscore, hyphen (no '..')"
            return 1
         fi
         local udir; udir="$(_gh_id_dir "$name")"
         ## `use` binds; it never creates. Before 2026-12-22 a typo (or a check
         ## run on a Mac with no logins) left an empty identity dir behind.
         ## Only login / import / add create one.
         if [[ ! -d "$udir" ]]; then
            echo "✗ No identity named '$name'. This shell is unchanged (${GH_ACTIVE_IDENTITY:-global gh})."
            local have; have="$(_gh_id_names | tr '\n' ' ')"
            echo "  Have: ${have:-(none yet)}"
            echo "  Create: ghid login $name | ghid import $name [account] | ghid add $name --op \"op://…\" --expect <gh-login>"
            return 1
         fi
         if [[ "$way" == token ]] && ! _gh_id_is_op "$udir"; then
            echo "✗ '$name' has no 1Password token. Add one: ghid add $name --op \"op://…\" --expect <gh-login>"
            echo "  This shell is unchanged (${GH_ACTIVE_IDENTITY:-global gh})."
            return 1
         fi
         if [[ "$way" == sso && ! -f "$udir/hosts.yml" ]]; then
            echo "✗ '$name' has no gh (SSO) login. Log in: ghid login $name"
            echo "  This shell is unchanged (${GH_ACTIVE_IDENTITY:-global gh})."
            return 1
         fi
         ## The token is used when asked for, or when it is the only way in.
         if [[ "$way" == token ]] || { [[ -z "$way" ]] && _gh_id_is_op "$udir" && ! _gh_id_has_both "$udir"; }; then
            if ! _gh_id_op_bind "$name"; then
               echo "✗ Not bound. This shell is unchanged (${GH_ACTIVE_IDENTITY:-global gh})."
               return 1
            fi
            echo "✓ This shell → identity '$name' (github.com: $(_gh_id_account_in_dir "$GH_CONFIG_DIR"), token from 1Password, this shell only)"
            [[ "${GH_ID_PUSH_ROUTE:-}" == "1" ]] && echo "  git push → '$name' (routing on)"
            return 0
         fi
         _gh_id_use_quiet "$name" || { echo "✗ Could not bind identity '$name'"; return 1; }
         local acct
         acct="$(_gh_id_account_in_dir "$GH_CONFIG_DIR")"
         if [[ -n "$acct" ]] && _gh_id_has_both "$udir"; then
            echo "✓ This shell → identity '$name' (github.com: $acct, SSO login)"
            echo "  Its token from 1Password instead: ghid use $name --token"
         elif [[ -n "$acct" ]]; then
            echo "✓ This shell → identity '$name' (github.com: $acct)"
         else
            echo "✓ This shell → identity '$name' (not logged in yet)"
            echo "  Log in:  ghid login $name      (browser)"
            echo "  Or seed: ghid import $name [account]   (reuse a global gh token)"
            echo "  Or PAT:  ghid import $name --token-file FILE --expect <gh-login>"
         fi
         ## If push routing is on, it follows the new identity automatically
         ## (the git env is identity-independent — gh reads GH_CONFIG_DIR).
         if [[ "${GH_ID_PUSH_ROUTE:-}" == "1" ]]; then
            echo "  git push → '$name' (routing on)"
         fi
         return 0   ## explicit: never leak a falsy rc from the last test (breaks && chains)
         ;;

      push)
         case "${1:-status}" in
            on)
               if [[ -z "$(_gh_id_current_name)" ]]; then
                  echo "✗ Bind an identity first:  ghid use <name>"
                  return 1
               fi
               _gh_id_push_route_apply || return 1
               echo "✓ git push routing ON — github.com push in THIS shell now follows"
               echo "  the bound identity ('$(_gh_id_current_name)'). No global config changed."
               echo "  Turn off: ghid push off   |   also cleared by: ghid clear"
               ;;
            off)
               _gh_id_push_route_clear
               echo "✓ git push routing OFF — push uses your default git credential helper again"
               ;;
            status|"")
               if [[ "${GH_ID_PUSH_ROUTE:-}" == "1" ]]; then
                  echo "git push routing: ON  (identity=${GH_ACTIVE_IDENTITY:-none}, via gh credential helper)"
               else
                  local h
                  h="$(git config --get-all credential.helper 2>/dev/null | tr '\n' ' ')"
                  echo "git push routing: OFF (default helper: ${h:-none})"
               fi
               ;;
            *)
               echo "Usage: ghid push on|off|status"
               echo "  on     route github.com git push through the bound identity (this shell only)"
               echo "  off    revert to your default git credential helper"
               echo "  status show current routing state"
               ;;
         esac
         ;;

      login)
         local name="" scopes=""
         while [[ $# -gt 0 ]]; do
            case "$1" in
               ## A flag with no value made `shift 2` fail and this loop spin forever
               --scopes|-s) [[ $# -ge 2 ]] || { echo "✗ $1 needs a value"; return 1; }
                            scopes="$2"; shift 2 ;;
               *)           [[ -z "$name" ]] && name="$1"; shift ;;
            esac
         done
         if [[ -z "$name" ]]; then
            echo "Usage: ghid login <name> [--scopes <scope,scope>]"
            echo "  e.g. ghid login personal --scopes workflow   (to push .github/workflows files)"
            return 1
         fi
         _gh_id_valid_name "$name" || { echo "✗ Invalid identity name: '$name'"; return 1; }
         if _gh_id_is_op "$(_gh_id_dir "$name")"; then
            echo "✗ '$name' is a 1Password identity. A gh login here would write the shared keychain."
            echo "  Use another name, or bind it with: ghid use $name"
            return 1
         fi
         echo "🌐 Logging into identity '$name' (browser). This shell stays as it is until it works."
         local -a extra=()
         [[ -n "$scopes" ]] && extra=(--scopes "$scopes")
         ## Staged: a cancelled or failed login leaves this shell, its token,
         ## and any existing '$name' exactly as they were.
         if ! _gh_id_seed "$name" "" -- \
               gh auth login --hostname github.com --git-protocol https --web "${extra[@]}"; then
            echo "✗ Login for '$name' did not finish. '$name' and this shell are unchanged."
            return 1
         fi
         _gh_id_use_quiet "$name" || return 1
         echo "✓ This shell → identity '$name' (github.com: $(_gh_id_account_in_dir "$GH_CONFIG_DIR"))"
         ;;

      import)
         ## The whole import handles a token, so it runs untraced end to end.
         ## The internal label below is the real body; not for direct use.
         ## The flag is a dynamic-scope local: only this path can reach the label.
         local _gh_id_via_import=1
         _gh_id_untraced ghid __import_untraced "$@"
         return $?
         ;;

      __import_untraced)
         if [[ "${_gh_id_via_import:-}" != 1 ]]; then
            echo "✗ Internal. Use: ghid import <name> ...   (it turns tracing off first)"
            return 1
         fi
         local name="${1:-}"
         [[ $# -gt 0 ]] && shift
         local account="" tokfile="" expect="" use_stdin=0
         while [[ $# -gt 0 ]]; do
            case "$1" in
               ## A flag with no value made `shift 2` fail and this loop spin forever
               --token-file|--expect)
                             [[ $# -ge 2 ]] || { echo "✗ $1 needs a value"; return 1; }
                             if [[ "$1" == --expect ]]; then expect="$2"; else tokfile="$2"; fi
                             shift 2 ;;
               --stdin)      use_stdin=1; shift ;;
               --*)          echo "✗ Unknown flag: $1"; return 1 ;;
               *)            account="$1"; shift ;;
            esac
         done
         if [[ -z "$name" ]]; then
            echo "Usage: ghid import <name> [global-account]"
            echo "       ghid import <name> --token-file FILE --expect <gh-login>"
            echo "       ghid import <name> --stdin --expect <gh-login>"
            echo ""
            echo "  Seeds an isolated identity with NO browser window."
            echo "  Default source: a token already in your global gh ('ghlist' lists them)."
            echo "  --token-file / --stdin: a PAT you hold for an account that is NOT in"
            echo "  global gh — a service account, for example."
            echo "  --expect is REQUIRED with a PAT: a token for the wrong account still"
            echo "  authenticates, so without the check every later command silently runs"
            echo "  as someone else."
            return 1
         fi
         _gh_id_valid_name "$name" || { echo "✗ Invalid identity name: '$name'"; return 1; }
         if _gh_id_is_op "$(_gh_id_dir "$name")"; then
            echo "✗ '$name' is a 1Password identity. Importing would write the shared keychain."
            echo "  Use another name, or bind it with: ghid use $name"
            return 1
         fi
         if [[ -n "$tokfile" && $use_stdin -eq 1 ]]; then
            echo "✗ Use --token-file OR --stdin, not both"
            return 1
         fi
         ## xtrace is already off here: `import)` above runs this through
         ## _gh_id_untraced. The old bash RETURN-trap guard leaked the token under
         ## `set -T` (2 trace lines, measured 2026-12-14), so it is gone.
         local tok=""
         if [[ -n "$tokfile" || $use_stdin -eq 1 ]]; then
            if [[ -z "$expect" ]]; then
               echo "✗ --expect <gh-login> is required with --token-file / --stdin"
               return 1
            fi
            if [[ -n "$tokfile" ]]; then
               [[ -r "$tokfile" ]] || { echo "✗ Cannot read token file: $tokfile"; return 1; }
               tok="$(tr -d '\r\n' < "$tokfile")"
            else
               if [[ -t 0 ]]; then
                  echo "✗ --stdin given but stdin is a terminal. Pipe the token in."
                  echo "  Never pass a token as an argument — argv reaches history and ps."
                  return 1
               fi
               tok="$(tr -d '\r\n')"
            fi
            [[ -n "$tok" ]] || { echo "✗ Empty token"; return 1; }
         else
            ## Read the token from the GLOBAL gh config — NOT whatever this shell is
            ## currently bound to (a bound shell would otherwise copy ITS token into
            ## the new identity = cross-identity bleed). Subshell unsets the binding.
            ## GH_TOKEN/GITHUB_TOKEN too: `gh auth token` returns them over the
            ## global login, so a bound 1Password token would be copied into the
            ## keychain, the very overwrite `ghid add` exists to avoid (Copilot,
            ## 2026-12-14, reproduced).
            if [[ -n "$account" ]]; then
               tok="$(unset GH_CONFIG_DIR GH_TOKEN GITHUB_TOKEN; gh auth token --user "$account" 2>/dev/null)"
               if [[ -z "$tok" ]]; then
                  echo "✗ No token for global account '$account'. Try: ghlist"
                  return 1
               fi
            else
               tok="$(unset GH_CONFIG_DIR GH_TOKEN GITHUB_TOKEN; gh auth token 2>/dev/null)"
               if [[ -z "$tok" ]]; then
                  echo "✗ No active global gh token to import. Log in globally first, or use: ghid login $name"
                  return 1
               fi
            fi
         fi
         ## Staged (see _gh_id_seed): a failed or wrong-account seed changes
         ## nothing. Not this shell's binding or 1Password token, not an existing
         ## '$name' (a re-import used to keep the replaced login), and not a
         ## '$name' another shell made meanwhile (it used to be rm -rf'd).
         ## printf is a builtin, so the token is never on argv.
         local seed_rc=0
         printf '%s\n' "$tok" | _gh_id_seed "$name" "$expect" -- \
            gh auth login --hostname github.com --git-protocol https --with-token 2>/dev/null || seed_rc=$?
         tok=""
         if (( seed_rc != 0 )); then
            (( seed_rc == 1 )) && echo "✗ Failed to seed identity '$name' from that token."
            echo "  '$name' and this shell are unchanged (${GH_ACTIVE_IDENTITY:-global gh})."
            return 1
         fi
         _gh_id_use_quiet "$name" || return 1
         echo "✓ Identity '$name' seeded (github.com: $(_gh_id_account_in_dir "$GH_CONFIG_DIR")). This shell is now bound to it."
         ;;

      add)
         ## 1Password-backed identity: your own token, kept only in 1Password.
         local name="${1:-}"
         [[ $# -gt 0 ]] && shift
         local ref="" expect="" account=""
         while [[ $# -gt 0 ]]; do
            case "$1" in
               --op|--expect|--op-account)
                  [[ $# -ge 2 ]] || { echo "✗ $1 needs a value"; return 1; }
                  case "$1" in
                     --op)         ref="$2" ;;
                     --expect)     expect="$2" ;;
                     --op-account) account="$2" ;;
                  esac
                  shift 2 ;;
               *) echo "✗ Unknown argument: $1"; return 1 ;;
            esac
         done
         if [[ -z "$name" || -z "$ref" || -z "$expect" ]]; then
            echo "Usage: ghid add <name> --op \"op://<vault>/<item>/<field>\" [--op-account <account>] --expect <gh-login>"
            echo ""
            echo "  An identity whose token lives ONLY in 1Password. 'ghid use <name>'"
            echo "  reads it with 'op read' and sets GH_TOKEN for that shell only."
            echo "  Nothing goes to disk or the keychain, so it sits safely beside a"
            echo "  normal login for the same account (e.g. your 'work' login)."
            echo "  For API calls that refuse the gh login and need your own token."
            echo "  --expect is required: a token for the wrong account still logs in."
            echo "  --op-account names the 1Password account when you have more than one"
            echo "  (op account list). An op:// reference does not say which account."
            echo ""
            echo "  e.g. ghid add work-pat --op \"op://<vault>/<item>/credential\" --op-account my.1password.com --expect Mark-Hubers_alvaria"
            return 1
         fi
         _gh_id_valid_name "$name" || { echo "✗ Invalid identity name: '$name'"; return 1; }
         if [[ "$ref" != op://* || "$ref" == *$'\n'* ]]; then
            echo "✗ --op must be a 1Password reference starting with op://"
            return 1
         fi
         if [[ "$account" == *$'\n'* || "$account" == -* ]]; then
            echo "✗ --op-account must be one 1Password account, e.g. my.1password.com"
            return 1
         fi
         local dir existed=0 old_ref="" old_expect="" old_account=""
         dir="$(_gh_id_dir "$name")"
         if [[ -d "$dir" ]]; then
            if _gh_id_is_op "$dir"; then
               existed=1
               old_ref="$(_gh_id_read_line "$dir/op-ref")"
               old_expect="$(_gh_id_read_line "$dir/expect")"
               old_account="$(_gh_id_read_line "$dir/op-account")"
            elif [[ -f "$dir/hosts.yml" ]]; then
               ## A gh (SSO) login is already here. The token becomes its second way in,
               ## but only for the SAME account: one name, one account, two ways.
               local have; have="$(_gh_id_account_in_dir "$dir")"
               if [[ "$have" != "$expect" ]]; then
                  echo "✗ '$name' is logged in as '${have:-unknown}', not '$expect'. A token is added only for the same account."
                  return 1
               fi
               existed=1   ## keep the login; on failure only the token files go
            else
               existed=1   ## empty dir from a bare 'ghid use': fine to fill
            fi
         fi
         mkdir -p "$GH_ID_HOME" "$dir" || return 1
         if ! chmod 700 "$GH_ID_HOME" "$dir" 2>/dev/null; then
            echo "✗ Cannot make $dir private (chmod 700 failed). Nothing added."
            (( existed )) || rmdir "$dir" 2>/dev/null
            return 1
         fi
         ## A failed write must take the same rollback as a failed bind: on an
         ## update, a half-written pair (new op-ref, old expect) would make the
         ## next `ghid use` bind the new item unchecked (Grok, 2026-12-14,
         ## reproduced with a locked expect file).
         local wrote=1
         ## op-account is written or removed with the other two, so an update
         ## without --op-account does not keep reading from the old account.
         ( umask 077
           printf '%s\n' "$ref"    > "$dir/op-ref" &&
           printf '%s\n' "$expect" > "$dir/expect" &&
           if [[ -n "$account" ]]; then printf '%s\n' "$account" > "$dir/op-account"
           else rm -f "$dir/op-account"; fi ) 2>/dev/null || wrote=0
         if [[ "$wrote" != 1 ]] || ! _gh_id_op_bind "$name"; then
            [[ "$wrote" != 1 ]] && echo "✗ Could not write the identity files in $dir"
            if [[ -n "$old_ref" ]]; then
               ( umask 077
                 printf '%s\n' "$old_ref"    > "$dir/op-ref"
                 printf '%s\n' "$old_expect" > "$dir/expect"
                 if [[ -n "$old_account" ]]; then printf '%s\n' "$old_account" > "$dir/op-account"
                 else rm -f "$dir/op-account"; fi )
            elif (( existed )); then
               rm -f "$dir/op-ref" "$dir/expect" "$dir/op-account"
            else
               rm -rf "$dir"
            fi
            echo "✗ Identity '$name' NOT added. This shell is unchanged."
            return 1
         fi
         echo "✓ Identity '$name' added (github.com: $expect, token from 1Password). This shell is now bound to it."
         if _gh_id_has_both "$dir"; then
            echo "  Two ways in now: ghid use $name (SSO login)  or  ghid use $name --token"
         else
            echo "  No token was written to disk or the keychain. Other shells: ghid use $name"
         fi
         ;;

      show|"")
         local name acct
         name="$(_gh_id_current_name)"
         local cfg="${GH_CONFIG_DIR:-}"
         _gh_title "🔐 GitHub Identity (this shell)"
         if [[ -z "$cfg" ]]; then
            _gh_kv "Binding" "(none — using global ~/.config/gh)"
         elif [[ -z "$name" ]]; then
            _gh_kv "Binding" "external dir (not a ghid identity)"
            _gh_kv "Config dir" "$cfg"
         else
            acct="$(_gh_id_account_in_dir "$cfg")"
            _gh_kv "Identity" "$name"
            _gh_kv "Config dir" "$cfg"
            _gh_kv "Account" "${acct:-(not logged in)}"
            if _gh_id_is_op "$cfg"; then
               if _gh_id_token_owned; then
                  _gh_kv "Token" "1Password → GH_TOKEN (this shell only)"
               elif _gh_id_has_both "$cfg"; then
                  _gh_kv "Using" "SSO login (token instead: ghid use $name --token)"
               else
                  _gh_kv "Token" "⚠ not loaded in this shell. Run: ghid use $name"
               fi
            fi
            if [[ "${GH_ID_PUSH_ROUTE:-}" == "1" ]]; then
               _gh_kv "git push" "→ this identity (ghid push routing ON, this shell)"
            elif _gh_id_push_helper_ok; then
               _gh_kv "git push" "honors this identity (global gh credential helper)"
            else
               _gh_kv "git push" "⚠ default helper — run: ghid push on  (or: gh auth setup-git)"
            fi
         fi
         ## gh uses GH_TOKEN, then GITHUB_TOKEN, before any config dir. One that
         ## ghid did not set means gh is NOT running as the identity shown above.
         if [[ -n "${GH_TOKEN:-}" ]] && ! _gh_id_token_owned; then
            _gh_kv "⚠ Override" "GH_TOKEN is set (not by ghid). gh uses it, not this identity"
         elif [[ -z "${GH_TOKEN:-}" && -n "${GITHUB_TOKEN:-}" ]]; then
            _gh_kv "⚠ Override" "GITHUB_TOKEN is set. gh uses it, not this identity"
         fi
         _gh_rule
         ;;

      list)
         _gh_title "🔐 GitHub Identities"
         if [[ ! -d "$GH_ID_HOME" ]] || [[ -z "$(ls -A "$GH_ID_HOME" 2>/dev/null)" ]]; then
            echo "  (none yet)"
            echo ""
            echo "  Create one:  ghid login <name>   or   ghid import <name> [account]"
            echo "               ghid import <name> --token-file FILE --expect <gh-login>"
            _gh_rule
            return 0
         fi
         local current
         current="$(_gh_id_current_name)"
         printf "  %-18s %-26s %s\n" "IDENTITY" "ACCOUNT" "ACTIVE"
         _gh_rule_light
         local d nm acct mark
         while IFS= read -r nm; do
            d="$(_gh_id_dir "$nm")"
            acct="$(_gh_id_account_in_dir "$d")"
            if _gh_id_has_both "$d"; then acct="$acct [SSO+token]"
            elif _gh_id_is_op "$d"; then acct="$acct [1Password]"; fi
            mark=""
            [[ "$nm" == "$current" ]] && mark="←  this shell"
            printf "  %-18s %-26s %s\n" "$nm" "${acct:-(not logged in)}" "$mark"
         done < <(_gh_id_names)
         _gh_rule
         echo "  Bind this shell:  ghid use <identity>"
         ;;

      clear)
         _gh_id_token_drop   ## a 1Password GH_TOKEN would outlive the binding
         unset GH_CONFIG_DIR
         unset GH_ACTIVE_IDENTITY
         _gh_id_push_route_clear   ## also drop push routing (no identity to route to)
         echo "✓ Identity binding cleared — this shell uses global ~/.config/gh"
         ;;

      which)
         ## Machine-readable: just the identity name (empty if unbound)
         _gh_id_current_name
         ;;

      auto)
         ## chpwd hooks are a zsh feature. bash has no cd hook worth the name.
         if [ -z "${ZSH_VERSION:-}" ]; then
            echo "⚠ 'ghid auto' needs zsh — bash has no chpwd hook."
            echo "  Per-repo binding still works explicitly:"
            echo "    ghid use \"\$(grep -v '^#' .gh-id | head -1)\""
            return 1
         fi
         autoload -Uz add-zsh-hook 2>/dev/null
         case "$1" in
            on)
               add-zsh-hook chpwd _gh_id_chpwd_hook
               echo "✓ Auto-bind ON — .gh-id files now bind identity on cd"
               ## Bind immediately for the current directory
               _gh_id_chpwd_hook
               ;;
            off)
               add-zsh-hook -d chpwd _gh_id_chpwd_hook
               echo "✓ Auto-bind OFF"
               ;;
            *)
               echo "Usage: ghid auto on|off"
               echo "  Reads .gh-id in the repo root and binds that identity on cd."
               ;;
         esac
         ;;

      help)
         _gh_id_help
         ;;

      *)
         _gh_id_help
         return 1
         ;;
   esac
}

_gh_id_help() {
   _gh_title "🔐 ghid — per-session GitHub identity isolation"
   echo ""
   echo "Hold different GitHub logins in different shells AT THE SAME TIME."
   echo "Each identity is an isolated gh config dir (own hosts.yml), so sessions"
   echo "never clobber each other the way 'gh auth switch' does."
   echo ""
   echo "Commands:"
   echo "  ghid use <name>        Bind THIS shell to identity <name>"
   echo "  ghid login <name> [--scopes s]  Bind + browser-login (e.g. --scopes workflow)"
   echo "  ghid import <name> [a] Seed identity from a global gh token (no browser)"
   echo "  ghid import <name> --token-file F --expect <login>   Seed from a PAT"
   echo "                         (service accounts; --expect is required, it asserts"
   echo "                          the token really belongs to that account)"
   echo "  ghid add <name> --op \"op://...\" --expect <login>   Your own token, kept"
   echo "                         ONLY in 1Password; 'ghid use' loads it for that"
   echo "                         shell. Safe beside 'work' (no keychain write)"
   echo "  ghid show              Show this shell's identity (default)"
   echo "  ghid list              List all identities + their accounts"
   echo "  ghid clear             Unbind (back to global ~/.config/gh)"
   echo "  ghid which             Print bound identity name (for scripts/prompt)"
   echo "  ghid push on|off       Route git push through the bound identity (this shell)"
   echo "  ghid auto on|off       Auto-bind from a .gh-id file on cd"
   echo ""
   echo "git push: by default 'gh'/API is isolated but 'git push' uses your global"
   echo "credential helper. 'ghid push on' makes push follow the bound identity in"
   echo "THIS shell only (no ~/.gitconfig change). 'ghid show' reports the state."
   echo ""
   echo "Per-repo binding: put an identity name in a '.gh-id' file at the repo"
   echo "root (gitignore it). With 'ghid auto on', cd-ing in binds automatically."
   echo "Programs started from that shell inherit the binding. Scripts and CI do"
   echo "not read .gh-id on their own: run 'ghid use NAME' there first."
   echo ""
   echo "Prompt tag: _gh_id_prompt_info → [id:<name>]  (wire into your PROMPT)"
   echo "Powerlevel10k: add 'ghid' to POWERLEVEL9K_LEFT_PROMPT_ELEMENTS in ~/.p10k.zsh"
   _gh_rule
}

## --------------------------------------------------------------------------
## zsh-only: prompt_ghid, a Powerlevel10k segment showing which GitHub
## identity THIS shell is bound to (added 2026-12-21). The words carry the
## meaning, color only backs them up (Mark's theme is daltonized):
##   gh:work          green   the identity's own gh login (SSO)
##   gh:work TOKEN    yellow  its 1Password token (ghid use NAME --token)
##   gh:GH_TOKEN!     red     a GH_TOKEN ghid did not set. It outranks any
##                            binding, so gh is NOT using an identity
## Nothing shown when unbound with no GH_TOKEN (plain global gh).
## Enable: add `ghid` to POWERLEVEL9K_LEFT_PROMPT_ELEMENTS in ~/.p10k.zsh.
## Runs on every prompt, so: parameter tests only. No fork, no gh, no op.
## --------------------------------------------------------------------------
## Review fixes 2026-12-22: runs untraced (set -x printed the token), checks
## REAL ownership (the checksum, not just "a marker exists"), and flags a
## GITHUB_TOKEN, which also outranks the identity. Ownership costs a fork,
## so it is cached and re-checked only when the token or marker changes.
if [ -n "${ZSH_VERSION:-}" ]; then
   typeset -g _GH_ID_PROMPT_SEEN="" _GH_ID_PROMPT_OWN=0
   prompt_ghid() {
      setopt localoptions no_xtrace
      local name=""
      case "${GH_CONFIG_DIR:-}" in
         "$GH_ID_HOME"/*) name="${GH_CONFIG_DIR##*/}" ;;
      esac
      if [[ -n "${GH_TOKEN:-}" ]]; then
         if [[ "${GH_TOKEN}|${GH_ID_TOKEN_OWNED:-}" != "$_GH_ID_PROMPT_SEEN" ]]; then
            _GH_ID_PROMPT_SEEN="${GH_TOKEN}|${GH_ID_TOKEN_OWNED:-}"
            if _gh_id_token_owned; then _GH_ID_PROMPT_OWN=1; else _GH_ID_PROMPT_OWN=0; fi
         fi
         if (( _GH_ID_PROMPT_OWN )) && [[ -n "$name" ]]; then
            p10k segment -f yellow -t "gh:$name TOKEN"
         else
            p10k segment -f red -t "gh:GH_TOKEN!"
         fi
      elif [[ -n "${GITHUB_TOKEN:-}" ]]; then
         p10k segment -f red -t "gh:GITHUB_TOKEN!"
      elif [[ -n "$name" ]]; then
         p10k segment -f green -t "gh:$name"
      fi
   }
fi
