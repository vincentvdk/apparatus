# TUIOS — Terminal Multiplexer

Apparatus uses [tuios](https://tuios.dev) as its terminal multiplexer, running inside kitty on the host. A shared daemon holds all sessions, so host and every distrobox see and can attach to the same sessions. TUIOS combines with distroboxes so that each piece of work runs inside the right container without typing `distrobox enter` by hand.

## Concept model

TUIOS organizes work in four levels. In Apparatus they map to:

| tuios level | Apparatus meaning | Example |
|---|---|---|
| **Space** (groups sessions in the rail and `tuios ls`) | Customer | `autops` |
| **Session** | A piece of work, created together with its distrobox | `wharf` (space `autops`, runs in the `autops` distrobox) |
| **Workspace** (max 9 per session) | An aspect of that work | `edit`, `serve`, `agents`, `logs` |
| **Window** | A single pane | a shell, an editor, an agent |

```
daemon (shared by host + all distroboxes)
└── space "autops"
    └── session "wharf"            ← first window execs: distrobox enter autops
        ├── workspace 1 "edit"     → windows: nvim, shell
        ├── workspace 2 "serve"    → windows: dev server
        └── workspace 3 "agents"   → windows: coding agents
```

Key properties:

- **Sessions survive detach and terminal close** (daemon-backed), and can be attached from several terminals at once — including from inside a distrobox, since the daemon socket is shared via the home directory.
- **A session is not tied to a location.** Start tuios on the host; sessions are daemon-global.
- **Distrobox = environment, session = work.** A piece of work can use several distroboxes as several sessions under one customer space, expanding the old "one distrobox per project" rule.

## Starting tuios

```bash
# In a fresh terminal on the host (opened from the desktop, not from inside tuios):
tuios                 # attaches to startup.session ("main"), creating it if needed
tuios attach wharf    # attach a specific session
tuios new wharf       # create + attach a new session
tuios ls              # list sessions (grouped by space)
tuios kill-server     # stop the daemon (NOT "tuios daemon kill")
```

Set a deterministic default in `~/.config/tuios/config.toml`:

```toml
[startup]
session = "main"      # plain `tuios` always lands here, not in the last-touched session
daemon = true
open_default_window = false   # don't auto-open a shell when a session starts empty
```

> **Note:** `open_default_window = false` only affects bare `tuios` attach. `tuios new --detach` **always** creates one initial window regardless of this setting.

### "You are inside session …" error

Plain `tuios` is refused when the daemon thinks the current shell is already inside a tuios session:

```
ERROR
You are inside session "DISTRO-VTECH". Other sessions: HOST. To show one of them in this pane, run 'tuios attach NAME'. To start a new session, run 'tuios new NAME'.
```

The daemon detects "inside" from the process ancestry, the controlling tty, or pane env vars — **not** from hostname or `env` output. Two cases:

1. You really are in a pane of that session (e.g. a shell inside the box's tuios). Then use `tuios attach OTHER`, `tuios new NAME`, or switch sessions inside the TUI with `prefix+s` / `alt+shift+n` / `alt+shift+p` — never type plain `tuios` in a pane.
2. **False positive on the host** (known upstream issue, tracked in `ISSUES.md`, **NOT fixed in v0.13.3**): tuios compares raw pty device numbers (`tty_nr` from `/proc/<pid>/stat` field 7), which collide between the host's `/dev/pts` and a container's private devpts. A host terminal on `pts/3` can be misclassified as inside a session whose container pane also reports `pts/3`. Workarounds: `tuios attach main` (named attach to another session is allowed), `tuios attach --force`, `TUIOS_ALLOW_NESTED=1 tuios`, or setting `startup.session` so plain `tuios` is a named attach.

## Distrobox integration

### Creating a work session in a distrobox

There is no `new-session` verb and no `--command` flag on `tuios new`. Use the **sessionizer pattern** — `switch-session --create` makes and switches in one step, then add a distrobox window:

```bash
# Session "wharf" for customer autops, first window direct-exec'd into the autops box:
tuios switch-session --create wharf       # create + switch in one step (no nesting)
tuios set-session-space autops -s wharf    # file under the customer's space
tuios new-window wharf -s wharf -- distrobox enter autops   # direct exec, no shell
```

Note: **do not pass `--cwd`** — `distrobox enter` handles the home directory and cwd automatically based on the distrobox configuration.

In the TUI, the **project launcher** (`prefix+l`, hook `~/.config/tuios/hooks/project-launcher.sh`) does this interactively with an **fzf picker**: fuzzy-search a customer, it creates/switches to their session in their space, and spawns the first window inside their distrobox. If the work already exists, it just switches there — no duplicates.

### Splits and new windows stay in the same distrobox

Smart-split hooks replace the plain split keys. **Important:** use `split-window <direction> -- <command>` (not `new-window`) so the direction is respected even when space is tight — `new-window` follows the BSP insertion scheme and may ignore your direction.

| Key | Action | tuios direction |
|---|---|---|
| `prefix+-` | Smart split: new pane **below** | `horizontal` |
| `prefix+\|` / `prefix+\` | Smart split: new pane to the **right** | `vertical` |
| `prefix+c` | Smart new window (re-enters the current workspace's distrobox) | — |

```bash
# Example: what the hook runs for a vertical split in distrobox "autops"
tuios split-window vertical -s wharf --name autops -- distrobox enter autops
```

The source pane's distrobox is detected via `CONTAINER_ID` in the `podman exec` argv of the pane's process subtree (robust for shared-home boxes), falling back to the `~/distrobox-homes/<name>` cwd pattern. The space is detected via `tuios ls --json` — **there is no `TUIOS_SPACE` environment variable** (tested on v0.13.3).

**Keybinding conflicts:** setting `prefix_split_vertical = []` in config does NOT free the key. Use `tuios keybinds free '|'` (and `'\'`, `'-'`) to remove the key from **all** built-in actions before your `[[keybindings.command]]` entries take effect.

**TOML escaping:** in single-quoted TOML strings, use one backslash: `key = 'prefix+\'` (not `'prefix+\\'` which is two literal backslashes).

### Switching work

| Key | Action |
|---|---|
| `prefix+s` | Session switcher (go-to, sessions grouped by space) |
| `alt+shift+n` / `alt+shift+p` | Next / previous session |
| `alt+1..9` | Switch workspace |
| `alt+shift+1..9` | Move window to workspace |
| `prefix+d` | Detach (session keeps running in the daemon) |
| `prefix+w` / `prefix+W` | Workspace menu / workspace switcher |

**From inside a tuios pane, use `switch-session`, never `attach`** — `attach` from a pane creates a nested tuios window. `switch-session` switches the current client in place.

## Grants: hooks need `admin`

Hooks and command keys (`[[keybindings.command]]`) run in a pane. Under `mode = "strict"`, the default grants are `read, write, fan` — **not enough**. Commands like `new`, `new-window`, `ls`, `switch-session`, `set-session-space` require the **`admin`** grant. Add it:

```toml
[agents.permissions]
mode = "strict"
grants = ["read", "write", "fan", "admin"]   # admin needed for hooks to manage sessions/windows
```

After changing grants, run `tuios config apply` from a terminal **outside** tuios.

## Notes for hook authors

- **PATH is minimal** for both `[hooks]` entries AND `[[keybindings.command]]` entries — `~/.local/bin` is not included. Always use the absolute path to the tuios binary (e.g. `/home/vincent/.local/bin/tuios`).
- Always pass `-s "$TUIOS_SESSION"` explicitly on CLI calls — the `TUIOS_SESSION` env var alone does not target the session.
- `TUIOS_SPACE` does **not** exist. Get the space via `tuios ls --json | jq`.
- A direct-exec'd process (via `-- command`) never emits OSC 7, so its reported cwd stays stale. This breaks cwd-based distrobox detection for further splits from that pane — prefer process-tree detection (`CONTAINER_ID`) which doesn't depend on cwd.
- Don't pass `--cwd` when the command is `distrobox enter` — distrobox manages the home/cwd itself.

## Sidebar / rail

To remove the files browser from the session rail:

```toml
[appearance.sidebar]
sections = "sessions,terminals,agents"   # omit "files" to hide it
```

Available sections: `sessions`, `terminals`, `files`, `agents`, `git`, `custom`.

## Agents

TUIOS tracks coding agents (Claude Code, Codex, Gemini CLI, …) in every pane: a state glyph (`working` ●, `needs_input` ▲, `done` ■, `errored` ×) on the title bar and in the rail, with everything blocked collected in the **Inbox** (`prefix+i`).

```bash
tuios start-agent claude --name reviewer --grants read,write
tuios start-agent --preset worker --prompt 'Run the tests and fix what fails.'
tuios list-agents                 # states of all agent panes
tuios wait-for agent-state -s wharf --until needs_input
tuios respond "yes"               # answer a blocked agent from the shell
```

Recommended config (synced to all boxes via butler):

```toml
[agents.permissions]
mode = "strict"
grants = ["read", "write", "fan", "admin"]  # admin for hooks; no "respond"

[agents.presets.worker]
agent = "claude"
grants = ["read", "write"]

[notifications.agent]
sound = true
quiet_hours = "22:00-07:00"

[notifications.agent.states]
needs_input = true
errored = true
done = true
```

Agent panes live in the work session's distrobox, so they inherit the project environment and butler-synced configs. For untrusted runs, start a session in a dedicated sandbox box. Run `tuios integration install --all` **inside each box** (harness configs live in the box's own home) so agents self-report state via hooks; process-table autodetect works across boxes regardless.

## Configuration & sync

- Config: `~/.config/tuios/config.toml` (hot-reloaded on save; invalid files are ignored with an on-screen error), hooks in `~/.config/tuios/hooks/`.
- The `tuios` directory is part of butler's synced config list, so the same config and hooks reach every distrobox (`butler sync`). Host defaults are baked into the image at `/usr/share/apparatus/tuios/`.
- `tuios keybinds list` / `tuios keybinds doctor` inspect bindings from the shell; `tuios keybinds free <key>` removes a key from all actions so a custom command can claim it. Most things are also editable live via the keybind manager (`prefix+k`) and settings (`prefix+,`).

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `You are inside session "X"` on the host | PTS collision (not fixed upstream): use `tuios attach NAME`, set `startup.session`, or see `ISSUES.md` |
| Project launcher (`prefix+l`) does nothing after selecting | Hooks need `admin` grant: add `"admin"` to `[agents.permissions]` grants, then `tuios config apply` from outside tuios |
| `prefix+\|` / `prefix+\` don't trigger custom command | Built-in action still holds the key. Run `tuios keybinds free '\|'` and `tuios keybinds free '\'` |
| Split direction ignored when space is tight | You're using `new-window`; switch to `split-window <direction> -- <command>` which respects direction |
| Nested tuios window appears | You used `attach` from inside a pane. Use `switch-session` instead |
| New windows land in the wrong session | CLI calls need `-s <session>` explicitly; `TUIOS_SESSION` env var is not enough |
| Hook runs but nothing happens | Command keys also have minimal PATH (not just `[hooks]`): use the absolute tuios path |
| `TUIOS_SPACE` is empty | It doesn't exist. Get the space via `tuios ls --json \| jq '.sessions[] \| select(.name=="'$TUIOS_SESSION'") \| .space'` |
| `tuios daemon kill` errors | Use `tuios kill-server` instead |
| Pane cwd stays stale after a direct-exec split | Direct-exec'd panes don't emit OSC 7; rely on process-tree detection (`CONTAINER_ID`), not cwd |
| Agent pane shows no state inside a distrobox | Run `tuios integration install <harness>` inside that box; check `tuios doctor agents` |
| Config change widening grants/hosts doesn't apply | It waits for you: run `tuios config apply` from outside tuios |
