# mosquitOmarchy

Idempotent setup scripts for [Omarchy](https://omarchy.org) (Arch + Hyprland), oriented
toward audio production: REAPER, Bitwig, Ableton Live on Linux, shared Windows VSTs, and
the local tooling around them.

Re-running any script on a configured machine is safe.

> **Requirements.** Omarchy **4.6** is required, and this is the version the modules are
> written against: the 4.6 plugin API (shell plugins, `ShellIpc`), the 4.6 stock
> preinstall list, and the Lua config layout are those of Omarchy 4.6. Older releases
> are not supported: there is no migration path from them.

> **Scope.** Every module is built exclusively for Omarchy and is only tested on the
> author's own machine. The scripts assume Omarchy's `omarchy-*` commands and its
> config layout (`~/.config/hypr/hyprland.lua`, `foot`, `omarchy-notification-send`).
> Porting them to another distribution or desktop means adapting them first.

> **Picking this project back up?** Read [`TODO.md`](TODO.md) for open work,
> [`TESTING.md`](TESTING.md) for the remaining checks, and [`JOURNAL.md`](JOURNAL.md)
> for the history and why things are the way they are.

> **Written with AI.** This repository was coded with [OpenCode](https://opencode.ai)
> driving **BigPickle DeepSeek 4.1 Flash** and **Space Bunny Free**. Everything was
> then read, run and corrected on the author's machine — the AI wrote the code, it
> did not decide what the code should be.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/kepalegars/mosquitOmarchy/master/bootstrap.sh | bash -s -- -y
```

That clones the repo, reports which large installers this machine is still missing,
builds and deploys the manager, then opens it in its floating window. Bootstrap
tries to install Zenity if it is missing (the GTK sudo prompt dependency), but
does not install the other modules or add the optional keyboard shortcut. On
first launch, mosquitOmarchy asks whether to add `SUPER + ALT + M`. From an
existing clone, `./bootstrap.sh -y` does the same without the pipe.

Every bootstrap run rebuilds the Go TUI from the current sources, even when a
binary is already deployed — there is no "already built" shortcut, so the
running manager can never go stale behind the repo.

Large application installers (Ableton, Bitwig, DaVinci, Guitar Pro) are **not** in the
repo — see [Large installers](#large-installers).

| Flag | Effect |
|---|---|
| `-y` | no questions, apply defaults |
| `--zips` | accepted and ignored — nothing has been downloaded for a while |
| `--status` | report what is installed, change nothing |
| `--init-git` | attach `origin` to an extracted release copy, so self-update works |
| `--repo=URL` `--dir=PATH` | use a fork / a different clone location |

## The TUI

Once installed, `mosquitOmarchy` is the interface for everything here — run it, or open
**Omarchy menu → Install → mosquitOmarchy**. The menus are:

- **Status** — every module and its state.
- **Update** — pull the scripts repo, then re-apply the changed installed modules.
- **Setup** — the module tree. `tab` selects, `←/→` expand a folder, `i` explains the
  highlighted entry, `enter` installs the selection. Its *Preinstalls* folder is the
  mirror of Uninstall's: it lists the stock Omarchy apps this machine is **missing**
  (tick one to install the package or restore the shipped launcher), while the ones
  already there are greyed.
- **Backup / Restore** — a dated archive in `mosquitomarchy-backups/` (next to the repo), optionally
  AES-256 encrypted. The filename carries the installed Omarchy version and the
  mosquitOmarchy channel (`-v4.0.6-1-stable`, `-rc`, …).
  **Keybindings** are backed up as `custom only` by default: only the
  `mosquitOmarchy_Keybindings` block is archived, never the rest of
  `~/.config/hypr/bindings.lua`. Choosing `all` archives the whole file; `no`
  archives none. On restore, `all` is offered again when the archive has it
  (default), and `custom only` merges just the managed block back.
  **Hyprland configs** are a separate yes/no choice: the whole `~/.config/hypr`
  tree is archived (bindings excluded) and restored last. Third-party Omarchy
  shell plugins installed by the user appear under the *Plugins* folder.
- **Fixes** — the small idempotent repairs in `code/modules/Fixes/`, as a multi-select.
- **Tweaks** — optional preference changes in `code/modules/Tweaks/` (same multi-select; never
  auto-applied by `-y`).
- **Close** — leave.

`mosquitomarchy-setup.sh` is the engine underneath: every TUI action shells out to it, so
there is rarely a reason to call it by hand.

A failed run writes one dated crash log per session to the repo-local `.local/` and, when the
crash-toast switch is on (off by default; Extras toggles it), sends a clickable notification
that opens the default AI on the `mosquitomarchy-crash` skill, pointed at that log, to
**propose** a fix. See [`code/lib/crash.bash`](code/lib/crash.bash).

## Modules

Details, options and caveats live in each module's own `README.md`. This table is the map.

### Apps

| Module | Installs | Doc |
|---|---|---|
| `reaper` | REAPER + its Hyprland/Wayland integration | [README](code/modules/Apps/reaper/README.md) |
| `bitwig` | Bitwig Studio from the local `.deb`, with its own module | [README](code/modules/Apps/bitwig/README.md) |
| `ableton-wires-wl` | Ableton Live 12 via the Wires Wayland runtime (Work `Ableton-WL`), shared VSTs — v1.0.0 | [README](code/modules/Apps/ableton/README.md) |
| `ableton-wires-x11` | Ableton Live 12 via the Wires X11/XWayland runtime (Work `Ableton-X11`), shared VSTs — v1.6.0 | [README](code/modules/Apps/ableton/README.md) |
| `ableton-native` | Ableton Live Suite 12.4.7 only — native Linux build (velkajelka/linux-native-ableton) | [README](code/modules/Apps/ableton/README.md) |
| `guitarpro` | Guitar Pro 8 in its own Wine prefix | [README](code/modules/Apps/guitarpro/README.md) |
| `davinci-resolve` | DaVinci Resolve (free or Studio) + silent DRwrap integration | [README](code/modules/Apps/davinci/README.md) |
| `spektrafilm` | SpektraFilm (film simulation): OFX from a local zip (any version) + standalone `spektrafilm-git` AUR app | [README](code/modules/Apps/spektrafilm/README.md) |
| `extracto` | Extracto | [README](code/modules/Apps/extracto/README.md) |
| `douze` | SSL 12 control (douze daemon, udev, PipeWire split) + Omarchy360 mixer | [README](code/modules/Apps/douze/README.md) · [study](code/modules/Apps/douze/STUDY.md) |
| `tidal` | TIDAL Hi-Fi (TidaLuna): package, hidden menu bar, `SUPER+SHIFT+M` binding | [setup](code/modules/Apps/tidal/setup-tidal.sh) |
| `handbrake` | HandBrake GUI + CLI, preset sync, Hyprland rules | [README](code/modules/Apps/handbrake/README.md) |
| `signal` | Signal Desktop, tray behavior, menu entry, and login autostart | [setup](code/modules/Apps/signal/setup-signal.sh) |
| `betterbird` | Betterbird (Thunderbird fork): install, system-tray close/minimise, login autostart, window opens floating | [setup](code/modules/Apps/betterbird/setup-betterbird.sh) |
| `whatsapp-native` | WhatsApp Web as a Chromium web app: tray supervisor (login starts hidden in the tray, menu opens directly), silent notifications, close-to-tray, no menu bar, no shortcut, login autostart | [README](code/modules/Apps/whatsapp-native/README.md) |
| `superfile` | SuperFile terminal file manager; the system default file manager is left unchanged | [README](code/modules/Apps/superfile/README.md) |
| `luciole` | Luciole native Wayland file manager: default for folders, Open file location and Open/Save dialogs, seeded settings, palette follows the Omarchy theme | [README](code/modules/Apps/luciole/README.md) |
| `zen` | Zen Browser, seeded extensions and theme | [README](code/modules/Apps/zen/README.md) |
| `keepassxc` | KeePassXC password manager + browser integration (Leaves Omarchy's keyring intact) | [README](code/modules/Apps/keepassxc/README.md) |
| `apps` | The TUIs of `code/modules/TUIs/`, reinstallable from a backup selection | [README](code/modules/Apps/README.md) · [TUIs](code/modules/TUIs/README.md) |

The tables below follow the TUI's Setup folders: each heading is one of them.

### mosquito

| Module | Installs | Doc |
|---|---|---|
| `ableton-move-manager` | Ableton Move → Live → Bitwig conversion (MIDI export, native Omarchy prompts) | [README](code/modules/mosquito/move-manager/README.md) |
| `audio-stack` (folder) | APM/yabridge, Mixbay, Levels Guard, live mode, PipeWire Settings — Enter installs/removes all five | [stack](code/modules/mosquito/audio-stack/README.md) |
| `audio-plugin-manager` | Audio Plugin Manager (Wine/yabridge plugins) | [README](code/modules/mosquito/audio-stack/apm/README.md) |
| `mixbay` | USB audio bay (EVO 8/4, SSL 12 via douze, RME/ESI ALSA, beta interfaces) + default audio foundation (PipeWire/udev/rate) | [README](code/modules/mosquito/audio-stack/mixbay/README.md) |
| `levels-guard` | Native audio panel + media-key guard + default-output pin | [stack](code/modules/mosquito/audio-stack/README.md) |
| `mosquito.jamjamjam` | Real-time key/BPM/chord detection with a fretboard and tuner | [README](code/modules/mosquito/jamjamjam/README.md) |
| `live-mode` | A thermal/perf session mode: app closing, gaps, routing, package fence | [README](code/modules/mosquito/audio-stack/live-mode/README.md) |
| `mega-caffeine` | Coffee mode: laptop closed without sleeping, red tint, natural-language durations | [README](code/modules/mosquito/mega-caffeine/README.md) |
| `keybindings` | mosquitOmarchy-managed `SUPER` bindings in a reversible `bindings.lua` block | [README](code/main%20tui/README.md#keybindings) |

### Plugins

The project's own layer: the manager itself, and the desktop-hardware modules.

| Module | Installs | Doc |
|---|---|---|
| `battery-management` | Profile-colored battery icon/panel; replaces the stock power widget in place | [README](code/modules/Plugins/battery-management/README.md) |
| `omaskpinpass` | SSH askpass + GnuPG pinentry plugins and binaries, built per-user (installs Rust/Cargo if missing); configures SSH askpass and GPG agent | [installer](code/modules/Plugins/omaskpinpass/setup-omaskpinpass.sh) |
| `downloads` | Omarchy Downloads popup + `SUPER+ALT+D` binding | [installer](code/modules/Plugins/omarchy-downloads/setup-omarchy-downloads.sh) |
| `taskq` | TaskQ deadline widget | [GitHub](https://github.com/sendaljpt/taskq) |
| `process-killer` | Omarchy process-killer widget | [GitHub](https://github.com/BeresN/omarchy-process-killer) |
| `better-pip` | Mosquito Better PiP — picture-in-picture windows as plain floating windows: aspect ratio kept, grabbable border, idle inhibitor while open | [installer](code/modules/Plugins/better-pip/setup-better-pip.sh) |
| `mosquitomarchy` | This TUI (built from the Go sources in the repo), its dispatcher, menu entry, float rule and post-boot hook; first launch offers the optional `SUPER+ALT+M` shortcut | [README](code/main%20tui/README.md) |
| `mosquitomarchy-update` | The update watchdog (scripts repo first, then Omarchy) | [README](code/main%20tui/update/README.md) |
| `touchpad` | Touchpad acceleration, sensitivity, scroll factor, and optional kinetic scrolling | [notes](code/modules/Plugins/touchpad/touchpad.md) |
| `reboot-into-windows` | System menu entry: find the UEFI Windows Boot Manager, 15 s yes/no countdown, arm BootNext for the next boot only, reboot | [README](code/modules/Plugins/reboot-into-windows/README.md) |

Folder layout and the module that was removed live in the
[Plugins README](code/modules/Plugins/README.md). In short: **Pocket** was removed
(`omarchy plugin remove jrmmhm.pocket --yes` on a machine that still has it).

### Themes

| Module | Installs | Doc |
|---|---|---|
| `achraf67` | An Omarchy theme built from an image in `Themes/Wallpapers/` | [README](code/modules/Themes/README.md) |

### Language models

| Module | Installs | Doc |
|---|---|---|
| `remove-ai` | Re-enables (Setup) or removes (Uninstall) Omarchy's own agentic parts | — |

### VMs

| Module | Installs | Doc |
|---|---|---|
| `windows-vm` | Windows 11 in Docker over RDP; installs the VM itself if absent | [README](code/modules/VMs/windows-vm/README.md) |
| `omarchy-vm` | Omarchy in QEMU/KVM from the official ISO | [README](code/modules/VMs/omarchy-vm/README.md) |

### Entries

`TUIs` and `Fixes` are entry-backed: each file or folder is its own selectable
item rather than a single module. See [code/modules/TUIs/README.md](code/modules/TUIs/README.md)
and [code/modules/Fixes/README.md](code/modules/Fixes/README.md).

**audio-stack** is a folder row under *mosquito*, not a module of its own: Enter installs or
removes all five components, while Left/Right folds the folder and each child stays selectable.

**Creating a theme from an image** is not in the tables either, and not in Setup either: it is a
row on the [TUI's main menu](code/main%20tui/README.md), right after Keybindings,
because it creates a theme rather than installing a module. See
[code/modules/Themes/README.md](code/modules/Themes/README.md).

## Commands

### `mosquitomarchy-setup.sh`

The orchestrator. It offers backup/restore, then installs modules, then reports.

```bash
./mosquitomarchy-setup.sh                    # interactive
./mosquitomarchy-setup.sh -y                 # defaults
./mosquitomarchy-setup.sh --status           # report only
./mosquitomarchy-setup.sh --update -y        # also re-run the already-OK modules
./mosquitomarchy-setup.sh --backup           # dated backup, then exit
./mosquitomarchy-setup.sh --list             # list existing backups
./mosquitomarchy-setup.sh --restore[=FILE]   # restore one
./mosquitomarchy-setup.sh --uninstall [-y] [--purge]   # per-module removal
./mosquitomarchy-setup.sh --include=MODULE   # re-offer a module you removed
./mosquitomarchy-setup.sh --update-repo      # git pull the scripts
```

**Backup.** Each is `mosquitomarchy-backups/mosquitomarchy-backup-<timestamp>.tar.gz` (next to the repo): Hyprland and
app configs, the Zen profile (extensions, theme and the browser's own settings — browsing
data is deliberately excluded), package lists, the app selection, and a `RESTORE.md`. With
`--backup` the archive is then encrypted in place with AES-256 (gpg, file level, no sudo)
and the passphrase is asked through a hidden prompt. Module scripts install their own
missing runtime packages when they run; there is no global dependency manifest.

Plugin folders are **offered, never automatic**: the audio plugin manager owns that path, so
the backup asks the manager where the folder is, shows the folder, file count and size, and
archives it only if you agree. `-y` records the cheap inventory instead of several GB of
files; use `--vst-backup=full` to include them. On restore, a folder that moved since the
backup is deployed into the location the manager points at now, after asking.

In the interactive backup, KeePassXC, Zen and REAPER settings are included only when the
corresponding app is selected in *Packages, Themes & tweaks*; deselecting an app removes its
settings from that backup, and reselecting it restores its saved setting choice. VST *full files*
is available only while the Audio Plugin Manager is selected; otherwise VST offers list-only or
no backup. *Preinstalls* mirror the stock Omarchy apps: Uninstall lists the ones present (it
is where they are removed), and this page lists only the present ones too, as an exclusion
list — untick a stock app (a package, or a launcher a fresh install ships — Game Vibes,
Google, ChatGPT, Discord, …) and a restore removes it. Absent ones are not listed: there is
nothing for a restore to remove. The *remove omarchy's agentic stuff* row strips
Omarchy's agents and AI-diagnosis toasts when the backup is restored.

**Uninstall** removes wrappers, menu entries, `omarchy-menu.jsonc` blocks, user units, custom
plugins, Hyprland bindings and the theme. Personal data (`~/VST`, `~/.config/windows`)
is **kept** unless you add `--purge`. Uninstalled modules are remembered so they
are not re-proposed; `--include=MODULE` brings one back. System parts (packages, udev,
sudoers) need `sudo bash ./mosquitomarchy-setup.sh --uninstall -y`.

**Updates** are strictly `git pull --ff-only`, never `reset --hard`, `clean` or `rebase`, so
untracked files next to the scripts are never touched. The check runs on every launch and
once per boot, and always *before* pending Omarchy updates. An update re-applies every
module whose files changed — including `mosquitomarchy` itself, so the TUI is rebuilt
from the new sources (a `pull` alone never rebuilds anything).

**Removing the manager completely** (for a clean retest, from a terminal):

```bash
# 1. close the TUI if it is open, then remove the manager itself:
~/.local/bin/mosquitomarchy-actions uninstall mosquitomarchy
# 2. clear its memory (first-run marker, tree cache, uninstalled-modules list):
rm -rf ~/.local/state/mosquitomarchy ~/.cache/mosquitomarchy
rm -f ~/.local/state/omarchy-custom-scripts/excluded
```

The backend call removes the binaries, the dispatcher, the menu entry, the hook and
the float rule (plugins and apps stay — they have their own uninstall rows). The
`rm` lines clear the first-run marker, the tree cache and the uninstalled-modules
memory, so the next `./bootstrap.sh` starts from zero.

### `archive-mosquitomarchy.sh`

Builds an archive in your home folder by default. The first menu option lets you
enter a destination folder, then choose `complete` (tracked, untracked and ignored
files) or `source` (tracked source only). When you start a complete archive,
you can include the Ableton, Bitwig, DaVinci and Guitar Pro installer files
(excluded by default), then choose whether to include logs. Both types exclude `.local`, `PATCH`,
password databases, generated machine lists and nested archives. The script
shows a progress bar, verifies the result and checks free space before writing.

```bash
./archive-mosquitomarchy.sh              # menu: choose a type, then build
./archive-mosquitomarchy.sh --list       # what would go in, writes nothing
./archive-mosquitomarchy.sh --type=source
./archive-mosquitomarchy.sh --out=DIR
./archive-mosquitomarchy.sh --type=complete --installers --logs
./archive-mosquitomarchy.sh --type=complete --no-installers --no-logs
```

The output name includes the time, so another archive made the same day will
not overwrite it. `complete` includes large ignored installers; check its size
and available disk space with `--type=complete --list` first.

A release replaces the bootstrap pipe — extract it, `./bootstrap.sh --init-git` to make
self-update work, then `./bootstrap.sh`.

## Large installers

**You bring these yourself.** None of them can be fetched automatically: Bitwig
and Ableton are behind account logins, and a multi-GB zip has no business in a
git clone. The clean technique: download every installer you want, drop them
all in `~/Downloads`, then run `./bootstrap.sh` — it lists everything it found
and asks once before moving anything; saying no leaves every file where it is.
Accepted files go into their module folder (never overwriting an existing one),
and it tells you which Setup rows stay greyed out. You can also drop
a file straight into its module folder; each module looks for its installer
**where its own script lives** and says which file it expects when it is
missing.

A missing file is a fact about the machine, not a failed install: the module
that needs it stays visible in Setup but **greyed out**, and pressing Enter on
it says which file to put where instead of starting something that cannot
finish. Drop the file in (or re-run bootstrap with it in `~/Downloads`), and
the row comes back on its own.

Also not in the repo:

| App | File | Get it |
|---|---|---|
| Ableton Live (Wine) | `install-ableton-latest.run` (installs Ableton) | [releases](https://github.com/shibco/ableton-linux/releases/latest) |
| Ableton Live (Wine) | `ableton_live_suite_*.zip` or `_intro_*.zip` | [ableton.com](https://www.ableton.com/en/download/) (account needed) |
| Ableton Live Suite 12.4.7 (Native) | `Push3-RecoveryImage-2.4.7.zip` + `ableton_live_suite_12.4.7_64.zip` — downloaded automatically if absent | [upstream README](https://github.com/velkajelka/linux-native-ableton#install) |
| Bitwig Studio | `bitwig-studio-*.deb`, version pinned by the module | [bitwig.com](https://www.bitwig.com/download/) |
| DaVinci Resolve | `DaVinci_Resolve_*_Linux.zip` (~7 GB) | [Blackmagic](https://www.blackmagicdesign.com/support/family/davinci-resolve-and-fusion) |
| SpektraFilm OFX | `spektrafilm*.zip` (any version) | [spektrafilm.114c.de](https://downloads.spektrafilm.114c.de/latest/spektrafilm-OFX-linux.zip) |
| Guitar Pro 8 | `guitar-pro-8-setup.exe` | [downloads](https://downloads.guitar-pro.com/gp8/stable/guitar-pro-8-setup.exe) |

## Layout

```
mosquitOmarchy/
├── bootstrap.sh              # clone + setup entry point
├── mosquitomarchy-setup.sh   # the orchestrator
├── VERSION                   # the single source of the version below
└── code/
    ├── modules/
    │   ├── Apps/             # one folder per desktop app
    │   ├── TUIs/             # one setup-<name>.sh per terminal tool
    │   ├── Plugins/          # shell plugins: battery-management, touchpad, ...
    │   ├── Fixes/            # small idempotent repairs
    │   ├── Tweaks/           # optional preference changes (never auto-applied)
    │   ├── Themes/           # theme generator + wallpapers
    │   ├── VMs/              # windows-vm/, omarchy-vm/
    │   └── mosquito/         # mosquito tools: audio-stack, jamjamjam, move-manager, ...
    ├── main tui/             # the manager TUI + backend + update/ + go/ + addons/ (emoticon is the tracked example)
    ├── lib/                  # shared helpers, tui-kit/ (the Go component library)
    ├── tests/                # standalone regression tests (Wine window matcher, ...)
    └── dev/                  # development helpers (module size manifest)
```

Each script resolves its resources from its own directory, so moving a whole directory does
not break its paths.

## Web app browser

The mosquito web apps (Move Manager, Schwung Manager, OscMix Web, WhatsApp) run in a
Chromium-based browser. **Extras → Web app browser** picks which one; with no explicit choice
they follow Omarchy's own rule — the default browser when it is Chromium-based, otherwise
Chrome. The choice is one file (`~/.config/mosquitomarchy/webapp-browser`) read by the shared
resolver in [`code/lib/webapp-browser.bash`](code/lib/webapp-browser.bash), so switching a
browser needs no profile copy: the dedicated profiles are plain Chromium profiles and are
reused in place.

## Addons

Addons live in `code/main tui/addons/` (user-owned; `emoticon` is the tracked example, all others are gitignored) and are managed from
**Extras → Addons** in the TUI: category groups, tick/untick, then a Yes/No confirmation
listing the additions and removals. An addon is a folder with `addon.conf`
(`NAME`, `CATEGORY`, `DESCRIPTION`, `ENABLED`), `install.sh` and an optional
`remove.sh`. Every mosquitOmarchy update re-applies the addons installed before it.
`emoticon` is the tracked example (`Themes`): see
[`code/main tui/README.md`](code/main%20tui/README.md#addons).

## Versions

Every version shown in a TUI is the version of the **script**, never of the application it
installs. For example, a module version identifies the mosquitOmarchy installer, not the
application it installs; it is what "check for updates" acts on.

Each script has its own line in [`VERSIONS`](VERSIONS), read by `module_version()`:
modules, fixes, tweaks and TUI rows each carry their own real version. The root
[`VERSION`](VERSION) file is only the manager/TUI version (read from the file; kept in
sync with the `mosquitomarchy` line in `VERSIONS`), injected into `mosquitomarchy-tui` at
build time; `mosquito-mixbay-tui` takes its version from its own `mixbay` line in
`VERSIONS`. Rows with no script (stock/created themes) fall back to the `default` line
in `VERSIONS`.

`VERSIONS` is the single list — nothing else carries a copy of these numbers. Versions
bump automatically on commit through `.githooks/post-commit` (run
`git config core.hooksPath .githooks` once per clone; `bootstrap.sh` does it too): the
hook maps the committed paths to script ids, bumps only the affected lines and amends
the commit so the bump lands in the same commit. A normal commit
is a **patch** (`1.0.2` → `1.0.3`); `feat:` / `minor:` bumps **minor**
(`1.0.2` → `1.1.0`); `major:` / `breaking:` / `feat!:` / `BREAKING CHANGE:` bumps
**major** (`1.0.2` → `2.0.0`). A `Version-Bump: major|minor|patch` trailer overrides the
subject. Hand-edit `VERSIONS` only to add a new script id, never to bump existing ones.
The maturity shown follows the script's state: 1.x for a
stable, feature-rich installer, 0.9 for one still awaiting real-hardware/user verification
(live-mode, douze, spektrafilm), 0.0–0.2 for beta or brand-new scripts
(touchpad is v0.0.2 "MEGA BETA", Ableton Move v0.6, ableton-native 0.2,
strata 0.1). Two different numbers describe two different scripts, not two different
installations; the comparison that matters for the update zone is still against GitHub.

## After the install

1. **Omarchy VM** — create it from **Omarchy menu → Setup → Omarchy VM** (new
   VMs enable VirGL 3D by default). Each
   VM gets its own host folder, **`~/VMs/<name>/shared folder`**, mounted in the guest
   at **`/mnt/host`**. Finish the guest side once, inside the VM:

   ```bash
   mkdir -p ~/VMs
   curl -sf --retry 3 http://10.0.2.2:7789/share -o ~/VMs/omarchy-vm-share
   sudo bash ~/VMs/omarchy-vm-share --install
   ```

   This mounts the shared folder, installs its boot unit and the clipboard
   agent. The downloaded helper is copied to `/usr/local/bin` and can be
   deleted. Until it has run, the launcher shows a notification and a link to
   <https://github.com/kepalegars/mosquitOmarchy>; the exact commands are in
   [`code/modules/VMs/omarchy-vm/README.md`](code/modules/VMs/omarchy-vm/README.md).

2. **Windows VM** — inside the guest, open `\\host.lan\Data` and run `install.bat` once.
   The module does the host side itself.
3. **Windows plugins** — install them into the shared VST root so every DAW sees them, or
   into a Wine prefix. One install in the shared root is visible everywhere.
4. `./code/modules/mosquito/audio-stack/apm/setup-yabridge.sh --tweaks` after each new plugin.
5. iLok licenses are activated per Wine prefix; reconnect if you just joined `realtime`.
6. Ableton Live: first-time ASIO / PipeASIO configuration under *Settings → Audio*.

## License

See [`LICENSE`](LICENSE).

> **Admin only** — [mosquitOmarchy archive cloud](https://kdrive.infomaniak.com/app/share/1099475/377fc533-3661-4242-88ef-be2343e88a0a) (direct access from the GitHub repo).
