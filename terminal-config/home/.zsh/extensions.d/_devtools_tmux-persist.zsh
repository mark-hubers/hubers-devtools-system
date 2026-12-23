## tmux-persist.zsh - tmux helpers. tmux is OPT-IN: this file starts nothing.
##
## A new iTerm2 tab is a plain shell. You get tmux when you type for it:
##   tat <name>        a local session with native iTerm2 tabs (tmux -CC)
##   tstudio <name>    the same, on the Studio, over ssh
##   tls [host]        list sessions here or on another Mac
##   rclaude studio    (~/bin) Claude on the Studio in plain tmux over mosh
##
## THIS FILE ONLY DEFINES FUNCTIONS. It must never run tmux when it is
## sourced. Pinned by tests/tests.d/17-tmux-gateway.sh, which plants the old
## auto-attach line in a copy and checks that the test catches it.
##
## HISTORY - why the auto-attach is gone (removed 2026-12-23, Mark's call)
##   2026-09-09  Added. Every plain iTerm2 shell ran
##               `tmux -CC new-session -A -s main`, so that a Claude session
##               started on the Studio could be picked up from the MacBook.
##   2026-11-02  Every new window broke: iTerm2 refuses -CC while tmux has
##               aggressive-resize on (see the note in ~/.tmux.conf).
##   2026-12-22  A reboot restored 17 tabs in one second. All 17 became -CC
##               gateways on "main". tmux kicked them ("%exit too far behind")
##               and iTerm2's handshake landed in zsh as "command not found:
##               phony-command". A one-gateway lock was added that day.
##   2026-12-23  With the lock, the one winning tab still turned into iTerm2's
##               Command Menu and iTerm2 opened a tmux window by itself. The
##               session was gone about 12 seconds later. On that day none of
##               the 19 open tabs was inside tmux: the default protected
##               nothing.
##
## What does the job now, with no tmux in local tabs:
##   - Claude Code Remote Control. `remoteControlAtStartup` is true in
##     ~/.claude/settings.json on both Macs, so a session started in a plain
##     tab is reachable at claude.ai/code and in the phone app.
##   - From a terminal: ssh to the Studio, `tmux attach -t home`, cd to the
##     project, then `claude --resume --fork-session`. Inside "home", never in
##     the bare ssh shell: a claude started in plain ssh cannot read the login
##     keychain. Fork, because the tab at home still has the same conversation
##     open.
##   - New work from the road: `rclaude studio`.
##
## The "home" session lives in ONE tmux server per Mac that a launchd job
## starts at login (hubers-devtools-remote, bin/tmux-home). That is on purpose
## and it is not this file's business: it opens no window, and no tab attaches
## to it unless you type the command.
##
## NO_TMUX is no longer read by anything here. `bm` still starts its tabs with
## NO_TMUX=1 (bookmarks.zsh, _bm_open_tab). That is harmless now.
##
## NOTE: mosh cannot carry -CC (control mode needs a clean pty). Over mosh use
## plain `tmux attach`; rclaude already does. SSH gets the native tabs.

## ------------------------------------------------------- one gateway only
## A `tmux -CC` client is a "gateway": iTerm2 talks a text protocol to it over
## that tab's pty. Two gateways on one session is what broke the tabs on
## 2026-12-22, so `tat` asks first.
##
## true when a control-mode (-CC) client is already attached to session $1.
## "=name" is tmux's exact-match form, so "main" never matches "main2".
_tmux_gateway_attached() {
   local name="${1:-main}"
   local modes
   modes="$(tmux list-clients -t "=$name" -F '#{client_control_mode}' 2>/dev/null)"
   [[ "$modes" == *1* ]]
}

## ---------------------------------------------------------------- helpers
## list tmux sessions here or on another host
tls() {
   if [ -n "${1:-}" ]; then
      ssh "$1" 'export PATH=$HOME/.local/bin:/opt/homebrew/bin:$PATH; tmux ls' 2>&1
   else
      tmux ls 2>&1
   fi
}

## attach to a named session locally (creates it if missing).
## iTerm2 opens the session in a tmux window of its own, and THIS tab becomes
## the gateway (a Command Menu, not a shell) until you detach.
tat() {
   local name="${1:-main}"
   if [ -n "$TMUX" ]; then
      echo "-WARNING- already inside tmux; use 'tmux switch-client -t $name'"
      return 1
   fi
   if _tmux_gateway_attached "$name"; then
      echo "-WARNING- '$name' already has an iTerm2 gateway attached; not starting a second one"
      echo "          its tabs are in the tmux window. For a separate session: tat <other-name>"
      return 1
   fi
   tmux -CC new-session -A -s "$name"
}

## attach to a session on the Studio with NATIVE iTerm2 tabs (ssh, not mosh)
tstudio() {
   local name="${1:-main}"
   ssh -t marks-mac-studio \
      "export PATH=\$HOME/.local/bin:/opt/homebrew/bin:\$PATH; tmux -CC new-session -A -s '$name'"
}
