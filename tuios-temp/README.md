# TUIOS Configuration for Apparatus OS

Host-only tuios configuration with distrobox integration via panes. The config exists **only on the host** (`~/.config/tuios/`, baked into the OS image at `/usr/share/apparatus/tuios/`); it is NOT synced to distroboxes by butler, and tuios is never started inside a distrobox. Tested on Apparatus OS (Fedora, Hyprland, kitty). Note: the box used during development ran tuios v0.8.5 — pin a current release (>= v0.13.x) at /usr/local/bin/tuios in the OS image.

## Architecture

```
Host (tuios daemon runs here, in kitty)
└── space "autops" (Customer = distrobox name)
    └── session "autops" (Piece of work)
        ├── workspace 1 → window: distrobox enter autops (shell)
        ├── workspace 2 → window: distrobox enter autops (nvim)
        └── workspace 3 → window: distrobox enter autops (agent)
```

- **tuios daemon runs on the HOST** — tuios is never started inside a distrobox; boxes are only entered via panes (`distrobox enter <name>` as the pane process). The shared socket exists so panes can talk to the daemon, not so boxes can start sessions.
- **Space = Customer** (maps to distrobox name)
- **Session = piece of work** in that customer's space
- **Workspace = aspect** of the work (edit, serve, agents, logs)
- **Window = single pane** that runs `distrobox enter <name>`
- Shared socket via `~/.local/share/tuios` so pane processes (incl. inside distroboxes) can talk to the host daemon

## Files

```
tuios-temp/
├── README.md                  # This file
└── tuios/
    ├── config.toml            # Main tuios configuration
    ├── hooks/
    │   ├── detect-distrobox.sh    # Helper: detect which distrobox a pane is in
    │   ├── project-launcher.sh     # prefix+l: fzf picker → create/switch session in space
    │   ├── smart-split.sh          # prefix+- / prefix+| / prefix+\: directional split into same distrobox
    │   └── smart-newwindow.sh      # prefix+c: new window re-enters workspace's distrobox
    └── themes/                # Empty — uses host terminal colors
```

## Installation

```bash
# 1. Install tuios at /usr/local/bin/tuios (done by the OS image) and jq:
sudo dnf install jq          # fzf optional (project launcher picker)
# 2. On the HOST only, copy config into place (done at image build/first boot):
cp -r tuios-temp/tuios ~/.config/tuios
chmod +x ~/.config/tuios/hooks/*.sh
# 3. Hooks self-resolve the tuios binary (TUIOS_BIN: /usr/local/bin/tuios,
#    then $HOME/.local/bin/tuios) and the user home (HOME, else getent) —
#    no per-machine edits needed.
# 4. Apply config (from outside tuios):
tuios config apply
```

## Keybindings

| Key | Action |
|-----|--------|
| `ctrl+b` | Leader (prefix) key |
| `prefix+l` | Project launcher — fzf picker to select customer, creates/switches session in their space |
| `prefix+alt+n` | New session in a space — prompts for name + space (distrobox), first pane is `distrobox enter <space>` |
| `prefix+-` | Smart split: new pane **below** (same distrobox) |
| `prefix+\|` | Smart split: new pane **right** (same distrobox) |
| `prefix+\` | Smart split: new pane **right** (backslash, same distrobox) |
| `prefix+c` | Smart new window (re-enters current workspace's distrobox) |
| `prefix+s` | Session switcher (go-to, grouped by space) |
| `prefix+n` | New window (plain, in window mode) |
| `prefix+d` | Detach |
| `prefix+q` | Quit menu |
| `alt+1..9` | Switch workspace |
| `alt+shift+1..9` | Move window to workspace |
| `alt+shift+n` / `alt+shift+p` | Next / previous session |

## Critical configuration details (learned by testing)

### 1. Grants — hooks need `admin`

```toml
[agents.permissions]
mode = "strict"
grants = ["read", "write", "fan", "admin"]  # admin REQUIRED for hooks
```

Without `admin`, hooks fail with "needs the admin grant" when running `new`, `new-window`, `ls`, `switch-session`, `set-session-space`. After changing: `tuios config apply` from **outside** tuios.

### 2. Freeing keys from built-in actions

Setting `prefix_split_vertical = []` does NOT free the key. Use:

```bash
tuios keybinds free '|'
tuios keybinds free '\'
tuios keybinds free '-'
```

Then your `[[keybindings.command]]` entries can claim those keys.

### 3. TOML backslash escaping

In single-quoted TOML strings (literal strings), backslash is literal:
- ✅ `key = 'prefix+\'` — one backslash
- ❌ `key = 'prefix+\\'` — two backslashes (wrong)

### 4. Use `split-window` not `new-window` for directional splits

`split-window <direction> -- <command>` respects direction AND runs a command:

```bash
# Good: respects direction, runs distrobox enter directly
tuios split-window vertical -s wharf -- distrobox enter autops

# Bad: ignores direction when space is tight (follows BSP scheme)
tuios new-window wharf -s wharf -- distrobox enter autops
```

### 5. Use `switch-session` not `attach` from inside tuios

- `attach` from a pane → **nested tuios window** (bad)
- `switch-session` from a pane → switches current client in place (good)

### 6. Sessionizer pattern for creating sessions

```bash
tuios switch-session --create wharf       # create + switch in one step
tuios set-session-space autops -s wharf    # file under space
tuios new-window wharf -s wharf -- distrobox enter autops
```

Note: `switch-session --create` (like `new --detach`) still creates one default shell window. The project-launcher closes it after creating the distrobox window.

### 7. Environment variables

Available in command keys / hooks:
- `TUIOS_SESSION` — current session name ✅
- `TUIOS_ACTIVE_PANE_ID` — focused pane ID ✅
- `TUIOS_ACTIVE_PANE_CWD` — focused pane's cwd ✅
- `TUIOS_SPACE` — ❌ **DOES NOT EXIST** — get space via `tuios ls --json | jq`

### 8. PATH is minimal in hooks

Both `[hooks]` and `[[keybindings.command]]` run with minimal PATH (no `~/.local/bin`). Always use absolute path to tuios binary in hooks.

### 9. Don't pass `--cwd` with `distrobox enter`

`distrobox enter <name>` handles home/cwd automatically. Passing `--cwd` is unnecessary.

### 10. PTS collision (known upstream bug, NOT fixed in v0.13.3)

Host ptys and container ptys can have the same minor number, causing false "You are inside session X" errors. Workaround: set `startup.session = "main"` so plain `tuios` is a named attach.

### 11. Sidebar files section

To hide the file browser from the rail:

```toml
[appearance.sidebar]
sections = "sessions,terminals,agents"   # omit "files"
```

### 12. Stop the daemon

```bash
tuios kill-server    # correct
# NOT: tuios daemon kill  (errors)
```

## Distrobox detection

The `detect-distrobox.sh` helper uses 4 methods (in order):

1. **Space name** — if `tuios ls --json` shows the session's space matches a distrobox dir
2. **Session name** — if the session name matches a distrobox dir
3. **Process tree** — `CONTAINER_ID` from `podman exec` argv in the pane's process subtree (most reliable, works for shared-home boxes)
4. **CWD pattern** — `~/distrobox-homes/<name>` in the pane's cwd (fallback only; direct-exec'd panes don't emit OSC 7 so cwd may be stale)

## Debugging

Hooks write debug logs to `/tmp/`:
- `/tmp/tuios-project-launcher-debug.log`
- `/tmp/tuios-smart-split-debug.log`
- `/tmp/tuios-smart-newwindow-debug.log`

```bash
tail -f /tmp/tuios-*-debug.log
tuios keybinds doctor    # check for conflicts
tuios keybinds list      # see all bindings
tuios ls --json | jq     # inspect sessions/spaces
```

## Known upstream issues (tuios v0.13.3)

See `ISSUES.md` in the apparatus repo. Main one: PTS collision causing false nested-attach detection between host and container ptys.

## Testing

See `TEST_CHECKLIST.md` in `~/.config/tuios/` for the full test checklist used during development.
