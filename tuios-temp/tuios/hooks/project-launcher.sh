#!/bin/bash
# project-launcher.sh - Launch or switch to a piece of work (session)
# =====================================================================
# Bound to prefix+l as a popup ([[keybindings.command]] in config.toml).
#
# Apparatus model:
# - Space = Customer (e.g. "autops"; maps to the distrobox name)
# - Session = Piece of work (e.g. "wharf" for customer "autops")
# - Workspace = Aspect of work (e.g. "edit", "serve", "agents")
# - Window = Single pane (runs `distrobox enter <customer>`)
#
# Picker (fzf if available, numbered menu fallback):
#   - existing sessions:  "session <name> (space: <space>)"
#   - customers:          "customer <name>"  -> open/create the customer's
#                         default session (named after the customer)
#   - type any other name -> new piece of work; a second picker asks which
#                         customer (space) it belongs to
#
# New sessions use the sessionizer pattern: switch-session --create makes the
# session and switches to it in one step (no nested tuios), the distrobox
# window is direct-exec'd, and the default shell window is closed.
#
# Environment variables (set by tuios for command keys):
# - TUIOS_SESSION: the current session name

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
DEBUG_LOG="/tmp/tuios-project-launcher-debug.log"
log() {
    printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$$" "$1" >> "$DEBUG_LOG"
}

# Source the detection helper
source "$(dirname "${BASH_SOURCE[0]}")/detect-distrobox.sh"

session="${TUIOS_SESSION:-main}"
log "=== project-launcher fired ==="
log "session=$session HOME=[$HOME] APPARATUS_HOME=[$APPARATUS_HOME] TUIOS_BIN=[$TUIOS_BIN] DISTROBOX_LIST_BIN=[$DISTROBOX_LIST_BIN]"

# List all customers: the real distroboxes from distrobox-list (never the
# ~/distrobox-homes dir - stale dirs and shared-home boxes would skew it)
mapfile -t customers < <(list_distroboxes)

if [ ${#customers[@]} -eq 0 ]; then
    log "distrobox-list returned no boxes"
    echo "No distroboxes found (distrobox-list is empty)"
    echo "Create a distrobox first with: distrobox create <name>"
    read -r -p "Press Enter to close..." _
    exit 1
fi

log "Found customers: ${customers[*]}"

# fzf for a fuzzy-searchable picker if available, fall back to numbered menu
FZF_BIN=""
for path in "$APPARATUS_HOME/.local/bin/fzf" /usr/bin/fzf /usr/local/bin/fzf; do
    if [ -x "$path" ]; then
        FZF_BIN="$path"
        break
    fi
done

# Build picker entries as: <pretty label> TAB kind TAB name TAB space.
# fzf shows only the first field (--with-nth=1) but returns the whole line,
# so the kind stays available for parsing without showing as a column.
#   sessions:  "wharf (autops)"      kind=session  name=wharf  space=autops
#   customers: "autops"              kind=customer name=autops
sessions_json=$("$TUIOS_BIN" ls --json 2>&1)
log "Sessions JSON: $sessions_json"
mapfile -t entries < <(printf '%s' "$sessions_json" | jq -r '(.sessions? // .)[] | "\(.name) (\(.space // "no space"))\tsession\t\(.name)\t\(.space // "")"' 2>/dev/null)
for c in "${customers[@]}"; do
    # A customer whose session already exists (same name) is covered by the
    # session entry - skip its customer row so names don't show twice
    if printf '%s' "$sessions_json" | jq -e --arg c "$c" '(.sessions? // .)[] | select(.name == $c) | .name' >/dev/null 2>&1; then
        continue
    fi
    entries+=("$c	customer	$c	")
done

pick_fzf() {
    # --print-query: line 1 is the typed query, line 2 the selection (if any)
    printf '%s\n' "${entries[@]}" | "$FZF_BIN" \
        --print-query \
        --delimiter='\t' \
        --with-nth=1 \
        --prompt="$1" \
        --height=40% \
        --layout=reverse \
        --border=rounded \
        --header="$2"
}

pick_menu() {
    # Numbered fallback menu; echoes the chosen entry line
    echo "$2"
    echo "-------------------"
    i=1
    for e in "${entries[@]}"; do
        echo "  $i) ${e%%$'\t'*}"   # pretty label is the first field
        ((i++))
    done
    echo "  t) type a new work name"
    echo "  q) quit"
    echo ""
    read -r -p "Enter number, t, or q: " choice
    case "$choice" in
        q|"") return 1 ;;
        t)  read -r -p "New work name: " newname; printf 'new: %s\tnew\t%s\t\n' "$newname" "$newname"; return 0 ;;
    esac
    if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#entries[@]} ]; then
        echo "Invalid choice: $choice"
        return 1
    fi
    printf '%s\n' "${entries[$((choice-1))]}"
}

if [ -n "$FZF_BIN" ]; then
    pick_out=$(pick_fzf "space (distrobox) > " "Sessions and spaces (distroboxes); type a new session name to create one")
    query=$(printf '%s\n' "$pick_out" | head -1)
    sel=$(printf '%s\n' "$pick_out" | tail -1)
    if [ -n "$sel" ] && printf '%s\n' "${entries[@]}" | grep -qxF "$sel"; then
        pick="$sel"
    else
        pick=$(printf 'new: %s\tnew\t%s\t\n' "$query" "$query")
    fi
    log "fzf query=[$query] pick=[$pick]"
else
    pick=$(pick_menu) || { log "User quit"; exit 0; }
    log "menu pick=[$pick]"
fi

# Parse the full entry line: pretty TAB kind TAB name TAB space
rest="${pick#*$'\t'}"; kind="${rest%%$'\t'*}"; rest="${rest#*$'\t'}"; name="${rest%%$'\t'*}"; space="${rest#*$'\t'}"

# Validate a free-typed new name against tuios session name rules
if [ "$kind" = new ]; then
    # Empty query + Enter = user changed their mind: close quietly, no error
    if [ -z "$name" ]; then
        log "Empty query, closing"
        exit 0
    fi
    if ! [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
        echo "Invalid name '$name' (use letters, digits, . _ -; no spaces or slashes)"
        read -r -p "Press Enter to close..." _
        exit 1
    fi
    # Second picker: which customer (space) does this work belong to?
    space_entries=()
    for c in "${customers[@]}"; do space_entries+=("$c"); done
    if [ -n "$FZF_BIN" ]; then
        space=$(printf '%s\n' "${space_entries[@]}" | "$FZF_BIN" \
            --prompt="customer (space) for '$name' > " --height=40% --layout=reverse --border=rounded)
    else
        echo "Customer (space) for '$name':"
        i=1; for c in "${customers[@]}"; do echo "  $i) $c"; ((i++)); done
        read -r -p "Enter number: " ch
        space="${customers[$((ch-1))]}"
    fi
    [ -z "$space" ] && { log "No space chosen, abort"; exit 0; }
    kind=session; log "New work '$name' in space '$space'"
fi

# create_or_switch <session-name> <customer-space>
create_or_switch() {
    local sname="$1" cspace="$2"
    local existing
    existing=$("$TUIOS_BIN" ls --json 2>/dev/null | jq -r --arg s "$sname" '(.sessions? // .)[] | select(.name==$s) | .name' | head -1)
    if [ -n "$existing" ]; then
        log "Session '$sname' exists, ensuring space '$cspace' and switching"
        cur_space=$("$TUIOS_BIN" ls --json 2>/dev/null | jq -r --arg s "$sname" '(.sessions? // .)[] | select(.name==$s) | .space // empty' | head -1)
        [ "$cur_space" != "$cspace" ] && "$TUIOS_BIN" set-session-space "$cspace" -s "$sname" 2>&1
        "$TUIOS_BIN" switch-session "$sname"
        return 0
    fi
    # Create DETACHED with the space in one step: `tuios new --space --detach`
    # files the session under the space at creation (before the first window
    # exists), so the after-new-window hook (session-enter.sh) sees the space
    # and replaces the default shell pane with `distrobox enter <space>`.
    # Then switch this client to the session. (`tuios new` WITHOUT --detach
    # would attach from inside a pane and hit the nested-attach guard.)
    # Do NOT create the box window here too - that races the hook (2 windows).
    log "Creating new session '$sname' in space '$cspace'"
    out=$("$TUIOS_BIN" new "$sname" --space "$cspace" --detach 2>&1)
    log "new output: $out"
    sleep 0.5   # let the after-new-window hook swap in the distrobox pane
    out=$("$TUIOS_BIN" switch-session "$sname" 2>&1)
    log "switch-session output: $out"
}

case "$kind" in
    session)
        # Existing session, or new work name: file under its space (customer)
        [ -z "$space" ] && space="$name"   # default: space = session name
        create_or_switch "$name" "$space"
        ;;
    customer)
        create_or_switch "$name" "$name"
        ;;
    *)
        echo "Unknown pick: $pick"
        read -r -p "Press Enter to close..." _
        exit 1
        ;;
esac

log "=== project-launcher done ==="
