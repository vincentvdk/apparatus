#!/bin/bash
# new-session-in-space.sh - Create a session in a space (distrobox) with its
# first window direct-exec'd into that distrobox.
# ============================================================================
# Usage (from a host shell):
#   new-session-in-space.sh <session-name> <space>            # create + attach/switch
#   new-session-in-space.sh <session-name> <space> --detach   # create headless
#
# Flow (same as the project launcher's create path):
#   1. create the session in the space (tuios new --space / switch-session --create)
#   2. open the distrobox window: new-window <name> -- distrobox enter <space>
#      (direct exec: no shell flash, nothing typed or echoed)
#   3. close the default shell window that step 1 opened
#
# If the session already exists, it just ensures the space and (re)opens the
# distrobox window if none exists.

set -o pipefail

# Source the shared helpers: APPARATUS_HOME, TUIOS_BIN, DISTROBOX_BIN,
# DISTROBOX_LIST_BIN, list_distroboxes, is_distrobox, get_current_space
source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"

DEBUG_LOG="/tmp/tuios-new-session-in-space-debug.log"
log() {
    printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$$" "$1" >> "$DEBUG_LOG"
}

usage() {
    echo "usage: $0 <session-name> <space> [--detach]"
    exit 2
}

sname="${1:-}"
space="${2:-}"
detach=0
[ "${3:-}" = "--detach" ] && detach=1
[ -z "$sname" ] || [ -z "$space" ] && usage

# Validate the session name against tuios rules (no slash/backslash/control,
# not empty, not . or ..)
if ! [[ "$sname" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    echo "invalid session name '$sname'" >&2
    exit 2
fi

if ! is_distrobox "$space"; then
    echo "space '$space' is not a distrobox (per distrobox-list)" >&2
    exit 2
fi

log "=== new-session-in-space: session=$sname space=$space detach=$detach"

# Step 0: existing session? then just ensure space + distrobox window
existing=$("$TUIOS_BIN" ls --json 2>/dev/null | jq -r --arg s "$sname" '(.sessions? // .)[] | select(.name==$s) | .name' | head -1)
if [ -n "$existing" ]; then
    log "session '$sname' exists"
    cur_space=$("$TUIOS_BIN" ls --json 2>/dev/null | jq -r --arg s "$sname" '(.sessions? // .)[] | select(.name==$s) | .space // empty' | head -1)
    if [ "$cur_space" != "$space" ]; then
        log "filing session '$sname' under space '$space'"
        "$TUIOS_BIN" set-session-space "$space" -s "$sname"
    fi
else
    # Step 1: create the session in the space
    # `tuios new --space` files the session under the space at creation, so
    # the after-new-window hook (session-enter.sh) replaces the default shell
    # pane with `distrobox enter <space>` - exactly one window results
    # Always create detached with the space (the after-new-window hook
    # session-enter.sh then swaps the default shell for the distrobox pane);
    # without --detach it would try to attach from inside a pane when this
    # runs as a keybinding hook and hit the nested-attach guard.
    out=$("$TUIOS_BIN" new "$sname" --space "$space" --detach 2>&1)
    log "new output: $out"
    sleep 0.5
    if [ "$detach" = 0 ]; then
        out=$("$TUIOS_BIN" switch-session "$sname" 2>&1)
        log "switch-session output: $out"
    fi
    log "create output: $out"
fi

# Steps 2-3 are handled by the after-new-window hook (hooks/session-enter.sh):
# the default shell window this creation opened is replaced in place with a
# `distrobox enter <space>` pane. Requires the hook to be loaded
# (tuios restart-server from the host after changing [hooks]).

log "=== done"
echo "session '$sname' in space '$space' ready (distrobox: $space)"
