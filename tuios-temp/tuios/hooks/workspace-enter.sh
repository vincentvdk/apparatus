#!/bin/bash
# workspace-enter.sh - after-workspace-switch hook
# =================================================
# When you switch to an EMPTY workspace in a session whose space is a
# distrobox, open the first window straight into that box (direct exec,
# no shell flash). Workspaces in sessions with no space (or a space that
# is not a distrobox) get the normal plain shell.
#
# Registered in config.toml:
#   [hooks]
#   after-workspace-switch = "~/.config/tuios/hooks/workspace-enter.sh"
#
# Requires [workspaces] new_window_when_empty = false, otherwise tuios opens
# a plain shell window AND this hook opens the distrobox window.
#
# Daemon-side hooks load at daemon start: after editing [hooks], run
#   tuios restart-server   (or kill-server + attach)
#
# Env (set by tuios for the hook): TUIOS_SESSION_ID (session name),
# TUIOS_WORKSPACE (new workspace number), TUIOS_PREV_WORKSPACE.

# Source the shared helpers (resolvers + is_distrobox + get_current_space)
source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"

DEBUG_LOG="/tmp/tuios-workspace-enter-debug.log"
log() {
    printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$$" "$1" >> "$DEBUG_LOG"
}

session="${TUIOS_SESSION_ID:-${TUIOS_SESSION:-}}"
ws="${TUIOS_WORKSPACE:-}"
log "fired session=[$session] workspace=[$ws] prev=[${TUIOS_PREV_WORKSPACE:-}]"
[ -z "$session" ] || [ -z "$ws" ] && exit 0

space=$(get_current_space "$session")
log "space=[$space]"
if [ -z "$space" ] || ! is_distrobox "$space"; then
    log "space is not a distrobox, plain shell"
    exit 0
fi

# Only act on an empty workspace (moves/returns land on non-empty ones)
count=$("$TUIOS_BIN" list-windows -s "$session" --json 2>/dev/null \
    | jq --argjson w "$ws" '[.windows[] | select(.workspace == $w)] | length' 2>/dev/null)
log "windows on workspace $ws: $count"
[ "$count" = "0" ] || exit 0

log "opening distrobox window: $space in session $session workspace $ws"
out=$("$TUIOS_BIN" new-window "$space" -s "$session" --workspace "$ws" -- "$DISTROBOX_BIN" enter "$space" 2>&1)
log "new-window output: $out"
