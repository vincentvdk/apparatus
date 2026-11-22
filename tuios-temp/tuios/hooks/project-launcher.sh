#!/bin/bash
# project-launcher.sh - Launch or switch to a customer workspace
# ================================================================
# This hook provides an interactive picker (fzf) to select a customer
# (distrobox) and launch or switch to their session within the
# customer's space.
#
# Apparatus model:
# - Space = Customer (e.g., "autops", "vo")
# - Session = Piece of work (e.g., "wharf" for customer "autops")
# - Workspace = Aspect of work (e.g., "edit", "serve", "agents")
# - Window = Single pane (shell, editor, agent)
#
# Uses the sessionizer pattern: switch-session --create makes the
# session and switches to it in one step, no nested tuios, no
# default shell window to clean up.
#
# Environment variables:
# - TUIOS_SESSION: The current session name

set -o pipefail

# Configuration
TUIOS_BIN="/home/vincent/.local/bin/tuios"
DISTROBOX_HOMES="/home/vincent/distrobox-homes"

# Debug logging
DEBUG_LOG="/tmp/tuios-project-launcher-debug.log"
log() {
    printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$$" "$1" >> "$DEBUG_LOG"
}

# Source the detection helper
source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"

session="${TUIOS_SESSION:-main}"
log "=== project-launcher fired ==="
log "session=$session"

# List all distroboxes (directories in DISTROBOX_HOMES)
mapfile -t customers < <(ls "$DISTROBOX_HOMES" 2>/dev/null | sort)

if [ ${#customers[@]} -eq 0 ]; then
    echo "No customers found in $DISTROBOX_HOMES"
    echo "Create a distrobox first with: distrobox create <name>"
    read -r -p "Press Enter to close..." _
    exit 1
fi

log "Found customers: ${customers[*]}"

# Use fzf for a fuzzy-searchable picker if available, fall back to numbered menu
FZF_BIN=""
for path in "$HOME/.local/bin/fzf" /usr/bin/fzf /usr/local/bin/fzf /home/vincent/distrobox-homes/vtech/.fzf/bin/fzf; do
    if [ -x "$path" ]; then
        FZF_BIN="$path"
        break
    fi
done

if [ -n "$FZF_BIN" ]; then
    customer=$(printf '%s\n' "${customers[@]}" | "$FZF_BIN" \
        --prompt="Select customer (space) > " \
        --height=40% \
        --layout=reverse \
        --border=rounded \
        --header="Switch to or create a customer workspace")
    if [ -z "$customer" ]; then
        log "User quit (fzf)"
        exit 0
    fi
    log "Selected customer via fzf: $customer"
else
    # Fallback: numbered menu
    echo "Select a customer (Space):"
    echo "-------------------"
    i=1
    for c in "${customers[@]}"; do
        echo "  $i) $c"
        ((i++))
    done
    echo "  q) quit"
    echo ""
    read -r -p "Enter number (or q to quit): " choice
    if [ "$choice" = "q" ] || [ -z "$choice" ]; then
        log "User quit"
        exit 0
    fi
    if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#customers[@]} ]; then
        echo "Invalid choice: $choice"
        read -r -p "Press Enter to close..." _
        exit 1
    fi
    customer="${customers[$((choice-1))]}"
    log "Selected customer: $customer (choice=$choice)"
fi

# Check if this customer already has a session
log "Checking for existing session for $customer"
session_json=$("$TUIOS_BIN" ls --json 2>&1)
log "Sessions JSON: $session_json"

existing_session=$(printf '%s' "$session_json" | jq -r --arg c "$customer" \
    '.sessions[] | select(.name==$c) | .name' | head -1)

if [ -n "$existing_session" ]; then
    log "Session '$existing_session' exists, checking space"
    existing_space=$(printf '%s' "$session_json" | jq -r --arg c "$customer" \
        '.sessions[] | select(.name==$c) | .space // empty' | head -1)
    # File under space if not already
    if [ "$existing_space" != "$customer" ]; then
        log "Filing session '$existing_session' under space '$customer'"
        "$TUIOS_BIN" set-session-space "$customer" -s "$existing_session" 2>&1
    fi
    log "Switching to existing session: $existing_session"
    "$TUIOS_BIN" switch-session "$existing_session"
    exit 0
fi

# New session: use sessionizer pattern - create + switch in one step
log "Creating new session '$customer' (sessionizer pattern)"

# Step 1: Create + switch in one command
# Note: switch-session --create still creates a default shell window even with
# open_default_window=false; we close it in step 3b
out=$("$TUIOS_BIN" switch-session --create "$customer" 2>&1)
log "switch-session --create output: $out"

# Step 2: File the session under the customer's space
out=$("$TUIOS_BIN" set-session-space "$customer" -s "$customer" 2>&1)
log "set-session-space output: $out"

# Step 3: Create the distrobox window (direct exec, no shell flash)
log "Creating distrobox window in session '$customer'"
out=$("$TUIOS_BIN" new-window "$customer" -s "$customer" -- distrobox enter "$customer" 2>&1)
log "new-window output: $out"

# Step 3b: Close the default shell window that switch-session --create made
# The distrobox window is named "$customer"; close any window that isn't
windows_json=$("$TUIOS_BIN" list-windows -s "$customer" --json 2>&1)
log "Windows after creation: $windows_json"
default_window=$(printf '%s' "$windows_json" | jq -r --arg c "$customer" \
    '.windows[] | select(.name != $c) | .window_id' | head -1)
if [ -n "$default_window" ]; then
    log "Closing default window: $default_window"
    "$TUIOS_BIN" close-window "$default_window" -s "$customer" 2>&1
fi

log "=== project-launcher done ==="
