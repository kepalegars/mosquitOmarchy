# mosquitomarchy — the launcher TUI

The Go/Bubble Tea interface to the setup launcher. Every decision is made here and every
action shells out to the engine, so no business logic is reimplemented in Go.

```bash
mosquitomarchy          # dispatcher: execs the TUI (foot -e if not on a tty)
mosquitomarchy-tui      # the compiled program, built by the installer
mosquitomarchy-actions  # non-interactive backend
```

`mosquitomarchy-setup.sh` stays the engine and still works by hand; this is the recommended
interface.

## Screens

| Screen | What it does |
|---|---|
| **Status** | Every module with a state dot — ● ok, ◐ partial, ○ missing, · n/a — and an "(uninstalled by you)" tag. Scrollable. |
| **Update** | Whether the scripts repo moved, and which installed modules changed; offers the pull then re-applying the selection. |
| **Setup** | The category tree, then each category's items. |
| **Uninstall** | The same tree, showing only what is actually installed. |
| **Health check** | What drifted from your install: modules that went partially missing, missing mosquitOmarchy pieces (TUI, float rule, menu entry, shortcut, update hook, crash skill), Hyprland config errors (`hyprctl configerrors`), and missing prerequisites the Lua configs call (hyprpm, the kinetic-scroll plugin). Fixable rows are ticked and re-applied; a config-error banner is shown as a manual finding. |
| **Backup / Restore** | An archive, plain or encrypted, optionally named; or restoring one. |
| **Close** | Confirm, then leave. |

`i` works on every screen and explains the thing under the cursor. On **Update**,
highlighting a proposed module shows its own local changelog: why it was
proposed, the owned scripts that changed, the checked repository base, and the
locally recorded applied version. A successful module run records that applied
version under `~/.local/state/mosquitomarchy/update-baseline/`; uninstalling
the module clears it. On the **home**
screen, where the rows ARE the pages, it opens a guide to all of them — including
the two whose consequences are least reversible: a backup asks what to include,
and a **restore overwrites the files an archive contains** (it restores files, not
packages — `pkglist.txt` and `aurlist.txt` inside the archive list what to
reinstall with pacman afterwards).

The **Keybindings** row and, right after it, **Theming** are both main-menu
rows rather than Setup categories: they configure the desktop instead of installing a module, so
burying either under Setup would only add a hop. **Theming** leads to a four-step flow — folder,
image, name, create — and never applies the theme on its own; see
[code/modules/Themes/README.md](../modules/Themes/README.md).

The folder screen carries two shortcuts around that flow, because the only real decision in a
theme is which image it comes from:

- **Select Image…** runs the whole flow in one row: an image chooser opens, and the flow continues
  straight at the name step, since the folder is already settled by having picked a file in it.
- **Make this the default folder** remembers that folder, so the next Theming visit opens there
  instead of asking again. A stored preference, so it survives a restart. The default is
  `~/Pictures/Wallpapers`, created if missing.

## Setup

Two levels. The first lists the categories as plain options plus **Menu entry**, **Add
shortcut for mosquitOmarchy** and **Install selection**; entering a category opens its
**folder tree**. Categories and the items inside them are always **alphabetical** — the counts
come from the backend, so the shape is:

```
Apps  (n)
mosquito  (n)  ■
Fixes  (checked/total)  ■
Menu entry
Add shortcut for mosquitOmarchy
Install selection
Back
```

A category with checked items shows **■** and the count. **Install selection** — greyed out
and skipped when nothing is checked — installs everything ticked across all submenus at once,
after a confirmation that lists them.

```
▾ ●  mosquito
    ├─ ●  Move Manager
    └─ ●  mosquito-live-mode
```

| Key | Effect |
|---|---|
| `tab` | toggles the highlighted row; on a **folder** head it selects or deselects every child at once, so one keystroke always lands on an extreme |
| `←` `→` | collapse / expand the folder under the cursor, or change a row that cycles a short list |
| `i` | info popup with the entry's full description — never shown inline |
| `enter` | install the current category's selection, after a confirmation listing it |
| `?` | every shortcut |
| `esc` | back |

`Back` returns one level up, and level 1 then shows the per-category counts. The **mosquito**
title is highlighted in the theme accent.

**Missing installers.** Ableton, Bitwig, Guitar Pro and DaVinci need a file downloaded by
hand. Before running a selection the TUI asks the backend which of them is missing, and shows
a dialog naming the file and its download link **instead of running** — so the failure is never
buried in the run log. The same check aborts, naming the file, when a `setup-*.sh` is run
non-interactively.

**Menu entry** adds or refreshes the launcher in `~/.config/omarchy/extensions/omarchy-menu.jsonc`
(**Omarchy menu → Install → mosquitOmarchy**). It is idempotent.

## Uninstall

The mirror of Setup: same categories, same order, but each folder lists only what is
**installed** and not already marked removed by you. `enter` removes the checked items, or the
highlighted row when nothing is checked, after a confirmation. **Uninstall selection** at level
1 removes everything ticked across all folders at once, and a global run removes the ticked
bindings too. The list refreshes after each removal, so entries disappear as they go.

Three folders exist only here: **Patches** (shown only when an installed app has an applied
patch — removing one runs its `--revert`), **Fixes** (run with their `--remove`), and
**Menu & shortcuts** (the menu entry and/or `SUPER + ALT + M`).

## Keybindings

There is no external keybindings script: this TUI owns the `SUPER` bindings of the package
(Setup ▸ keybindings). It edits `~/.config/hypr/bindings.lua` directly, inside one reversible
marked block, so removing the block restores Omarchy's defaults.

Rows are the managed bindings, plus categories to add one — package app, quick function,
Ableton Move, mosquito, custom command. The key picker lists the still-free combos and starts
with **Enter a key manually**, for combos like `SUPER + ALT + M`; if that key is already bound
elsewhere, you are told by what and asked whether to override it. `enter` binds and proposes a
Hyprland reload to validate the config. Choosing a key that is an Omarchy **default** unbinds it
first, with a comment saying what it replaced. The Uninstall flavor adds a **Reset** row that
wipes every binding this package manages, behind a precise confirmation.

The primitives are `kb-list`, `kb-check`, `kb-add`, `kb-remove`, `kb-reset`, `kb-reload` and
`kb-free` subcommands of `mosquitomarchy-actions`, in `code/lib/keybindings.bash`.

## Backup encryption

The backup writes dated archives of `~/.config` — hypr, terminal, Omarchy extensions and
plugins, app preferences — to `mosquitomarchy-backups/` next to the repo. Before building it
asks the content questions: a checkbox tree of every installed package/theme/tweak (pre-checked
from the saved selection), app-specific settings, keybindings (*all* / *custom only* / *no*),
Hyprland configs (*yes* / *no*), and encryption. In *App specific settings*, KeePassXC passwords
and settings, Zen settings and REAPER settings are shown and included only while that app is
selected in *Packages, Themes & tweaks*. Unselecting an app excludes its settings from the next
backup; its saved choice is retained if you select it again. VST plugins are always listed, but
*full files* is available only while the Audio Plugin Manager is selected; otherwise VST can be
*list only* or *no*. The passphrase is asked twice, passed through `OMARCHY_BACKUP_PASSPHRASE`
rather than argv, and asked again on restore.

**Keybindings** and **Hyprland configs** are direct rows on *Backup options*, not buried in
the app-settings sub-menu. The whole `~/.config/hypr` tree is archived except `bindings.lua`
(which the keybindings choice owns); on restore it is extracted **last** and Hyprland is
reloaded, after every module install has finished.

**Third-party Omarchy shell plugins** (installed by the user, not by Omarchy or a
mosquitOmarchy module) appear under the *Plugins* folder in the Packages tree. Their
directories are archived as `omarchy-plugins/plugins.tar.gz`; their settings live in
`shell.json`, which the config archive already carries.

**Keybindings.** `custom only` is the default: it archives *only* the
`mosquitOmarchy_Keybindings` block, never the rest of `~/.config/hypr/bindings.lua`. `all`
archives the whole file; `no` archives none. On restore, `all` is offered again when the
archive has it (default); `custom only` merges just the managed block back and leaves the
rest of the live file alone. See the [root README](../../README.md#mosquitomarchy-setupsh).

### Naming a backup, and remembering the options

**Archive name.** The first row of *Backup options* takes an optional name. It is
sanitised into a filename slug (`Avant upgrade REAPER` → `avant-upgrade-reaper`,
`../../etc/passwd` → `etc-passwd`) and inserted **after** the timestamp and the
version/channel:
`mosquitomarchy-backup-20261004-152233-v4.0.6-1-stable-avant-upgrade-reaper.tar.gz`.
The version comes from the installed Omarchy system (`omarchy version`); the
channel is `stable` on master/main, `rc`/`beta` on a matching branch, or the
sanitised branch name. Empty is a valid answer: the
archive is simply auto-named by its date and version.

**Persisted options.** VST mode, KeePassXC (passwords and settings), Zen, REAPER,
keybindings, Hyprland, encryption and the name are written to
`~/.config/mosquitomarchy/backup-options.json`. They are saved **on every change**,
not when leaving the page.

The two *detection* flags (does this machine have KeePassXC / a Zen profile) are
deliberately **not** persisted: they are re-derived on every visit, and a stored
`true` for a program since uninstalled would put a row on screen that cannot work.
A missing, unreadable or malformed file all read as "no preference yet" and fall
back to the defaults, so a corrupt file can never stop the screen from opening.

## Crash reporting

A failed run stores **one dated log per session** in `.local/crash-logs/` (repo-local: never
committed, never archived) and, when the crash-toast switch is ON, raises a critical, clickable
notification. The switch is **off by default on a fresh install** (Extras toggles it). Clicking
it opens the default coding agent on the **mosquitomarchy-crash** skill, pointed at that log;
the agent diagnoses and **proposes** a fix without applying anything.

```bash
mosquitomarchy-crash <logfile> [tool]   # what the notification clicks
```

Every non-install script sources `code/lib/crash.bash` and calls `mq_crash_guard "<tool>"`;
`setup-*.sh` installers are exempt because the orchestrator reports their failures itself. The
skill is symlinked into `~/.agents/skills/`, so any agent that reads skills finds it.

## Web app browser

**Extras → Web app browser** picks the Chromium-based browser every mosquito web app
launches with (Move Manager, Schwung Manager, OscMix Web, WhatsApp). With no explicit
choice the resolver follows Omarchy's own `omarchy-launch-webapp` rule: the default
browser when it is Chromium-based, otherwise Chrome. Changing the choice closes the
web-app windows that are already open; their dedicated profiles are plain Chromium
profiles, so they are reused in place rather than copied. The rule lives in
`code/lib/webapp-browser.bash` and is shared by the launchers and the backend — there
is no second browser list to keep in sync.

## Addons

Addons are lightweight, user-owned extensions listed in **Extras → Addons**.
They live in `code/main tui/addons/` and are **gitignored** (`code/main tui/addons/*`):
they never enter the repo, and a fresh clone simply starts with an empty folder.

An addon is only a folder with three things:

```text
my-addon/
├── addon.conf   # NAME="my-addon"
│                # CATEGORY="Themes"   (or Apps, System, ...)
│                # DESCRIPTION="one line"
│                # ENABLED="yes"
├── install.sh   # idempotent; uses $MQ_REPO, $MQ_ADDON_DIR, $MQ_ADDON_NAME
└── remove.sh    # optional; what unticking the addon runs
```

The Addons screen groups rows by `CATEGORY`, hides empty categories, and shows a
filled circle for installed addons and an empty one for the rest. Toggle with
Enter/Tab, then press **Enter** on the tree — a Yes/No confirmation lists exactly
which addons will be added and removed. There is no separate Apply row. Install state is kept in
`~/.local/state/mosquitomarchy/addons-installed`; an update re-applies that same
set at the end, using the embedded backend (`addons-reinstall`), so a
`mosquitOmarchy` update never loses the user's addons.

The shipped example is **emoticon**, tracked in the repo directly under the
`Themes` folder (there is no “user” subcategory: theme addons are user-owned).
Its wallpapers are in `code/main tui/addons/emoticon/images/` — import another
folder once with `EMOTICON_SRC=/path`, which copies the pictures into that
dedicated folder. It builds the `Emoticon` Omarchy theme with every image as a
background, does not apply it (`omarchy theme set Emoticon`), and `remove.sh`
drops the generated theme while keeping the images.

## Backend

`mosquitomarchy-actions` prints JSON-Lines for queries and prose for actions, which the TUI
streams live. It sources the orchestrator with `MOSQUITOMARCHY_LIB_ONLY=1` and `GUI_RUN_EXEC=1`
so `gui-run.bash` never re-opens a terminal underneath it.

```
queries   status · setup · health · fixes · categories · candidates <c>
          backup-options · backups · update-check · shortcut
actions   install <cat> <keys…> · apply <group>… · fixes-run <ids…> · update <ids…>
          update-repo · uninstall <ids…> · menu-entry · backup · restore <file>
```

`apply` takes one TAB-separated argument per folder: `folder<TAB>key<TAB>key…`. Root operations
go through the native pkexec prompt (`mq_sudo`), with a `sudo`→`pkexec` shim for the per-module
scripts since the runner has no tty.

## Build and files

`ensure_mosquitomarchy_tui` in `mosquitomarchy-setup.sh` builds `go/` with `go build` into
`~/.local/bin/mosquitomarchy-tui`, symlinks the backend beside it (a symlink, not a copy, so it
keeps finding the repo), copies the dispatcher, and adds a Hyprland rule so the TUI opens
floating and centered. It runs from the menu category and from every normal install.

| File | Role |
|---|---|
| `go/` | the program: `model.go`, the screens, `view.go`, `actions.go`, `addons.go`. Widgets and palette come from `code/lib/tui-kit` — no component is copied here. |
| `addons/` | user-owned addon folders (gitignored): `addon.conf`, `install.sh`, optional `remove.sh` |
| `mosquitomarchy` | dispatcher: a tty execs the TUI, otherwise `foot -e`, falling back to `xterm` |
| `mosquitomarchy-actions` | the non-interactive backend |
| `mosquitomarchy-agent-crash` | opens the agent on one crash log |
| `skills/mosquitomarchy-crash/SKILL.md` | the diagnosis skill |
