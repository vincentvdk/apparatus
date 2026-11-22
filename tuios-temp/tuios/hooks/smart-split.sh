#!/bin/bash
# smart-split.sh - Smart split for Apparatus distrobox integration
# ================================================================
# This hook creates a new pane in the same distrobox as the current pane.
# It's bound to prefix+- (horizontal) and prefix+| (vertical) via
# [[keybindings.command]] in config.toml.
#
# How it works:
# 1. Detects the current pane's distrobox using multiple methods
# 2. If in a distrobox, creates a new pane with `distrobox enter <name>`
# 3. If not in a distrobox, falls back to normal split
#
# The new pane is created with:
# - The same distrobox
# - Direct exec (no shell flash, no echoed commands)
#
# Note: We don't pass --cwd because distrobox enter handles the home
# directory and cwd automatically based on the distrobox configuration.
# The distrobox will start in its configured home directory.
#
# Environment variables available:
# - TUIOS_ACTIVE_PANE_ID: The pane being split from
# - TUIOS_ACTIVE_PANE_CWD: The cwd of the pane being split from
# - TUIOS_SESSION: The current session name
# - TUIOS_SPACE: The current space name
# - TUIOS_WINDOW_ID: The window ID (for the new pane)
#
# Usage:
#   smart-split.sh [horizontal|vertical]

set -o pipefail

# Configuration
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

# Debug logging
DEBUG_LOG="/tmp/tuios-smart-split-debug.log"
log() {
    printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$$" "$1" >> "$DEBUG_LOG"
}

# Source the detection helper
source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"

# Get parameters
direction="${1:-vertical}"

# Get environment variables
pane_id="${TUIOS_ACTIVE_PANE_ID:-}"
cwd="${TUIOS_ACTIVE_PANE_CWD:-}"
session="${TUIOS_SESSION:-}"
# TUIOS_SPACE is not reliably set, so we query it from the daemon
space=$(get_current_space "$session")
[ -z "$space" ] && space="${TUIOS_SPACE:-}"
window_id="${TUIOS_WINDOW_ID:-}"

log "=== smart-split fired ==="
log "direction=$direction pane_id=$pane_id cwd=$cwd session=$session space=$space window_id=$window_id"

# Detect the distrobox using multiple methods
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

# Method 3: Detect from the pane's process tree (most reliable)
if [ -z "$name" ] && [ -n "$pane_id" ]; then
    name=$(detect_container_id "$pane_id")
    if [ -n "$name" ] && is_distrobox "$name"; then
        log "Method 3: Detected distrobox '$name' from pane process tree"
    fi
fi

# Method 4: Fall back to cwd detection
if [ -z "$name" ] && [ -n "$cwd" ]; then
    name=$(detect_distrobox_from_cwd "$cwd")
    if [ -n "$name" ] && is_distrobox "$name"; then
        log "Method 4: Detected distrobox '$name' from pane cwd"
    fi
fi

log "Final distrobox name: [$name]"

# Build session flag
sflag=()
if [ -n "$session" ]; then
    sflag=(-s "$session")
fi

# If we detected a distrobox, use split-window with direction + command
# split-window supports both direction AND a command to run directly,
# so the new pane goes in the requested direction AND enters the distrobox.
# Note: We don't pass --cwd because distrobox enter handles it automatically
if [ -n "$name" ]; then
    log "Creating split in direction '$direction' with distrobox enter $name"
    
    # split-window <direction> [command...] - direction is respected!
    # horizontal = new pane below, vertical = new pane to the right
    cmd_args=("$TUIOS_BIN" split-window "$direction" "${sflag[@]}" --name "$name" -- "$DISTROBOX_BIN" "enter" "$name")
    log "Running: ${cmd_args[*]}"
    
    out=$("${cmd_args[@]}" 2>&1)
    log "split-window output: $out"
    log "split-window exit code: $?"
else
    # No distrobox detected, use normal split
    log "No distrobox detected, using normal split"
    
    cmd_args=("$TUIOS_BIN" split-window "$direction" "${sflag[@]}")
    log "Running: ${cmd_args[*]}"
    
    out=$("${cmd_args[@]}" 2>&1)
    log "split-window output: $out"
    log "split-window exit code: $?"
fi

log "=== smart-split done ==="
