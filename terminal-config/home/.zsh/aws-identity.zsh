#!/bin/zsh
## -- aws-identity.zsh — named AWS handles, so an account number is never typed.
## --
## -- WHY THIS EXISTS
## -- Commands like this were being handed around:
## --
## --     export AWS_PROFILE=123456789012_profile_role
## --
## -- Nothing in that string says WHICH ACCOUNT or, more dangerously, that it
## -- assumes an admin role, a WRITE role. A digit typo lands you in a different
## -- account with admin rights and no warning. Two problems, and the second is
## -- the sharp one:
## --     1. which ACCOUNT am I in?      -> account numbers are unreadable
## --     2. am I READ-ONLY or WRITE?    -> nothing in a profile name says
## --
## -- So read/write is IN THE HANDLE NAME, read-only is the default, and
## -- switching to a write handle warns first. Then it VERIFIES with a live
## -- sts call: an env var can hold a stale or wrong value and look fine until
## -- something is created in the wrong place.
## --
## -- USAGE
## --     awsid                 show what is active right now (verified live)
## --     awsid scrm            handle scrm, READ-ONLY
## --     awsid scrm rw         handle scrm, WRITE  (warns first)
## --     awsid list            every handle and what it maps to
## --     awsid check           every handle: profile exists, live role matches ro/rw
## --     awsid sso [SESSION]   every account the SSO login grants, which have no
## --                           profile / no handle, and the commands to add them
## --     awsid mint HANDLE     1-hour READ-ONLY key into this shell; never the long-lived one
## --     awsid mint --ai-setup ~/.aws/ai/config for Claude Code: ro profiles that mint on use
## --     awsid off             unset AWS_PROFILE (and any minted key)
## --     awsid reload          re-read the handles file
## --
## -- WHERE THE HANDLES LIVE
## -- This file is the mechanism and is public (devtools repo). The handles,
## -- with real account numbers and profile names, live in a PRIVATE file:
## --
## --     ~/.zsh/local/aws-handles.zsh        (override: AWSID_HANDLES_FILE)
## --
## -- which contains lines like
## --
## --     awsid_handle  scrm  ro  readonly-aws-scrm    123456789012  scrm-it
## --     awsid_handle  scrm  rw  123456789012_admin   123456789012  scrm-it
## --     awsid_account 999999999999  some-account-with-no-handle-yet
## --     awsid_note    "Read-only is the default. 'rw' is always explicit."
## --
## -- PORTABILITY: this must work when sourced by bash 3.2 as well as zsh.
## -- Claude Code's `!` prefix and its tool shells run function bodies taken from
## -- a snapshot, sometimes under bash, and `! awsid vox rw` was dying on zsh-only
## -- syntax (`${(P)var}`, `print`, `typeset -A`, `${x:u}`) and then LYING that
## -- the handle did not exist. Plain constructs only: no associative arrays, no
## -- parameter-name indirection, no eval, no print. The handle table is a
## -- newline-separated string, re-read from disk when it is empty, because a
## -- snapshot carries functions but not variables.
## --
## -- Mirrors the `ghid` pattern in github-toolkit.d: bind, then VERIFY.

AWSID_HANDLES_FILE="${AWSID_HANDLES_FILE:-$HOME/.zsh/local/aws-handles.zsh}"

## -- The path, recomputed inside a function: a Claude Code snapshot carries
## -- the functions but not this top-level assignment, so every function that
## -- needs the file asks here instead of trusting the variable.
_awsid_handles_file() { printf '%s' "${AWSID_HANDLES_FILE:-$HOME/.zsh/local/aws-handles.zsh}"; }
## -- Registration errors while sourcing the handles file, so a bad row is a
## -- failed load and not a silent hole in the table.
_AWSID_LOAD_ERRORS=0

## -- The table. One row per line: NAME MODE PROFILE ACCOUNT LABEL...
_AWSID_ROWS=""
## -- Accounts that have a banner name but no handle: ACCOUNT LABEL...
_AWSID_ACCTS=""
## -- Free-text lines printed under `awsid list`.
_AWSID_NOTES=""
## -- Identity Center session name for `awsid sso` (awsid_sso_session NAME).
_AWSID_SSO_SESSION=""
## -- Host that mints for a Mac with no key (awsid_mint_host NAME).
_AWSID_MINT_HOST=""

_awsid_say() { printf '%s\n' "$*"; }
_awsid_err() { printf '%s\n' "$*" >&2; }

## -- First non-blank line of an error blob. The AWS CLI prints a blank line
## -- before an SSO error, so "first line" alone came out empty.
_awsid_first_line() { printf '%s\n' "$1" | grep -m1 -v '^[[:space:]]*$'; }

_awsid_reset() { _AWSID_ROWS=""; _AWSID_ACCTS=""; _AWSID_NOTES=""; _AWSID_SSO_SESSION=""; _AWSID_MINT_HOST=""; }

## -- Registration functions, called BY the handles file.
awsid_handle() {
  local name="${1:-}" mode="${2:-}" profile="${3:-}" account="${4:-}"
  if ! shift 4 2>/dev/null; then
    _awsid_err "  -ERROR- awsid_handle needs: NAME MODE PROFILE ACCOUNT [LABEL]"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2
  fi
  case "$mode" in ro|rw) ;; *) _awsid_err "  -ERROR- awsid_handle $name: mode must be ro or rw, got '$mode'"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2 ;; esac
  case "$name" in *[!A-Za-z0-9_-]*|"") _awsid_err "  -ERROR- awsid_handle: bad name '$name'"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2 ;; esac
  ## -- subcommand words are taken before handle lookup; a handle so named
  ## -- could never be reached
  case "$name" in show|status|help|reload|off|clear|unset|list|ls|check|sso|mint)
    _awsid_err "  -ERROR- awsid_handle: '$name' is a subcommand, pick another name"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2 ;; esac
  ## -- profile becomes an `aws --profile` value: a word, never a flag
  case "$profile" in ""|-*|*[[:space:]]*) _awsid_err "  -ERROR- awsid_handle $name: bad profile '$profile'"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2 ;; esac
  ## -- account is what `check` compares against live sts: exactly 12 digits
  case "$account" in [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
    *) _awsid_err "  -ERROR- awsid_handle $name: account must be 12 digits, got '$account'"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2 ;; esac
  ## -- one row per line: a label with a newline would forge a second row
  case "$*" in *$'\n'*) _awsid_err "  -ERROR- awsid_handle $name: label cannot contain a newline"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2 ;; esac
  if [[ -n "$(_awsid_profile_for "$name" "$mode")" ]]; then
    _awsid_err "  -ERROR- awsid_handle: '$name $mode' is defined twice"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2
  fi
  _AWSID_ROWS="${_AWSID_ROWS:-}${name} ${mode} ${profile} ${account} $*"$'\n'
}
awsid_account() {
  local account="${1:-}"; shift 2>/dev/null
  case "$account" in [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
    *) _awsid_err "  -ERROR- awsid_account: account must be 12 digits, got '$account'"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2 ;; esac
  _AWSID_ACCTS="${_AWSID_ACCTS:-}${account} $*"$'\n'
}
awsid_note() { _AWSID_NOTES="${_AWSID_NOTES:-}$*"$'\n'; }
awsid_sso_session() { _AWSID_SSO_SESSION="${1:-}"; }
## -- The Mac that holds the key. A Mac with no assume-role profile for a
## -- handle (the MacBook Pro) asks this host to `awsid mint` over ssh.
awsid_mint_host() {
  case "${1:-}" in ""|-*|*[!A-Za-z0-9._@-]*)
    _awsid_err "  -ERROR- awsid_mint_host: bad host '${1:-}'"; _AWSID_LOAD_ERRORS=$((${_AWSID_LOAD_ERRORS:-0} + 1)); return 2 ;; esac
  _AWSID_MINT_HOST="$1"
}

## -- Is PROFILE one of the table's profiles? (any mode)
_awsid_profile_known() {
  printf '%s' "$_AWSID_ROWS" | while read -r n m p a l; do
    [[ "$p" == "$1" ]] && { printf 'yes'; break; }
  done | grep -q yes
}

## -- PROFILE -> "handle" / "handle rw" (empty when not in the table)
_awsid_handle_for_profile() {
  printf '%s' "$_AWSID_ROWS" | while read -r n m p a l; do
    if [[ "$p" == "$1" ]]; then
      [[ "$m" == rw ]] && printf '%s rw' "$n" || printf '%s' "$n"
      break
    fi
  done
}

## -- Load the handles file when the table is empty (first use, or a shell that
## -- inherited only the functions). `force` re-reads it.
_awsid_load() {
  local f
  f=$(_awsid_handles_file)
  if [[ "${1:-}" == force || -z "${_AWSID_ROWS:-}" ]]; then
    _awsid_reset
    _AWSID_LOAD_ERRORS=0
    if [[ -f "$f" ]]; then
      ## -- the handles file is CODE (it is sourced). Anyone who can write it
      ## -- owns every shell that loads it, so a loose file is refused, not run.
      if [[ -n "$(find "$f" -maxdepth 0 \( -perm -020 -o -perm -002 \) 2>/dev/null)" ]]; then
            _awsid_err "  -ERROR- $f is group- or world-writable; refusing to load it. chmod 600 it."
        return 1
      fi
      if ! source "$f" || [[ "${_AWSID_LOAD_ERRORS:-0}" -gt 0 ]]; then
        _awsid_err "  -ERROR- $f had ${_AWSID_LOAD_ERRORS:-1} bad line(s); table discarded, nothing loaded"
        _awsid_reset
        return 1
      fi
    fi
  fi
  if [[ -z "${_AWSID_ROWS:-}" ]]; then
    _awsid_err "  -ERROR- no AWS handles defined. Expected: $f"
    _awsid_err "          with lines like: awsid_handle NAME ro|rw PROFILE ACCOUNT LABEL"
    return 1
  fi
  return 0
}

## -- NAME MODE -> profile (empty when unknown)
_awsid_profile_for() {
  printf '%s' "$_AWSID_ROWS" | while read -r n m p a l; do
    if [[ "$n" == "$1" && "$m" == "$2" ]]; then printf '%s' "$p"; break; fi
  done
}

## -- NAME MODE -> the account the table promises (empty when unknown)
_awsid_account_for() {
  printf '%s' "$_AWSID_ROWS" | while read -r n m p a l; do
    if [[ "$n" == "$1" && "$m" == "$2" ]]; then printf '%s' "$a"; break; fi
  done
}

## -- ACCOUNT -> banner label, from the handle rows first, then awsid_account.
## -- Loads the table if nothing has yet (`awsid` with no arguments reaches
## -- here before any load), quietly: a missing file just means "unmapped".
_awsid_account_name() {
  local found
  [[ -n "$_AWSID_ROWS" ]] || _awsid_load >/dev/null 2>&1
  found=$(printf '%s' "$_AWSID_ROWS" | while read -r n m p a l; do
    if [[ "$a" == "$1" && -n "$l" ]]; then printf '%s' "$l"; break; fi
  done)
  if [[ -z "$found" ]]; then
    found=$(printf '%s' "$_AWSID_ACCTS" | while read -r a l; do
      if [[ "$a" == "$1" ]]; then printf '%s' "$l"; break; fi
    done)
  fi
  printf '%s\n' "${found:-unmapped-account}"
}

## -- Does the live role look read-only? The role is the fact; the handle name
## -- is a label. Never report "read-only" on the strength of the variable alone.
_awsid_role_is_ro() {
  local r
  r=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  ## -- same definition `awsid sso` uses when it suggests an `ro` handle:
  ## -- ReadOnly and ViewOnly permission sets, any case, with or without dash;
  ## -- plus Mark's own roles, named `<team>-aws-access-ro` (2026-09-22). Only a
  ## -- trailing -ro/_ro counts, so `-rw`, `-role` and `-pro` never match.
  case "$r" in *readonly*|*read-only*|*viewonly*|*view-only*|*-ro|*_ro) return 0 ;; esac
  return 1
}

## -- sts for the active (or given) profile. Prints "ACCOUNT<TAB>ARN" on
## -- success; on failure prints the CLI's error text and returns 1. stdout and
## -- stderr are kept apart so a CLI warning can never be parsed as an account.
## -- Read-only call.
_awsid_sts() {
  local out
  if [[ -n "${1:-}" ]]; then
    if out=$(aws sts get-caller-identity --profile "$1" --query '[Account,Arn]' --output text 2>/dev/null); then
      printf '%s' "$out"; return 0
    fi
    aws sts get-caller-identity --profile "$1" --query '[Account,Arn]' --output text 2>&1 >/dev/null
  else
    if out=$(aws sts get-caller-identity --query '[Account,Arn]' --output text 2>/dev/null); then
      printf '%s' "$out"; return 0
    fi
    aws sts get-caller-identity --query '[Account,Arn]' --output text 2>&1 >/dev/null
  fi
  return 1
}

## -- ARN -> short role name ("scrm-readonly-ops", "user/mark")
_awsid_role_of() {
  local arn="$1" role
  role=${arn##*assumed-role/}; role=${role%%/*}
  [[ "$arn" == *:user/* ]] && role="user/${arn##*:user/}"
  printf '%s\n' "$role"
}

## --------------------------------------------------------------------------
## Show what is ACTIVE — verified live, never inferred from the variable.
## --------------------------------------------------------------------------
_awsid_show() {
  local out label="${AWS_PROFILE:-}"
  if [[ -z "$label" ]]; then
    _awsid_say "  AWS_PROFILE is unset: the default credential chain applies. Checking what that is..."
  fi
  if ! out=$(_awsid_sts); then
    if [[ -z "$label" ]]; then
      _awsid_err "  -ERROR- the default credential chain does not authenticate:"
    else
      _awsid_err "  -ERROR- AWS_PROFILE=$label does not authenticate:"
    fi
    _awsid_err "          $(_awsid_first_line "$out")"
    return 1
  fi

  local acct arn role mode
  acct=${out%%$'\t'*}
  arn=${out##*$'\t'}
  role=$(_awsid_role_of "$arn")
  ## -- "read-only" here means the ROLE NAME says so. It is not a permission
  ## -- check; nothing in this file can prove what a role may do.
  mode="** WRITE-CAPABLE ** (role name)"
  _awsid_role_is_ro "$role" && mode="read-only (role name)"

  _awsid_say "  account : $acct  ($(_awsid_account_name "$acct"))"
  _awsid_say "  role    : $role"
  _awsid_say "  mode    : $mode"
  _awsid_say "  profile : ${label:-<none, default chain>}"
}

## --------------------------------------------------------------------------
## awsid list
## --------------------------------------------------------------------------
## -- Kept under ~60 columns on purpose: the reader has a 5-degree field.
## -- One line per handle; the account's name sits under it, indented.
_awsid_list() {
  _awsid_say "  handle          access     account       profile"
  _awsid_say "  --------------  ---------  ------------  -------"
  printf '%s' "$_AWSID_ROWS" | while read -r n m p a l; do
    local h="$n" acc="read-only"
    [[ "$m" == rw ]] && { h="$n rw"; acc="WRITE"; }
    printf "  %-14s  %-9s  %-12s  %s\n" "$h" "$acc" "$a" "$p"
    [[ -n "$l" ]] && printf '%s\n' "= $l" | fold -s -w 44 | sed 's/^/                  /'
  done
  if [[ -n "$_AWSID_ACCTS" ]]; then
    _awsid_say ""
    _awsid_say "  known accounts with NO handle yet:"
    printf '%s' "$_AWSID_ACCTS" | while read -r a l; do
      printf "  %s\n" "$a"
      printf '%s\n' "$l" | fold -s -w 44 | sed 's/^/                  /'
    done
  fi
  _awsid_say ""
  _awsid_say "  Read-only is the default. 'rw' is always explicit."
  if [[ -n "$_AWSID_NOTES" ]]; then
    printf '%s' "$_AWSID_NOTES" | while read -r line; do _awsid_say "  $line"; done
  fi
}

## --------------------------------------------------------------------------
## awsid check — the table is hand-written; this is what keeps it true.
##   -PASS-    profile exists, live account matches, role matches ro/rw claim
##   -FAIL-    any of those is wrong (exit 1)
##   -WARNING- could not verify live (SSO login expired, no network)
## --------------------------------------------------------------------------
## -- `--strict`: a row that could not be verified counts as a failure, so the
## -- exit status can gate a commit or a cron job. Without it, an expired SSO
## -- login is a warning, which is the normal morning state, not a lie.
_awsid_check() {
  local profiles fails=0 warns=0 n m p a l out acct arn role claim strict=0
  case "${1:-}" in --strict) strict=1 ;; "") ;; *) _awsid_err "  -ERROR- awsid check: unknown option '$1' (only --strict)"; return 2 ;; esac
  if ! profiles=$(aws configure list-profiles 2>/dev/null); then
    _awsid_err "  -ERROR- 'aws configure list-profiles' failed; is the AWS CLI installed?"
    return 1
  fi
  _awsid_say "  Checking ${AWSID_HANDLES_FILE##*/} against ~/.aws/config and live sts (read-only)..."
  ## -- Counters must survive the loop, so it runs in THIS shell: a here-string,
  ## -- not a pipeline. `<<<` works in bash 3.2 and zsh (measured 2026-09-21).
  while read -r n m p a l; do
    [[ -n "$n" ]] || continue
    claim="$n"; [[ "$m" == rw ]] && claim="$n rw"
    if ! printf '%s\n' "$profiles" | grep -qx -- "$p"; then
      _awsid_say "  -FAIL-    $claim: profile '$p' is not in ~/.aws/config"
      fails=$((fails + 1)); continue
    fi
    if ! out=$(_awsid_sts "$p"); then
      _awsid_say "  -WARNING- $claim: could not verify live ($(_awsid_first_line "$out"))"
      warns=$((warns + 1)); continue
    fi
    acct=${out%%$'\t'*}; arn=${out##*$'\t'}; role=$(_awsid_role_of "$arn")
    if [[ "$acct" != "$a" ]]; then
      _awsid_say "  -FAIL-    $claim: table says account $a, live says $acct"
      fails=$((fails + 1)); continue
    fi
    if [[ "$m" == ro ]] && ! _awsid_role_is_ro "$role"; then
      _awsid_say "  -FAIL-    $claim: claims READ-ONLY but the live role is '$role'"
      fails=$((fails + 1)); continue
    fi
    if [[ "$m" == rw ]] && _awsid_role_is_ro "$role"; then
      _awsid_say "  -FAIL-    $claim: claims WRITE but the live role is '$role' (read-only)"
      fails=$((fails + 1)); continue
    fi
    _awsid_say "  -PASS-    $claim: $p -> $acct $role"
  done <<< "$_AWSID_ROWS"
  _awsid_say "  fails: $fails  warnings: $warns"
  if [[ $strict -eq 1 && $warns -gt 0 ]]; then
    _awsid_say "  -FAIL-    --strict: $warns row(s) could not be verified"
    return 1
  fi
  [[ $fails -eq 0 ]]
}

## --------------------------------------------------------------------------
## awsid sso [SESSION] [--from-json FILE]
## Every account the Identity Center login grants, its permission sets, and
## whether ~/.aws/config has a profile and the table has a handle for it.
## Then the exact `aws configure set` lines for the missing profiles and
## `awsid_handle` lines for the missing handles. Nothing is written.
##
## The token is read from ~/.aws/sso/cache and sent as a header straight from
## python; it never appears on a command line or in output. The portal API is
## the same one the AWS CLI uses (assignment/accounts, assignment/roles).
## `--from-json FILE` renders a saved listing instead of calling the portal.
## --------------------------------------------------------------------------
_awsid_sso() {
  local session="" from="live" arg
  for arg in "$@"; do
    case "$arg" in
      --from-json=*) from="${arg#*=}" ;;
      --from-json)   from="__next__" ;;
      -*) _awsid_err "  -ERROR- awsid sso: unknown option '$arg' (usage: awsid sso [SESSION] [--from-json FILE])"; return 2 ;;
      *) if [[ "$from" == "__next__" ]]; then from="$arg"
         elif [[ -n "$session" ]]; then _awsid_err "  -ERROR- awsid sso: one session name only, got '$session' and '$arg'"; return 2
         else session="$arg"; fi ;;
    esac
  done
  if [[ "$from" == "__next__" || -z "$from" ]]; then
    _awsid_err "  -ERROR- awsid sso: --from-json needs a file"; return 2
  fi
  [[ -n "$session" ]] || session="$_AWSID_SSO_SESSION"
  if [[ -z "$session" ]]; then
    _awsid_err "  -ERROR- no SSO session named. Pass one (awsid sso NAME) or add"
    _awsid_err "          'awsid_sso_session NAME' to $(_awsid_handles_file)"
    return 2
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    _awsid_err "  -ERROR- python3 is required for awsid sso"; return 1
  fi
  AWSID_ROWS="$_AWSID_ROWS" AWSID_SESSION="$session" AWSID_FROM="$from" AWSID_HANDLES_FILE="$(_awsid_handles_file)" python3 - <<'PY'
import configparser, glob, hashlib, json, os, re, sys, time, urllib.error, urllib.parse, urllib.request

session = os.environ["AWSID_SESSION"]
source = os.environ["AWSID_FROM"]
handles_file = os.environ.get("AWSID_HANDLES_FILE", "~/.zsh/local/aws-handles.zsh")
cfg_path = os.path.expanduser(os.environ.get("AWS_CONFIG_FILE", "~/.aws/config"))
cache_dir = os.path.expanduser(os.environ.get("AWSID_SSO_CACHE_DIR", "~/.aws/sso/cache"))

def fail(msg):
    print(f"  -ERROR- {msg}", file=sys.stderr); sys.exit(1)

# -- Anything that ends up inside a generated shell line is reduced to a safe
# -- alphabet first. Account and permission-set names come from Identity
# -- Center, which an admin controls, not this user.
def safe_label(s):
    return re.sub(r"[^A-Za-z0-9 ._()/-]", "?", s)[:60]
def safe_name(s):
    return re.sub(r"[^a-z0-9-]", "-", s.lower()).strip("-") or "name"

# -- handles from the table: account -> ["scrm", "scrm rw", ...]
handles = {}
for line in os.environ.get("AWSID_ROWS", "").splitlines():
    f = line.split()
    if len(f) >= 4:
        handles.setdefault(f[3], []).append(f[0] + (" rw" if f[1] == "rw" else ""))

# -- SSO profiles from config, for THIS session only: account -> [(profile, permission set)]
# -- Only sso_* fields are read out; nothing else from the file is printed.
cfg = configparser.ConfigParser(interpolation=None)
try:
    cfg.read(cfg_path)
except configparser.Error as e:
    fail(f"cannot parse {cfg_path}: {e}")
profiles, start_url, region = {}, None, "us-east-1"
for sec in cfg.sections():
    if sec == f"sso-session {session}":
        start_url = cfg[sec].get("sso_start_url")
        region = cfg[sec].get("sso_region", region)
    if sec.startswith("profile ") and cfg[sec].get("sso_account_id") and cfg[sec].get("sso_session") == session:
        profiles.setdefault(cfg[sec]["sso_account_id"], []).append(
            (sec[len("profile "):], cfg[sec].get("sso_role_name", "?")))

if source == "live":
    if not start_url:
        fail(f"no [sso-session {session}] in {cfg_path}")
    # -- AWS CLI v2 names an sso-session token file sha1(session name).json;
    # -- older logins used sha1(start url). Try both, newest expiry wins.
    cands = [os.path.join(cache_dir, hashlib.sha1(session.encode()).hexdigest() + ".json")]
    cands += glob.glob(os.path.join(cache_dir, "*.json"))
    tok = None
    for f in cands:
        try:
            d = json.load(open(f))
        except (OSError, ValueError):
            continue
        if d.get("accessToken") and (f == cands[0] or d.get("startUrl") == start_url):
            if tok is None or d.get("expiresAt", "") > tok.get("expiresAt", ""):
                tok = d
    if tok is None:
        fail(f"not logged in to SSO session '{session}'. Run: aws sso login --sso-session {session}")
    if tok.get("expiresAt", "9") <= time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()):
        fail(f"SSO login for '{session}' expired at {tok['expiresAt']}. Run: aws sso login --sso-session {session}")
    region = tok.get("region", region)

    def get(path):
        req = urllib.request.Request(f"https://portal.sso.{region}.amazonaws.com{path}",
                                     headers={"x-amz-sso_bearer_token": tok["accessToken"]})
        try:
            with urllib.request.urlopen(req, timeout=20) as r:
                return json.load(r)
        except ValueError as e:
            fail(f"portal API {path.split('?')[0]} returned something that is not JSON: {e}")
        except urllib.error.HTTPError as e:
            fail(f"portal API {path.split('?')[0]} -> HTTP {e.code}. Run: aws sso login --sso-session {session}")
        except (urllib.error.URLError, OSError) as e:
            fail(f"portal API unreachable: {e}")

    def paged(path, params, key):
        items, nt, seen = [], None, set()
        while True:
            q = dict(params)
            if nt:
                q["next_token"] = nt
            d = get(path + "?" + urllib.parse.urlencode(q))
            if not isinstance(d, dict):
                fail(f"portal API {path} returned {type(d).__name__}, expected an object")
            items += d.get(key, [])
            nt = d.get("nextToken")
            if not nt:
                return items
            if nt in seen or len(seen) > 100:
                fail(f"portal API {path} keeps returning the same page token; stopping")
            seen.add(nt)

    accounts = []
    for a in paged("/assignment/accounts", {"max_result": 100}, "accountList"):
        roles = [r.get("roleName", "?") for r in paged("/assignment/roles", {"max_result": 100, "account_id": a.get("accountId", "")}, "roleList")]
        accounts.append({"accountId": a.get("accountId", "?"), "accountName": a.get("accountName") or "?", "roles": roles})
else:
    try:
        with open(os.path.expanduser(source), encoding="utf-8") as fp:
            accounts = json.load(fp)
    except (OSError, ValueError) as e:
        fail(f"cannot read {source}: {e}")

# -- shape check: a list of {accountId, accountName, roles[]}
if not isinstance(accounts, list) or not all(
        isinstance(a, dict) and isinstance(a.get("accountId"), str) and isinstance(a.get("roles"), list) for a in accounts):
    fail("account listing has the wrong shape (expected a list of {accountId, accountName, roles})")
for a in accounts:
    a["accountName"] = str(a.get("accountName") or "?")
    a["roles"] = [str(r) for r in a["roles"]]
accounts.sort(key=lambda a: a["accountName"])
print(f"  SSO session '{session}': {len(accounts)} account(s)")
print("  (one account per block, kept narrow on purpose)")
print("")
def slug(role):
    return {"AWSAdministratorAccess": "admin", "AWSPowerUserAccess": "poweruser",
            "AWSReadOnlyAccess": "readonly", "ViewOnlyAccess": "viewonly"}.get(
        role, safe_name(role.replace("AWS", "").replace("Access", "")) or "role")

# -- a profile is missing per (account, permission set), not per account
missing_prof, missing_handle = [], []
for a in accounts:
    acct = a["accountId"]
    have_roles = {r for _, r in profiles.get(acct, [])}
    prof = ", ".join(p for p, _ in profiles.get(acct, [])) or "-- none --"
    hand = ", ".join(handles.get(acct, [])) or "-- none --"
    print(f"  {acct}  {safe_label(a['accountName'])}")
    print(f"     sets:    {', '.join(safe_label(r) for r in a['roles'])}")
    print(f"     profile: {prof}")
    print(f"     handle:  {hand}")
    for role in a["roles"]:
        if role not in have_roles:
            missing_prof.append((a, role))
    if acct not in handles and a["roles"]:
        missing_handle.append(a)

RESERVED = {"show", "status", "help", "reload", "off", "clear", "unset", "list", "ls", "check", "sso"}

if missing_prof:
    print("")
    print("  Profiles to add (writes ~/.aws/config; you run these, one line each):")
    for a, role in missing_prof:
        p = f"{a['accountId']}_{slug(role)}"
        q = lambda s: "'" + s.replace("'", "'\\''") + "'"
        print(f"    # {safe_label(a['accountName'])} / {safe_label(role)}")
        print(f"    aws configure set sso_session {q(session)} --profile {q(p)}")
        print(f"    aws configure set sso_account_id {q(a['accountId'])} --profile {q(p)}")
        print(f"    aws configure set sso_role_name {q(role)} --profile {q(p)}")
        print(f"    aws configure set region {q(region)} --profile {q(p)}")
if missing_handle:
    print("")
    print(f"  Handles to add ({handles_file}); pick the name:")
    for a in missing_handle:
        # -- least privilege first: a read-only set gets an `ro` handle
        roles = a["roles"]
        pick = next((r for r in roles if slug(r) in ("readonly", "viewonly")), None)
        mode = "ro" if pick else "rw"
        pick = pick or next((r for r in roles if slug(r) == "poweruser"), roles[0])
        have = [p for p, r in profiles.get(a["accountId"], []) if r == pick]
        prof = have[0] if have else f"{a['accountId']}_{slug(pick)}"
        name = a["accountName"]
        for prefix in ("aip-tenants-", "alvaria-"):
            if name.startswith(prefix):
                name = name[len(prefix):]
        name = safe_name(name)
        if name in RESERVED:
            name += "-acct"
        print(f"    awsid_handle {name:<12} {mode} {prof:<28} {a['accountId']} \"{safe_label(a['accountName'])}\"")
if not missing_prof and not missing_handle:
    print("")
    print("  -PASS- every account has a profile and a handle")
PY
}

## --------------------------------------------------------------------------
## awsid mint — a 1-hour READ-ONLY key, never the long-lived one
## --------------------------------------------------------------------------
## -- The long-lived hub key stays on the Mac that has it. mint assumes the
## -- handle's `-ro` role for 3600s and hands out only that temporary key:
## --   awsid mint scrm          export it into THIS shell (MacBook Pro, road)
## --   awsid mint scrm --json   credential_process JSON (the AI-only config)
## --   awsid mint --ai-setup    write ~/.aws/ai/config for Claude Code
## -- There is no `mint rw`. A role whose name does not end in -ro, a key that
## -- is not temporary (ASIA...), or a live sts answer in the wrong account or
## -- on a non-ro role are all refused before anything is handed out.

## -- Every call about the REAL identity reads the real files. Inside Claude
## -- Code AWS_CONFIG_FILE points at ~/.aws/ai/config, whose profiles call back
## -- into `awsid mint`; reading that file here would recurse forever.
_awsid_real_aws() {
  AWS_CONFIG_FILE="${AWSID_REAL_CONFIG:-$HOME/.aws/config}" \
  AWS_SHARED_CREDENTIALS_FILE="${AWSID_REAL_CREDENTIALS:-$HOME/.aws/credentials}" \
  aws "$@"
}

## -- PROFILE -> "KEY<TAB>SECRET<TAB>TOKEN<TAB>EXPIRATION" from a local
## -- assume-role. Returns 3 when PROFILE is not an assume-role profile here
## -- (no key on this Mac: the caller then asks the mint host).
_awsid_mint_line() {
  local profile="$1" role_arn src out
  role_arn=$(_awsid_real_aws configure get role_arn --profile "$profile" 2>/dev/null)
  src=$(_awsid_real_aws configure get source_profile --profile "$profile" 2>/dev/null)
  [[ -n "$role_arn" && -n "$src" ]] || return 3
  if ! _awsid_role_is_ro "${role_arn##*/}"; then
    _awsid_err "  -ERROR- $profile assumes '${role_arn##*/}', not a read-only role. mint refuses."
    return 1
  fi
  if out=$(_awsid_real_aws sts assume-role --profile "$src" --role-arn "$role_arn" \
             --role-session-name "awsid-mint-$(hostname -s 2>/dev/null | cut -c1-40)" --duration-seconds 3600 \
             --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken,Expiration]' --output text 2>/dev/null); then
    printf '%s\n' "$out"; return 0
  fi
  out=$(_awsid_real_aws sts assume-role --profile "$src" --role-arn "$role_arn" \
          --role-session-name "awsid-mint-$(hostname -s 2>/dev/null | cut -c1-40)" --duration-seconds 3600 \
          --query 'Credentials.AccessKeyId' --output text 2>&1 >/dev/null)
  _awsid_err "  -ERROR- assume-role for $profile failed:"
  _awsid_err "          $(_awsid_first_line "$out")"
  return 1
}

_awsid_mint() {
  local handle="${1:-}" want=env
  case "$handle" in
    --ai-setup) _awsid_ai_setup; return $? ;;
    ""|-*) _awsid_err "  usage: awsid mint HANDLE [--json]    (read-only, 1 hour)"
           _awsid_err "         awsid mint --ai-setup        (write ~/.aws/ai/config for Claude Code)"; return 2 ;;
  esac
  shift
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --json) want=json ;;
      --raw)  want=raw ;;
      ro|read|readonly) ;;
      rw|write) _awsid_err "  -ERROR- mint is read-only by design. There is no 'awsid mint $handle rw'."; return 2 ;;
      *) _awsid_err "  -ERROR- awsid mint: unknown option '$1'"; return 2 ;;
    esac
    shift
  done

  local profile expect line rc=0
  profile=$(_awsid_profile_for "$handle" ro)
  if [[ -z "$profile" ]]; then
    _awsid_err "  -ERROR- no read-only handle '$handle'. mint only takes ro handles ('awsid list')."
    return 2
  fi
  expect=$(_awsid_account_for "$handle" ro)

  line=$(_awsid_mint_line "$profile") || rc=$?
  if [[ $rc -eq 3 ]]; then
    if [[ -z "${_AWSID_MINT_HOST:-}" ]]; then
      _awsid_err "  -ERROR- '$handle' ($profile) is not an assume-role profile on this Mac, and the"
      _awsid_err "          handles file sets no awsid_mint_host to ask. Nothing minted."
      return 1
    fi
    rc=0
    ## -- the remote runs a plain non-interactive zsh: ~/.zshenv loads awsid
    line=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$_AWSID_MINT_HOST" "awsid mint $handle --raw") || rc=$?
    if [[ $rc -ne 0 ]]; then
      _awsid_err "  -ERROR- mint on $_AWSID_MINT_HOST failed (ssh rc=$rc). Nothing minted."
      return 1
    fi
  elif [[ $rc -ne 0 ]]; then
    return 1
  fi

  local key secret token exp extra
  IFS=$'\t' read -r key secret token exp extra <<EOF
$line
EOF
  ## -- temporary keys start ASIA; a long-lived AKIA key is never handed out
  case "$key" in ASIA[A-Z0-9]*) ;; *)
    _awsid_err "  -ERROR- mint did not return a temporary (ASIA...) key. Refused."; return 1 ;; esac
  ## -- these land in JSON and in the environment: STS alphabet only
  case "$key$secret$token" in *[!A-Za-z0-9+/=]*|"")
    _awsid_err "  -ERROR- minted credentials have unexpected characters. Refused."; return 1 ;; esac
  case "$exp" in [0-9][0-9][0-9][0-9]-*T*) ;; *)
    _awsid_err "  -ERROR- minted credentials have no expiration. Refused."; return 1 ;; esac
  if [[ -n "$extra" || -z "$secret" || -z "$token" ]]; then
    _awsid_err "  -ERROR- mint output malformed. Refused."; return 1
  fi

  ## -- Verify what was minted, live, before handing it out. The keys go to
  ## -- the child through its environment, never its command line.
  local who acct role
  if ! who=$(unset AWS_PROFILE AWS_DEFAULT_PROFILE
             AWS_ACCESS_KEY_ID="$key" AWS_SECRET_ACCESS_KEY="$secret" AWS_SESSION_TOKEN="$token" \
             aws sts get-caller-identity --query '[Account,Arn]' --output text 2>/dev/null); then
    _awsid_err "  -ERROR- the minted key does not authenticate. Nothing handed out."; return 1
  fi
  acct=${who%%$'\t'*}
  role=$(_awsid_role_of "${who##*$'\t'}")
  if [[ "$acct" != "$expect" ]]; then
    _awsid_err "  -FAIL-  minted key lands in account $acct, but the table says $expect. Refused."; return 1
  fi
  if ! _awsid_role_is_ro "$role"; then
    _awsid_err "  -FAIL-  minted key is role '$role', not read-only. Refused."; return 1
  fi

  case "$want" in
    raw)  printf '%s\t%s\t%s\t%s\n' "$key" "$secret" "$token" "$exp" ;;
    json) printf '{"Version": 1, "AccessKeyId": "%s", "SecretAccessKey": "%s", "SessionToken": "%s", "Expiration": "%s"}\n' \
            "$key" "$secret" "$token" "$exp" ;;
    env)
      unset AWS_PROFILE AWS_DEFAULT_PROFILE
      export AWS_ACCESS_KEY_ID="$key" AWS_SECRET_ACCESS_KEY="$secret" AWS_SESSION_TOKEN="$token"
      export AWSID_MINT_HANDLE="$handle" AWSID_MINT_EXPIRES="$exp"
      _awsid_say "  -PASS- '$handle' read-only, temporary. Expires $exp"
      _awsid_say "  account : $acct  ($(_awsid_account_name "$acct"))"
      _awsid_say "  role    : $role"
      _awsid_say "  'awsid off' clears it."
      ;;
  esac
  return 0
}

## -- ~/.aws/ai/config: one profile per READ-ONLY handle, each minting on use
## -- through credential_process. Profile names match the real ro profiles, so
## -- `awsid scrm` works inside Claude Code and `awsid scrm rw` finds nothing.
_awsid_ai_setup() {
  local dir="${AWSID_AI_DIR:-$HOME/.aws/ai}" cfg tmp rows n m p a l region wrote="" skipped=""
  cfg="$dir/config"
  tmp="$cfg.tmp.$$"
  mkdir -p "$dir" && chmod 700 "$dir" || { _awsid_err "  -ERROR- cannot create $dir"; return 1; }
  rows=$(printf '%s' "$_AWSID_ROWS" | while read -r n m p a l; do
    [[ "$m" == ro && -n "$p" ]] || continue
    if [[ -n "$(_awsid_real_aws configure get role_arn --profile "$p" 2>/dev/null)" ]]; then
      region=$(_awsid_real_aws configure get region --profile "$p" 2>/dev/null)
      printf '%s %s %s\n' "$n" "$p" "${region:-us-east-1}"
    else
      printf 'SKIP %s %s\n' "$n" "$p"
    fi
  done)
  {
    printf '%s\n' "## -- AI-ONLY AWS config. Written by 'awsid mint --ai-setup'; rerun it, do not edit."
    printf '%s\n' "## -- READ-ONLY handles only. Each profile mints a 1-hour key through awsid when used."
    printf '%s\n' "## -- Claude Code reads this via AWS_CONFIG_FILE. Write profiles do not exist here."
    printf '%s\n' "$rows" | while read -r n p region; do
      [[ -n "$n" && "$n" != SKIP ]] || continue
      printf '\n[profile %s]\n' "$p"
      printf 'credential_process = /bin/zsh -c "awsid mint %s --json"\n' "$n"
      printf 'region = %s\n' "$region"
    done
  } > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$cfg" || { rm -f "$tmp"; _awsid_err "  -ERROR- could not write $cfg"; return 1; }
  [[ -f "$dir/credentials" ]] || : > "$dir/credentials"
  chmod 600 "$dir/credentials"
  wrote=$(printf '%s\n' "$rows" | awk '$1 != "SKIP" && NF { printf " %s", $1 }')
  skipped=$(printf '%s\n' "$rows" | awk '$1 == "SKIP" { printf " %s", $2 }')
  _awsid_say "  -PASS- wrote $cfg  (read-only handles:${wrote:- none})"
  [[ -n "$skipped" ]] && _awsid_say "  -WARNING- skipped (not an assume-role profile here):$skipped"
  return 0
}

_awsid_help() {
  _awsid_say "  awsid                 what is active right now (verified live)"
  _awsid_say "  awsid HANDLE          bind HANDLE read-only"
  _awsid_say "  awsid HANDLE rw       bind HANDLE write-capable (warns first)"
  _awsid_say "  awsid list            every handle -> profile, account, access"
  _awsid_say "  awsid check           verify every handle against config and live sts"
  _awsid_say "  awsid sso [SESSION]   accounts the SSO login grants; missing profiles/handles"
  _awsid_say "  awsid mint HANDLE     1-hour READ-ONLY key into this shell (asks awsid_mint_host"
  _awsid_say "                        over ssh when this Mac has no key)"
  _awsid_say "  awsid mint --ai-setup write ~/.aws/ai/config: ro-only profiles for Claude Code"
  _awsid_say "  awsid off             unset AWS_PROFILE and any minted key"
  _awsid_say "  awsid reload          re-read $AWSID_HANDLES_FILE"
}

## --------------------------------------------------------------------------
## awsid
## --------------------------------------------------------------------------
awsid() {
  local target="${1:-}" mode="${2:-ro}"

  case "$target" in
    ""|show|status) _awsid_show; return $? ;;
    help|-h|--help) _awsid_help; return 0 ;;
    reload)         _awsid_load force || return 1; _awsid_say "  reloaded: $AWSID_HANDLES_FILE"; return 0 ;;
    off|clear|unset)
      ## -- Everything the CLI credential chain reads, not just AWS_PROFILE:
      ## -- static keys in the environment OUTRANK the profile, so clearing the
      ## -- profile alone can report a clean slate over a live write identity.
      local cleared="" v
      for v in AWS_PROFILE AWS_DEFAULT_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_SECURITY_TOKEN AWSID_MINT_HANDLE AWSID_MINT_EXPIRES; do
        if [[ -n "$(printenv "$v" 2>/dev/null)" ]]; then cleared="$cleared $v"; fi
        unset "$v"
      done
      _awsid_say "  cleared:${cleared:- (nothing was set)}"
      return 0
      ;;
  esac

  _awsid_load || return 1

  case "$target" in
    list|ls) _awsid_list; return 0 ;;
    check)   shift; _awsid_check "$@"; return $? ;;
    sso)     shift; _awsid_sso "$@"; return $? ;;
    ## -- not in a subshell: the default mode exports into THIS shell
    mint)    shift; _awsid_mint "$@"; return $? ;;
  esac

  ## -- Static keys in the environment would silently outrank whatever is
  ## -- bound below. Say so before binding, not after.
  if [[ -n "${AWS_ACCESS_KEY_ID:-}" || -n "${AWS_SESSION_TOKEN:-}" ]]; then
    _awsid_err "  -WARNING- AWS_ACCESS_KEY_ID / AWS_SESSION_TOKEN are set in this shell and OUTRANK AWS_PROFILE."
    _awsid_err "            'awsid off' clears them."
  fi

  case "$mode" in
    ro|read|readonly) mode=ro ;;
    rw|write)         mode=rw ;;
    *) _awsid_err "  -ERROR- mode must be 'ro' or 'rw', got: $mode"; return 2 ;;
  esac

  local profile expect out acct
  profile=$(_awsid_profile_for "$target" "$mode")
  if [[ -z "$profile" ]]; then
    _awsid_err "  -ERROR- no handle '$target $mode'"
    _awsid_err "          run 'awsid list' to see what exists"
    return 2
  fi
  expect=$(_awsid_account_for "$target" "$mode")

  ## Warn BEFORE binding, not after. Once the variable is set, the next command
  ## in the buffer runs against it — a warning printed afterwards is too late.
  if [[ "$mode" == rw ]]; then
    _awsid_say ""
    _awsid_say "  ⚠  WRITE-CAPABLE profile. Anything you run can create, change or delete."
    _awsid_say ""
  fi

  ## -- Verify the CANDIDATE with --profile before touching the environment.
  ## -- A profile that does not authenticate, or that lands in an account other
  ## -- than the one the table promises, is never bound. AWS_PROFILE keeps its
  ## -- previous value. (Review finding 2026-09-21: the old code exported first
  ## -- and only displayed afterwards, so a wrong-account profile stayed active.)
  if ! out=$(_awsid_sts "$profile"); then
    _awsid_err "  -ERROR- '$target $mode' ($profile) does not authenticate; nothing bound:"
    _awsid_err "          $(_awsid_first_line "$out")"
    return 1
  fi
  acct=${out%%$'\t'*}
  if [[ "$acct" != "$expect" ]]; then
    _awsid_err "  -FAIL-  '$target $mode' ($profile) lands in account $acct, but the table says $expect."
    _awsid_err "          Nothing bound. Fix $(_awsid_handles_file) or ~/.aws/config, then 'awsid check'."
    return 1
  fi
  ## -- The mode is a claim too. A handle that says `ro` and lands on a role
  ## -- whose name does not say read-only is refused: that is the exact drift
  ## -- (table or ~/.aws/config repointed) the tool exists to catch. The
  ## -- reverse, `rw` on a read-only role, is harmless and only noted.
  local role
  role=$(_awsid_role_of "${out##*$'\t'}")
  if [[ "$mode" == ro ]] && ! _awsid_role_is_ro "$role"; then
    _awsid_err "  -FAIL-  '$target' claims READ-ONLY but ($profile) resolves to role '$role'."
    _awsid_err "          Nothing bound. Use '$target rw' if that is what you mean, or fix the table."
    return 1
  fi
  if [[ "$mode" == rw ]] && _awsid_role_is_ro "$role"; then
    _awsid_err "  -WARNING- '$target rw' resolves to read-only role '$role'; the rw label is stale."
  fi

  export AWS_PROFILE="$profile"
  _awsid_show
}

## Short aliases, consistent with awsl / awss / awsw in aws-sso-toolkit.zsh.
alias awsi='awsid'
alias awsid-list='awsid list'

## --------------------------------------------------------------------------
## zsh-only extras. Guarded so the file still sources cleanly under bash.
##   1. prompt_awsid: a Powerlevel10k segment showing "scrm RO" / "vox RW".
##      Enable with:  POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS+=(awsid)  in ~/.p10k.zsh
##      Nothing is shown when AWS_PROFILE is unset. Red on RW, green on RO,
##      yellow when AWS_PROFILE is a raw profile the table does not know.
##   2. a preexec warning when an `aws` command runs with AWS_PROFILE set to
##      something that is not an awsid handle (someone exported a raw profile).
## Neither touches the network: the table is already in memory.
## --------------------------------------------------------------------------
if [[ -n "${ZSH_VERSION:-}" ]]; then
  ## -- The lookup forks twice (command substitution + read loop), so it runs
  ## -- once per profile change, not once per prompt: cached on AWS_PROFILE.
  typeset -g _AWSID_PROMPT_FOR_PROFILE="" _AWSID_PROMPT_TEXT=""
  prompt_awsid() {
    [[ -n "${AWS_PROFILE:-}" ]] || return
    local h
    if [[ "$_AWSID_PROMPT_FOR_PROFILE" == "$AWS_PROFILE" ]]; then
      h="$_AWSID_PROMPT_TEXT"
    else
      [[ -n "${_AWSID_ROWS:-}" ]] || _awsid_load >/dev/null 2>&1
      h=$(_awsid_handle_for_profile "$AWS_PROFILE")
      _AWSID_PROMPT_FOR_PROFILE="$AWS_PROFILE"; _AWSID_PROMPT_TEXT="$h"
    fi
    if [[ -z "$h" ]]; then
      p10k segment -f yellow -t "aws:${AWS_PROFILE} ?"
    elif [[ "$h" == *" rw" ]]; then
      p10k segment -f red -t "aws:${h% rw} RW"
    else
      p10k segment -f green -t "aws:${h} RO"
    fi
  }

  _awsid_preexec() {
    ## -- `case` patterns, not zsh `(a|b)` groups: bash PARSES this block even
    ## -- though it never runs it, and a zsh-only pattern breaks `bash -n`.
    local cmd="$1" hit=0
    while [[ "$cmd" == [[:space:]]* ]]; do cmd="${cmd#?}"; done
    ## -- a nudge for the common interactive shapes, not enforcement: the
    ## -- guard hook and IAM are the enforcement. Misses aliases, variables,
    ## -- and anything a shell parser would need to see.
    case "$cmd" in
      aws\ *|command\ aws\ *|sudo\ aws\ *|*/aws\ *|if\ aws\ *|!\ aws\ *|AWS_*=*\ aws\ *|env\ *\ aws\ *) hit=1 ;;
      *[\;\|\&]\ aws\ *|*[\;\|\&]aws\ *|*[\;\|\&]\ command\ aws\ *|*[\;\|\&]\ */aws\ *) hit=1 ;;
      *$'\n'aws\ *|*$'\n'\ *aws\ *) hit=1 ;;
    esac
    [[ $hit -eq 1 ]] || return 0
    ## -- an inline AWS_PROFILE=... prefix is the profile that will apply
    local p="${AWS_PROFILE:-}"
    case "$cmd" in AWS_PROFILE=*) p="${cmd#AWS_PROFILE=}"; p="${p%% *}"; p="${p#\"}"; p="${p%\"}" ;; esac
    [[ -n "$p" ]] || return 0
    [[ -n "${_AWSID_ROWS:-}" ]] || _awsid_load >/dev/null 2>&1
    if ! _awsid_profile_known "$p"; then
      _awsid_err "  -WARNING- AWS_PROFILE=$p is not an awsid handle. 'awsid list' shows the named ones."
    fi
    return 0
  }
  if [[ -o interactive ]] && autoload -Uz add-zsh-hook 2>/dev/null; then
    add-zsh-hook preexec _awsid_preexec
  fi
fi
