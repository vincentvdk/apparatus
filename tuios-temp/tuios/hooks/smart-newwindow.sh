#!/bin/bash
# smart-newwindow.sh - Smart new window for Apparatus distrobox integration
# ==================================================================================
# This hook creates a new window in the current session's distrobox.
# It's bound to prefix+c in config.toml.
#
# How it works:
# 1. Gets the current session and space
# 2. If the session is in a space that matches a distrobox, creates a new
#    window that enters that distrobox
# 3. Otherwise, tries to detect from the current pane's distrobox
# 4. Falls back to plain new window
#
# Note: We don't pass --cwd because distrobox enter handles the home
# directory and cwd automatically based on the distrobox configuration.
#
# Environment variables:
# - TUIOS_SESSION: The current session name
# - TUIOS_SPACE: The current space name
# - TUIOS_ACTIVE_PANE_ID: The current pane ID
# - TUIOS_ACTIVE_PANE_CWD: The current pane's cwd

set -o pipefail

# Configuration
TUIOS_BIN="/home/vincent/.local/bin/tuios"
DISTROBOX_HOMES="/home/vincent/distrobox-homes"

# Debug logging
DEBUG_LOG="/tmp/tuios-smart-newwindow-debug.log"
log() {
    printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$$" "$1" >> "$DEBUG_LOG"
}

# Source the detection helper
source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"

# Get environment variables
session="${TUIOS_SESSION:-main}"
# TUIOS_SPACE is not reliably set, so we query it from the daemon
space=$(get_current_space "$session")
[ -z "$space" ] && space="${TUIOS_SPACE:-}"
pane_id="${TUIOS_ACTIVE_PANE_ID:-}"
cwd="${TUIOS_ACTIVE_PANE_CWD:-}"

log "=== smart-newwindow fired ==="
log "session=$session space=$space pane_id=$pane_id cwd=$cwd"

# Build session flag
sflag=(-s "$session")

# Try to determine the distrobox name
name=""

# Method 1: If we're in a space that matches a distrobox, use that
if [ -n "$space" ] && is_distrobox "$space"; then
    name="$space"
    log "Method 1: Space '$space' is a distrobox"
fi

# Method 2: If the session name matches a distrobox, use that
if [ -z "$name" ] && is_distrobox "$session"; then
    name="$session"
    log "Method 2: Session '$session' is a distrobox"
fi

# Method 3: Detect from current pane's process tree
if [ -z "$name" ] && [ -n "$pane_id" ]; then
    name=$(detect_container_id "$pane_id")
    if [ -n "$name" ] && is_distrobox "$name"; then
        log "Method 3: Detected distrobox '$name' from pane process tree"
    fi
fi

# Method 4: Detect from current pane's cwd
if [ -z "$name" ] && [ -n "$cwd" ]; then
    name=$(detect_distrobox_from_cwd "$cwd")
    if [ -n "$name" ] && is_distrobox "$name"; then
        log "Method 4: Detected distrobox '$name' from pane cwd"
    fi
fi

log "Final distrobox name: [$name]"

if [ -n "$name" ]; then
    log "Creating new window in distrobox: $name"
    
    # Note: We don't pass --cwd because distrobox enter handles the home
    # directory and cwd automatically. The distrobox configuration manages
    # where the user lands when entering the container.
    
    # Create a new window that enters the distrobox directly
    log "Running: $TUIOS_BIN new-window $name ${sflag[*]} -- distrobox enter $name"
    
    out=$("$TUIOS_BIN" new-window "$name" "${sflag[@]}" -- distrobox enter "$name" 2>&1)
    log "new-window output: $out"
else
    log "No distrobox detected, creating plain window"
    
    # Fall back to plain new window
    out=$("$TUIOS_BIN" new-window "${sflag[@]}" 2>&1)
    log "plain new-window output: $out"
fi

log "=== smart-newwindow done ==="
