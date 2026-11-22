#!/bin/bash
# detect-distrobox.sh - Helper to detect which distrobox a pane is in
# =================================================================
# This script is SOURCED (not executed) by other hooks.
# It provides functions to detect the distrobox container for a given pane.
#
# Detection methods (in order of preference):
# 1. Check CONTAINER_ID from podman exec argv in the pane's process tree
#    (works for both shared-home and custom-home distroboxes)
# 2. Fall back to cwd pattern matching (~/.config/tuios/hooks/.../distrobox-homes/<name>)
#
# Usage in other scripts:
#   source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"
#   name=$(detect_container_id "$pane_id")
#   # or
#   name=$(detect_distrobox_from_cwd "$cwd")

# Absolute path to tuios binary (hooks run with minimal PATH)
TUIOS_BIN="/home/vincent/.local/bin/tuios"

# Home directory where distrobox homes are stored
DISTROBOX_HOMES="/home/vincent/distrobox-homes"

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
# Falls back to detecting distrobox from the pane's current working directory.
# This only works for distroboxes with dedicated home directories
# (custom-home boxes), not shared-home boxes.
#
# Pattern: /home/vincent/distrobox-homes/<name>/...
detect_distrobox_from_cwd() {
    local cwd="$1"
    
    # Extract the distrobox name from the cwd path
    local name
    name=$(printf '%s' "$cwd" | sed -n 's#.*/distrobox-homes/\([^/]*\).*:\?#\1#p')
    
    if [ -n "$name" ] && [ -d "$DISTROBOX_HOMES/$name" ]; then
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
    
    # Try process tree detection first
    local name
    name=$(detect_container_id "$pane_id")
    if [ -n "$name" ]; then
        printf '%s' "$name"
        return 0
    fi
    
    # Fall back to cwd detection
    name=$(detect_distrobox_from_cwd "$cwd")
    if [ -n "$name" ]; then
        printf '%s' "$name"
        return 0
    fi
    
    return 1
}

# is_distrobox <name>
# Check if a given name is a valid distrobox
is_distrobox() {
    local name="$1"
    
    # Check if it's a directory in distrobox-homes
    if [ -d "$DISTROBOX_HOMES/$name" ]; then
        return 0
    fi
    
    # Could also check `distrobox list` but that's slower
    # For now, just check the directory
    return 1
}

# get_distrobox_home <name>
# Get the home directory for a distrobox
get_distrobox_home() {
    local name="$1"
    printf '%s' "$DISTROBOX_HOMES/$name"
}

# get_current_space <session>
# Get the space for the current session from tuios ls --json
# (TUIOS_SPACE env var is not always set, so we query the daemon instead)
get_current_space() {
    local session="${1:-}"
    local result
    
    if [ -n "$session" ]; then
        result=$("$TUIOS_BIN" ls --json 2>/dev/null | jq -r --arg s "$session" '.sessions[] | select(.name==$s) | .space // empty' 2>/dev/null)
    else
        result=$("$TUIOS_BIN" ls --json 2>/dev/null | jq -r '.sessions[] | select(.name==env.TUIOS_SESSION) | .space // empty' 2>/dev/null)
    fi
    
    printf '%s' "$result"
}
