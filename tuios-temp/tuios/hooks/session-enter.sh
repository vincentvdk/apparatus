#!/bin/bash
# session-enter.sh - after-new-window hook
# =========================================
# When a session whose space is a distrobox gets its FIRST window and that
# window is a plain shell, replace it with a pane running
# `distrobox enter <space>` (direct exec, no shell flash).
#
# This makes every session-creation path land in the box automatically:
# go-to `# name`, N in window mode, tuios new --space, switch-session
# --create, new-session-in-space.sh, and daemon restore.
#
# Registered in config.toml:
#   [hooks]
#   after-new-window = "~/.config/tuios/hooks/session-enter.sh"
#
# Daemon-side hooks load at daemon start: run `tuios restart-server` from
# the host after changing [hooks].
#
# Env (set by tuios): TUIOS_SESSION_ID (session name), TUIOS_WINDOW_ID (the
# new window), TUIOS_WINDOW_NAME.

# Source the shared helpers (resolvers + is_distrobox + get_current_space +
# detect_container_id)
source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"

DEBUG_LOG="/tmp/tuios-session-enter-debug.log"
log() {
    printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$$" "$1" >> "$DEBUG_LOG"
}

session="${TUIOS_SESSION_ID:-${TUIOS_SESSION:-}}"
wid="${TUIOS_WINDOW_ID:-}"
log "fired session=[$session] window=[$wid] name=[${TUIOS_WINDOW_NAME:-}]"
[ -z "$session" ] || [ -z "$wid" ] && exit 0

space=$(get_current_space "$session")
log "space=[$space]"

# No space yet (e.g. created via go-to `# name` or `tuios new NAME`): infer
# the space from the new window's cwd - a session started inside
# ~/distrobox-homes/<box> belongs to that box's space
if [ -z "$space" ]; then
    cwd=""
    for _ in 1 2 3 4 5; do
        cwd=$("$TUIOS_BIN" get-window "$wid" --json -s "$session" 2>/dev/null | jq -r '.cwd // empty')
        [ -n "$cwd" ] && break
        sleep 0.2
    done
    cand=$(printf '%s' "$cwd" | sed -n 's#.*/distrobox-homes/\([^/]*\).*#\1#p')
    log "cwd=[$cwd] candidate space=[$cand]"
    if [ -n "$cand" ] && is_distrobox "$cand"; then
        log "filing session '$session' under space '$cand'"
        "$TUIOS_BIN" set-session-space "$cand" -s "$session" >/dev/null 2>&1
        space="$cand"
    fi
fi

[ -n "$space" ] && is_distrobox "$space" || exit 0

# Skip windows that are already the distrobox pane (the hook creates one
# named after the space; a fresh one's process may not be visible yet, so
# also check the name)
if [ "$TUIOS_WINDOW_NAME" = "$space" ]; then
    log "window is already the box pane (name match)"
    exit 0
fi

# Only act when this new window is the session's ONLY window (a fresh
# session, or a restored session whose single window is a fresh shell).
# (-s alone lists every workspace of the session; --all cannot be combined
# with -s. The name check above is what stops the hook from replacing its own
# box pane in a loop when the count momentarily reads 1.)
count=$("$TUIOS_BIN" list-windows -s "$session" --json 2>/dev/null | jq '[.windows[]] | length' 2>/dev/null)
log "window count (session): $count"
[ "$count" = "1" ] || exit 0

# If the lone window is already inside a distrobox, nothing to do
if detect_container_id "$wid" >/dev/null 2>&1; then
    log "window already in a distrobox"
    exit 0
fi

# Replace: open the distrobox window first (its after-new-window firing sees
# count=2 and no-ops), then close the plain shell window
log "replacing shell window with distrobox enter $space"
out=$("$TUIOS_BIN" new-window "$space" -s "$session" -- "$DISTROBOX_BIN" enter "$space" 2>&1)
log "new-window output: $out"
"$TUIOS_BIN" close-window "$wid" -s "$session" 2>&1
log "=== done"
