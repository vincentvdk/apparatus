#!/bin/bash
# detect-distrobox.sh - Helper to detect which distrobox a pane is in
# =================================================================
# This script is SOURCED (not executed) by other hooks.
# It provides functions to detect the distrobox container for a given pane.
#
# The source of truth for "which boxes exist" is `distrobox-list`, never the
# ~/distrobox-homes directory: a deleted box can leave its home dir behind,
# and a shared-home box has no dir at all.
#
# Detection methods for a pane (in order of preference):
# 1. CONTAINER_ID from podman exec argv in the pane's process tree
#    (works for both shared-home and custom-home distroboxes)
# 2. cwd pattern .../distrobox-homes/<name>, validated against distrobox-list
#
# Usage in other scripts:
#   source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"
#   name=$(detect_container_id "$pane_id")
#   list_distroboxes            # print all box names, one per line
#   is_distrobox "$name"        # exit 0 if a real distrobox

# Hooks run with a scrubbed environment (minimal PATH, often no HOME):
# resolve the user's home from the passwd database as a fallback.
APPARATUS_HOME="${HOME:-$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f6)}"

# Resolve the tuios binary (no `command -v` under the minimal PATH): prefer
# the fixed path baked into the Apparatus OS image, then the per-user location.
# Override with TUIOS_BIN in the environment.
TUIOS_BIN="${TUIOS_BIN:-}"
if [ -z "$TUIOS_BIN" ]; then
  for _c in /usr/local/bin/tuios "$APPARATUS_HOME/.local/bin/tuios" /usr/bin/tuios; do
    if [ -x "$_c" ]; then TUIOS_BIN="$_c"; break; fi
  done
fi

# Resolve the distrobox binaries the same way (the pane process is exec'd by
# the daemon, whose PATH is minimal). On the host they are /usr/bin/distrobox
# and /usr/bin/distrobox-list; when the daemon runs with a container mount
# namespace, the host root is visible at /run/host.
DISTROBOX_BIN="${DISTROBOX_BIN:-}"
if [ -z "$DISTROBOX_BIN" ]; then
  for _c in /usr/bin/distrobox /usr/local/bin/distrobox /run/host/usr/bin/distrobox "$APPARATUS_HOME/.local/bin/distrobox"; do
    if [ -x "$_c" ]; then DISTROBOX_BIN="$_c"; break; fi
  done
fi
DISTROBOX_LIST_BIN="${DISTROBOX_LIST_BIN:-}"
if [ -z "$DISTROBOX_LIST_BIN" ]; then
  for _c in /usr/bin/distrobox-list /usr/local/bin/distrobox-list /run/host/usr/bin/distrobox-list "$APPARATUS_HOME/.local/bin/distrobox-list"; do
    if [ -x "$_c" ]; then DISTROBOX_LIST_BIN="$_c"; break; fi
  done
fi

# list_distroboxes: print the name of every distrobox, one per line, sorted.
# Parses the NAME column of the `distrobox-list` table (pipe-delimited, header
# row first).
list_distroboxes() {
    if [ -n "$DISTROBOX_LIST_BIN" ]; then
        "$DISTROBOX_LIST_BIN" 2>/dev/null | awk -F'|' 'NR>1 {gsub(/^[ \t]+|[ \t]+$/, "", $2); if ($2 != "") print $2}' | sort
    elif [ -n "$DISTROBOX_BIN" ]; then
        "$DISTROBOX_BIN" list 2>/dev/null | awk -F'|' 'NR>1 {gsub(/^[ \t]+|[ \t]+$/, "", $2); if ($2 != "") print $2}' | sort
    fi
}

# is_distrobox <name>: exit 0 if <name> is a real distrobox (per distrobox-list)
is_distrobox() {
    local name="$1"
    [ -z "$name" ] && return 1
    list_distroboxes | grep -qxF "$name"
}

# detect_container_id <pane_id>
# Uses the pane's process tree to find CONTAINER_ID from podman exec argv.
# This is the most reliable method as it works for both shared-home and
# custom-home distroboxes.
#
# How it works:
# - Gets the shell PGID for the pane from tuios
# - Looks at the process tree (shell, children, grandchildren)
# - Finds a process with '--env=CONTAINER_ID=<name>' in its cmdline
# - Returns the container name
#
# Performance: Only checks a few processes (shell + immediate children),
# not the entire system process table.
detect_container_id() {
    local pane_id="$1"
    local shell_pgid

    # Get the shell PGID for this pane from tuios
    shell_pgid=$("$TUIOS_BIN" get-window "$pane_id" --json 2>/dev/null | jq -r '.shell_pgid // empty')
    [ -z "$shell_pgid" ] && return 1

    # Get direct children of the shell
    local children
    children=$(ps -o pid= --ppid "$shell_pgid" 2>/dev/null)

    # Get grandchildren
    local grandchildren=""
    local c
    for c in $children; do
        grandchildren+=" $(ps -o pid= --ppid "$c" 2>/dev/null)"
    done

    # Check shell, children, and grandchildren for CONTAINER_ID
    local pid cid
    for pid in "$shell_pgid" $children $grandchildren; do
        # Read cmdline from /proc (null-delimited)
        cid=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -oP -- '--env=CONTAINER_ID=\K[^\s]+' | head -1)
        if [ -n "$cid" ]; then
            printf '%s' "$cid"
            return 0
        fi
    done

    return 1
}

# detect_distrobox_from_cwd <cwd>
# Fallback: extract a candidate name from the .../distrobox-homes/<name> cwd
# pattern (only custom-home boxes match) and validate it against distrobox-list.
detect_distrobox_from_cwd() {
    local cwd="$1"
    local name
    name=$(printf '%s' "$cwd" | sed -n 's#.*/distrobox-homes/\([^/]*\).*#\1#p')
    if [ -n "$name" ] && is_distrobox "$name"; then
        printf '%s' "$name"
        return 0
    fi
    return 1
}

# detect_distrobox <pane_id> <cwd>
# Main detection function. Tries container_id first, then falls back to cwd.
detect_distrobox() {
    local pane_id="$1"
    local cwd="$2"

    local name
    name=$(detect_container_id "$pane_id")
    if [ -n "$name" ]; then
        printf '%s' "$name"
        return 0
    fi

    name=$(detect_distrobox_from_cwd "$cwd")
    if [ -n "$name" ]; then
        printf '%s' "$name"
        return 0
    fi

    return 1
}

# get_current_space <session>
# Get the space for the current session from tuios ls --json
# (TUIOS_SPACE env var is not always set, so we query the daemon instead)
get_current_space() {
    local session="${1:-}"
    local result

    if [ -n "$session" ]; then
        result=$("$TUIOS_BIN" ls --json 2>/dev/null | jq -r --arg s "$session" '(.sessions? // .)[] | select(.name==$s) | .space // empty' 2>/dev/null)
    else
        result=$("$TUIOS_BIN" ls --json 2>/dev/null | jq -r '(.sessions? // .)[] | select(.name==env.TUIOS_SESSION) | .space // empty' 2>/dev/null)
    fi

    printf '%s' "$result"
}
