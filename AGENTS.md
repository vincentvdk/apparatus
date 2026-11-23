# Apparatus Project - Agent Guidelines

## Documentation

### Documentation Location
All end-user documentation must be placed in the `docs/` folder as markdown files.

### Documentation Rendering
- Documentation is rendered using **Zensical**
- All markdown files in `docs/` are automatically rendered
- Use clear, user-focused language
- Include practical examples

### Documentation Update Policy
- **ALL** new features, changes, or bug fixes must have corresponding documentation updates
- Documentation should be updated in the same commit/PR as the feature change
- If a feature is added or modified, update the relevant docs file(s)
- If a new concept or workflow is introduced, create a new docs file

### Documentation Structure
```
docs/
├── index.md              # Main landing page / overview
├── installation.md       # How to install Apparatus OS
├── getting-started.md    # First steps after installation
├── usage.md              # General usage guide
├── butler.md             # Butler tool documentation
├── distrobox.md          # Distrobox usage in Apparatus
├── configuration.md      # Configuration overview
├── themes.md             # Theme management
├── keybindings.md        # Keyboard shortcuts (existing)
└── troubleshooting.md     # Common issues and solutions
```

## Config Sync Feature

### Overview
Apparatus OS implements a unified configuration management system that allows the host OS to manage and sync configs to all distroboxes. This ensures consistency across all development environments.

### Implementation Details
- **Source of truth**: the `apparatus-dotfiles` repo (chezmoi) is the upstream source; `/usr/share/apparatus/` on the host holds the system defaults baked at OS build; `~/.config/` holds the live chezmoi-applied config
- **Sync mechanism**: `butler sync` rsyncs (`rsync -a --delete`) configs to all distroboxes, sourcing each dir from `~/.config/<dir>` first, falling back to `/usr/share/apparatus/<dir>`; `butler sync <name>` uses the same code path for one box
- **Reverse sync (upstream)**: `butler push [name]` rsyncs a box's configs back to host `~/.config` (theme-link files excluded), then commit via chezmoi to `apparatus-dotfiles` and `butler sync` to distribute
- **Destinations**: shared-home boxes → `~/.config/apparatus-box/`; custom-home boxes → `<box home>/.config/`
- **Themes**: stored once in `/usr/share/apparatus/themes/` on the host; tools inside boxes are symlinked to the host's active theme via `/run/host/usr/share/apparatus/themes/` (host root mounted in distrobox containers), never copied
- **Skip list**: `~/.config/apparatus/skip-distroboxes` allows excluding specific distroboxes
- **Config list override**: `~/.config/apparatus/sync-configs` replaces the default synced dir list
- **Initial sync**: NOT automatic — run `butler sync` after creating a box
- **Config locations synced**: `~/.config/{kitty,waybar,mako,satty,atuin,nvim,zsh,uwsm,walker}/` (`hypr` is host-only, not synced)

### Files Modified
- `tools/butler/cmd/butler/os_mode.go` - Sync functions, skip list management, TUI menu items
- `tools/butler/cmd/butler/main.go` - CLI sync command
- `box/Containerfile` - Copy all configs + themes into the image at `/usr/share/apparatus/`

### Usage
```bash
# Sync all distroboxes
butler sync

# Sync specific distrobox
butler sync mybox

# Manage skip list via TUI
butler  # Navigate to "Skip List"
```

## TUIOS (terminal multiplexer)

- **Never start tuios from inside a distrobox — including when testing.** The tuios daemon runs on the host only; distroboxes are entered via panes (`distrobox enter <name>` as the pane process, driven by the hooks). Starting tuios in a box trips the nested-session guard, and gives the daemon a container HOME/mount namespace: `/usr/bin/distrobox` then doesn't exist for pane exec (splits flash and vanish), and the `distrobox-homes` heuristics resolve wrong. Always `tuios kill-server` + start from a host terminal when testing.
- The tuios config is **host-only**: `~/.config/tuios/` on the host, baked into the image at `/usr/share/apparatus/tuios/`. Do NOT add `tuios` to butler's synced config list. Source of truth in this repo: `tuios-temp/tuios/`. Config can be split with `include = [...]` / `config.d/` (image ships the base, users override in a later file; `config.toml` wins; `tuios config origin <key>` shows which file sets a key). `switch-session` from inside a pane needs the `admin` grant - keep `admin` in `[agents.permissions] grants`, never `respond`.
- Model: space = customer/distrobox (validated against `distrobox-list`, never against `~/distrobox-homes` dirs), session = piece of work in that space, workspace = aspect (<=9), window = pane. Hooks: `prefix+l` launcher, `prefix+alt+n` new session in space, `prefix+-`/`|`/`\` smart splits, `prefix+c` smart new window, `after-new-window`/`after-workspace-switch` daemon hooks auto-enter the space's distrobox.
- Hooks run with a scrubbed env (minimal PATH, often no HOME): always resolve `TUIOS_BIN`/`DISTROBOX_BIN`/`DISTROBOX_LIST_BIN` and home via the `APPARATUS_HOME`/`getent` fallback pattern in `tuios-temp/tuios/hooks/detect-distrobox.sh`. No hardcoded usernames or home paths.
- **Never pass a directory to a pane creation** (`--cwd` etc.): `distrobox enter <name>` enters the box's custom home automatically. Panes inherit cwd from the session/focused pane; the hooks only ever *read* cwd (detection/space inference), never set it.
- Daemon-side `[hooks]` and `[daemon]` load at daemon start: after changing them, `tuios restart-server` from a **host** terminal (per docs this also applies `[hooks]`; if `tuios list-hooks` doesn't show a new hook, fall back to `kill-server` + start). For tuios version bumps prefer `tuios daemon upgrade` (v0.13.1+, keeps pane programs running); `restart-server` ends pane programs but restores layouts.
- `session-enter.sh` guards against closing panes by checking the window NAME against the space before the count check (a fresh box pane's process isn't visible to `detect_container_id` yet, and the session window count can momentarily read 1 right after a replace — without the name check the hook loops and eats split windows). Note `list-windows --all` cannot be combined with `-s` in v0.13.3.
- Install tuios (pin >= v0.13.3) at `/usr/local/bin/tuios` in the OS image, plus `fzf` and `jq` packages. v0.8.5 lacks spaces/`switch-session` and silently breaks the launcher.
- Known upstream bug (see `ISSUES.md`): nested-attach guard compares raw pty dev_t, which collides between host and container devpts -> false "You are inside session" on the host. Workaround: `startup.session = "main"`.
- Podman/crun can fail to start containers with `join keyctl ... Disk quota exceeded` when the kernel keyring quota is exhausted. Ship `/etc/sysctl.d/99-apparatus-keys.conf` in the image with `kernel.keys.maxkeys = 20000` and `kernel.keys.maxbytes = 2000000` (see docs/troubleshooting.md).
- Docs: `docs/tuios.md` (Zensical). Update it in the same commit as any tuios change.

## Versioning

- Semantic versioning via git tags `vX.Y.Z` on `main`; see `docs/releases.md`
- CI image tags: tag push -> `X.Y.Z` + `latest` + sha; main push -> `dev-<sha>` + timestamp + `latest`; PR -> `pr-<n>` + sha
- Version is embedded via build-arg `APPARATUS_VERSION` (OCI label, `/usr/share/apparatus/image-info.json`, `butler version` via ldflags); local builds use `git describe --tags --always --dirty` (`just show-version`)

## Code Changes

### Before Implementing
1. Check the existing codebase for similar patterns
2. Update the relevant documentation in `docs/`
3. Add entry to CHANGELOG if significant

### After Implementing
1. Verify documentation is complete
2. Test the feature works as documented
3. Ensure no breaking changes without migration guide

## Testing

- Manual testing is expected for all changes
- Document test cases for complex features
- Update docs with any user-facing test procedures

## Style Guidelines

### Documentation
- Use consistent markdown formatting
- Prefer tables for command references and keybindings
- Include code examples where helpful
- Link to external resources when appropriate
- Keep language clear and concise

### Code
- Follow existing code style in each file
- Use descriptive variable and function names
- Add comments for non-obvious logic
- Keep changes minimal and focused

## Project Structure

```
apparatus/
├── tools/                      # Go applications
│   └── cmd/
│       └── butler/            # Main butler application
│           ├── main.go
│           ├── os_mode.go
│           ├── box_mode.go
│           └── go.mod
├── box/                       # Distrobox container configuration
│   ├── Containerfile
│   └── bin/
├── os/                        # Host OS build files
│   └── build_files/
├── docs/                      # User documentation (Zensical)
│   ├── index.md
│   ├── installation.md
│   └── ...
└── AGENTS.md                  # This file
```
