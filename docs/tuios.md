# TUIOS — Terminal Multiplexer

Apparatus uses [tuios](https://tuios.dev) as its terminal multiplexer, running inside kitty on the host. A shared daemon holds all sessions, so the host and every distrobox see and can attach to the same sessions. TUIOS integrates with distroboxes so that each piece of work runs inside the right container without typing `distrobox enter` by hand.

Tested with tuios v0.13.3 on Apparatus OS (Fedora, Hyprland, kitty).

## Concept model

| tuios level | Apparatus meaning | Example |
|---|---|---|
| **Space** (groups sessions in the rail and `tuios ls`) | **Customer** — maps to the distrobox name | `autops` |
| **Session** | **Piece of work** in that customer's space | `wharf` (space `autops`, runs in the `autops` distrobox) |
| **Workspace** (max 9 per session) | Aspect of the work | `edit`, `serve`, `agents`, `logs` |
| **Window** | A single pane | a shell, an editor, an agent — always `distrobox enter <customer>` inside a customer session |

```
Host (tuios daemon runs here, in kitty)
└── space "autops"                     ← customer = distrobox name
    └── session "wharf"                ← piece of work
        ├── workspace 1 "edit"         → window: distrobox enter autops (shell)
        ├── workspace 2 "serve"        → window: distrobox enter autops (dev server)
        └── workspace 3 "agents"       → window: distrobox enter autops (agent)
```

Key properties:

- **TUIOS is only ever started on the host, never inside a distrobox.** The daemon runs on the host; distroboxes are entered exclusively through panes (`distrobox enter <name>` as the pane process, via the launcher/smart-split hooks). Starting tuios from inside a box is not supported — it trips the nested-session guard and is exactly the case that guard exists for.
- Sessions survive detach and terminal close, and can be attached from several host terminals at once.
- Distrobox = environment (customer), session = work. Several distroboxes for one piece of work = several sessions under one space.

## Starting tuios

```bash
# In a fresh terminal on the host (opened from the desktop, not from inside tuios):
tuios                 # attaches to startup.session ("main"), creating it if needed
tuios attach wharf    # attach a specific session
tuios new wharf       # create + attach a new session
tuios ls              # list sessions (grouped by space)
tuios kill-server     # stop the daemon
```

`startup.session = "main"` in `~/.config/tuios/config.toml` makes plain `tuios` deterministic — it always lands in `main` instead of the last-touched session.

### "You are inside session …" error

Plain `tuios` is refused when the daemon thinks the current shell is already inside a tuios session:

```
ERROR
You are inside session "DISTRO-VTECH". Other sessions: HOST. ...
```

The daemon detects "inside" from process ancestry, controlling tty, or pane env vars — **not** from hostname or `env` output. Two cases:

1. You really are in a pane of that session (or tried to start tuios inside a distrobox pane — not supported, see above). Then use `tuios attach OTHER`, `tuios new NAME`, or switch sessions inside the TUI (`prefix+s`, `alt+shift+n/p`) — never plain `tuios` in a pane. Inside tuios, use `switch-session`, never `attach` (attach from a pane would nest tuios inside itself).
2. **False positive on the host** (known upstream bug, see `ISSUES.md` in the apparatus repo): tuios compares raw pty device numbers, which collide between the host's `/dev/pts` and a container's private devpts. A host terminal on `pts/3` can be misclassified as inside a session whose container pane also reports `pts/3`. Workarounds: `tuios attach main`, `tuios attach --force`, `TUIOS_ALLOW_NESTED=1 tuios`, or `startup.session` (a named attach is allowed).

## Keybindings

Leader (prefix) is `ctrl+b`.

| Key | Action |
|---|---|
| `prefix+l` | **Project launcher** — fzf popup over spaces (distroboxes) and sessions; type a new name to create a session in a chosen space |
| `prefix+s` | Native go-to on sessions (tuios-drawn picker; `# name` + Enter creates the session at root, space inferred from cwd by the hook) |
| `prefix+alt+n` | **New session in a space** — prompts for session name + space (distrobox), creates the session there with a `distrobox enter` pane (`hooks/new-session-in-space.sh`) |
| `prefix+-` | Smart split: new pane **below**, same distrobox |
| `prefix+\|` / `prefix+\` | Smart split: new pane **right**, same distrobox |
| `prefix+c` | Smart new window — re-enters the current workspace's distrobox |
| `prefix+s` | Session switcher (grouped by space) |
| `prefix+W` | Workspace switcher |
| `prefix+d` | Detach (session keeps running in the daemon) |
| `prefix+q` | Quit |
| `alt+1..9` | Switch workspace |
| `alt+shift+1..9` | Move window to workspace |
| `alt+shift+n` / `alt+shift+p` | Next / previous session |

## Distrobox integration

### Project launcher (sessionizer pattern)

`prefix+l` runs `~/.config/tuios/hooks/project-launcher.sh`: pick a customer (fzf if installed, else a numbered menu), then:

```bash
tuios switch-session --create wharf        # create + switch in one step
tuios set-session-space autops -s wharf     # file under the customer space
tuios new-window wharf -s wharf -- distrobox enter autops
# close the default shell window that switch-session --create opened
```

`switch-session --create` (like `new --detach`) still opens one default shell window; the launcher closes it after spawning the distrobox window. If the session already exists, the launcher just switches to it — no duplicates.

### New sessions enter the space's distrobox automatically

The `after-new-window` daemon hook (`hooks/session-enter.sh`): when a session whose space is a distrobox gets its first window as a plain shell, the shell is replaced in place with `distrobox enter <space>`. This covers every creation path — go-to `# name`, `N`, `tuios new --space`, `prefix+alt+n`. Sessions created *without* a space (e.g. go-to `# wharf`) get the space **inferred from the new window's cwd**: if it starts under `~/distrobox-homes/<box>`, the session is filed under that box's space automatically. To pick the space explicitly, use `prefix+alt+n`. Daemon hooks load at daemon start: after changing `[hooks]`, run `tuios restart-server` from the host (fall back to `kill-server` + start if `tuios list-hooks` doesn't show the hook) — see "Daemon lifecycle" below.

### Empty workspaces enter the distrobox automatically

`[workspaces] new_window_when_empty = false` plus the `after-workspace-switch` daemon hook (`hooks/workspace-enter.sh`): switching to an **empty** workspace in a session whose space is a distrobox opens the first pane directly with `distrobox enter <space>` (no plain shell first). Workspaces in non-distrobox sessions still get a plain shell. Same daemon-start reload rule as above.

### Smart splits and smart new window

Bound via `[[keybindings.command]]` entries, the hooks (`smart-split.sh`, `smart-newwindow.sh`) detect the current pane's distrobox and spawn the new pane with a **direct exec** — no shell starts, nothing is typed or echoed, and exiting the container closes the pane:

```bash
# Good: respects direction AND runs the command directly
tuios split-window vertical -s wharf -- distrobox enter autops

# Avoid for splits: new-window ignores the requested direction when space is tight
```

Never pass a directory (`--cwd`) when creating panes: `distrobox enter <name>` enters the box's custom home automatically. Panes inherit the cwd of the session or the pane they split from; the hooks only ever read cwd (distrobox detection, space inference), never set it.

### Distrobox detection order

`hooks/detect-distrobox.sh` resolves the pane's distrobox by, in order:

1. **Space name** — if the session's space (via `tuios ls --json | jq`; note `TUIOS_SPACE` does **not** exist) is a real distrobox
2. **Session name** — if it matches a distrobox
3. **Process tree** — `CONTAINER_ID` from `podman exec`'s argv in the pane's own process subtree (most reliable; works for shared-home boxes)
4. **CWD pattern** — `~/distrobox-homes/<name>` in the pane's cwd (fallback only; direct-exec'd panes don't emit OSC 7, so cwd can be stale)

### Hook authoring rules (learned by testing)

- Hooks and command keys run with a **scrubbed environment** — minimal PATH *and often no `HOME`*. Hooks resolve the user home via `APPARATUS_HOME="${HOME:-$(getent passwd "$(id -un)" | cut -d: -f6)}"`, then the tuios binary via `TUIOS_BIN` (preferring the fixed `/usr/local/bin/tuios` baked into the Apparatus OS image, then `$APPARATUS_HOME/.local/bin/tuios`) and distrobox homes via `$APPARATUS_HOME/distrobox-homes`. Keep hooks machine-agnostic — no hardcoded usernames or home paths.
- Custom command keys get a `name = "..."` so they also appear in the command palette as `command:<name>` (e.g. `command:project-launcher`).
- Always pass `-s "$TUIOS_SESSION"` explicitly; the env var alone does not target the session for CLI calls. Available: `TUIOS_SESSION`, `TUIOS_ACTIVE_PANE_ID`, `TUIOS_ACTIVE_PANE_CWD`.
- Freeing a key from a built-in action with `key = []` in config is **not** enough — run `tuios keybinds free '|'` (etc.) so `[[keybindings.command]]` can claim it.
- TOML: in single-quoted (literal) strings, backslash is literal — `key = 'prefix+\'` is correct, `'prefix+\\'` is wrong.
- Hooks need the **`admin`** grant (see below) and write debug logs to `/tmp/tuios-*-debug.log`.

## Agents

TUIOS tracks coding agents (Claude Code, Codex, Gemini CLI, …) per pane: a state glyph (`working` ●, `needs_input` ▲, `done` ■, `errored` ×) on the title bar and rail, with everything blocked collected in the **Inbox** (`prefix+i`).

```bash
tuios start-agent claude --name reviewer --grants read,write
tuios start-agent --preset worker --prompt 'Run the tests and fix what fails.'
tuios list-agents
tuios wait-for agent-state -s wharf --until needs_input
tuios respond "yes"               # answer a blocked agent from the shell
tuios integration install --all   # per-box: harness hooks live in the box's own home
```

Recommended config (host-only, see above):

```toml
[agents.permissions]
mode = "strict"
# admin is REQUIRED for the apparatus hooks (new/new-window/ls/set-session-space);
# "respond" stays out so panes can't answer prompts for you
grants = ["read", "write", "fan", "admin"]

[daemon]
agent_detect_seconds = 0          # autodetect off; we manage agents explicitly

[notifications.agent]
sound = true
quiet_hours = "22:00-07:00"

[notifications.agent.states]
needs_input = true
errored = true
done = true
```

After changing grants: `tuios config apply` from **outside** tuios (widening changes wait for confirmation). Agent panes live in the work session's pane; when that pane runs inside a distrobox, the agent inherits the box's environment and its harness integration (run `tuios integration install <harness>` inside the box — that config belongs to the box's own home, not to the tuios config). For untrusted runs, use a dedicated sandbox box (`--command distrobox enter sandbox`).

## Configuration — host only

- Config lives **only on the host**: `~/.config/tuios/config.toml` (hot-reloaded on save; an invalid file is ignored with an on-screen error), hooks in `~/.config/tuios/hooks/`, executable. It ships in the OS image at `/usr/share/apparatus/tuios/` and is applied to the host `~/.config/` at build/first boot.
- The `tuios` config dir is **not** part of butler's synced list — tuios is never started inside a distrobox, so boxes never need this config. Do not add it to `sync-configs`.
- The config can be split with `include = ["..."]` at the top of `config.toml` (before any table) or a `config.d/` directory; later files win, `config.toml` last. `disabled = true` on a `[[keybindings.command]]` entry removes an entry from an earlier file. Debug which file sets a key with `tuios config origin <key>`.
- `tuios keybinds list` / `tuios keybinds doctor` / `tuios keybinds explain <key>` inspect bindings from the shell; most settings are also editable live (`prefix+k` keybind manager, `prefix+,` settings). After the leader, a which-key popup shows the prefix keys (`appearance.whichkey_enabled = false` to disable). The command palette (`ctrl+p`) searches actions with `#` to rebind them.
- Hide the rail's file browser with `[appearance.sidebar] sections = "sessions,terminals,agents"`.
- Requires `jq` (hooks); `fzf` optional (launcher picker). Install the tuios binary at `/usr/local/bin/tuios` in the OS image (the hooks' preferred path), pinned to a current release (≥ v0.13.3: spaces, `switch-session`, `set-session-space` need ≥ v0.10; plugin API ≥ v0.11).

## Daemon lifecycle

- Daemon-side `[hooks]`/`[daemon]` apply at daemon start: after changing them run `tuios restart-server` from a host terminal; if `tuios list-hooks` doesn't show the new hook, use `tuios kill-server` + start again. `restart-server --dry-run` shows what would stop (every pane program ends; sessions come back with layout + history + fresh shells).
- For a tuios **version** bump, prefer `tuios daemon upgrade` (v0.13.1+, experimental): panes keep their programs/pids; clients reattach automatically.
- `switch-session` from inside a pane needs the `admin` grant — the hooks rely on it (`[agents.permissions] grants` includes `admin`, never `respond`).
- `split-window`/`new-window` with a command close the pane when the command exits (a failed `distrobox enter` therefore makes the pane vanish; `--keep-open` would show the error instead). If splits flash and disappear, check the daemon's mount namespace first (it must be host-started) — `ls /proc/$(pgrep -f 'tuios daemon' | head -1)/root/usr/bin/distrobox`.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `You are inside session "X"` on the host | Use `tuios attach NAME` / set `startup.session`; possibly the pts-collision bug — see `ISSUES.md` |
| New windows land in the wrong session | CLI calls need `-s <session>` explicitly; `TUIOS_SESSION` alone is not enough |
| Hook runs but nothing happens | Minimal PATH in hooks — use the absolute tuios path; check `/tmp/tuios-*-debug.log` |
| Hook fails with "needs the admin grant" | Add `admin` to `[agents.permissions] grants`, then `tuios config apply` outside tuios |
| Command key doesn't fire / conflicts | Run `tuios keybinds doctor`; free the key with `tuios keybinds free '<key>'` |
| Agent pane shows no state inside a distrobox | Run `tuios integration install <harness>` inside that box; `tuios doctor agents` |
| Session created but shows a stray empty shell window | Expected: `switch-session --create` opens a default window; the launcher closes it |
