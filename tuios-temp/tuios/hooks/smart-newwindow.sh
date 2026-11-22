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
    log "Running: $TUIOS_BIN new-window $name ${sflag[*]} -- "$DISTROBOX_BIN" enter $name"
    
    out=$("$TUIOS_BIN" new-window "$name" "${sflag[@]}" -- "$DISTROBOX_BIN" enter "$name" 2>&1)
    log "new-window output: $out"
else
    log "No distrobox detected, creating plain window"
    
    # Fall back to plain new window
    out=$("$TUIOS_BIN" new-window "${sflag[@]}" 2>&1)
    log "plain new-window output: $out"
fi

log "=== smart-newwindow done ==="
