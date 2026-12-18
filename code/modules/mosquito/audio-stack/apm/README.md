# Audio Plugin Manager + wine/yabridge stack

> **Omarchy only.** Built for and tested on Omarchy (Arch + Hyprland). It uses `hyprctl`,
> Omarchy menu widgets and the Omarchy launcher; not portable as-is.

Two things live here:

1. the **mosquito Audio Plugin Manager** — Windows VSTs *and* native Linux plugins, install /
   uninstall / fixes / standalone launch;
2. the **wine/yabridge stack** it sits on — packages, standard plugin folders, per-vendor
   precautions.

**Bitwig and REAPER are not installed here.** They have their own folders and installers
(`../bitwig/`, `../reaper/`) and are driven from the `audio` orchestrator module.

## Contents

- [Before reporting a failed install](#before-reporting-a-failed-install)
- [The stack — setup-yabridge.sh](#the-stack--setup-audio-stacksh)
- [Plugin folders and vendor data](#plugin-folders-and-vendor-data)
- [The manager](#the-manager)
- [Prefixes, and which one a DAW must use](#prefixes-and-which-one-a-daw-must-use)
- [The two universes](#the-two-universes)
- [Where DAWs must look](#where-daws-must-look)
- [First launch](#first-launch)
- [The plugin list](#the-plugin-list)
- [Launch an executable in the default prefix](#launch-an-executable-in-the-default-prefix)
- [Plugin fixes](#plugin-fixes)
- [Known traps](#known-traps)
- [Settings](#settings)
- [Cleanup inconsistencies](#cleanup-inconsistencies)
- [Wine menu cleanup](#wine-menu-cleanup)
- [Install the manager](#install-the-manager)

## Before reporting a failed install

Read [`PLUGIN-TESTS.md`](PLUGIN-TESTS.md) — a ProtonDB-style registry, one block per plugin:
version, ✅/⚠️/❌, and any special treatment it needs. Several plugins are known to need
something before they will work, and that is recorded there.

## The yabridge foundation — `setup-yabridge.sh`

Every step is detected and idempotent.

1. **Packages** — `[multilib]`, wine-staging, yabridge, yabridgectl, meson + ninja (the
   runtime is built from master), realtime-privileges, winetricks, the `realtime` group
2. **Plugin folders** — the wine prefix's standard install folders, yabridgectl
   registration, `yabridge-autosync` units, and the native search paths (`VST_PATH`,
   `VST3_PATH`, `CLAP_PATH`, `LV2_PATH` in `~/.config/environment.d`). Nothing is linked or
   relocated: every host already scans these paths.
3. **Per-vendor precautions** — applies only what concerns installed plugins
4. **Wine menu cleanup** — drops the `Uninstall` / `Manual` launcher entries Windows plugin
   installers publish

The Audio Plugin Manager itself is deployed by
[`setup-audio-plugin-manager.sh`](#install-the-manager), which reuses steps 1–2 via
`--packages`.

```bash
code/modules/mosquito/audio-stack/apm/setup-yabridge.sh              # interactive
code/modules/mosquito/audio-stack/apm/setup-yabridge.sh -y           # defaults
code/modules/mosquito/audio-stack/apm/setup-yabridge.sh --packages   # steps 1–2 only
code/modules/mosquito/audio-stack/apm/setup-yabridge.sh --tweaks     # step 3 only — after each new plugin
code/modules/mosquito/audio-stack/apm/setup-yabridge.sh --dry-run
code/modules/mosquito/audio-stack/apm/setup-yabridge.sh --vst-sync
code/modules/mosquito/audio-stack/apm/setup-yabridge.sh --vst-status
code/modules/mosquito/audio-stack/apm/setup-yabridge.sh --wine-menu   # step 4 only
```

### Per-vendor precautions (step 3)

| Vendor | Precaution |
|---|---|
| Xfer Serum | tooltips off. `gdiplus` and the `d2d1` override are no longer applied automatically: they are global and can break other plugins; use them manually only if the GUI is broken |
| FabFilter | group `"fabfilter"` — inter-plugin communication, VST2 |
| Arturia / Kick 2 / The Drop | `HideWineExports`; Bitwig sandbox recommended |
| MeldaProduction | disable GPU rendering in each plugin |
| ujam / Gorilla Engine / Loopcloud | `disable_pipes = true` |
| KiloHearts | fd leak esync → `WINEESYNC=0` or fsync |
| Spitfire Audio | reinstall in a clean prefix on sample errors |
| iZotope / D16 | activation is impossible under wine |
| Waves | stay on V12; V13+ is unstable under the bridge |
| sforzando | known graphical refresh problem |
| Tokyo Dawn / Voxengo | linear / radial knobs mode |
| Applied Acoustics | `hide_daw = true` — crashes Bitwig otherwise |
| Sonible (JUCE8) | black GUI; winetricks `vcrun6sp6 w_workaround_wine_bug-50894` |
| Scaler | software rendering if the GUI stays black |
| Softube / Plugin Alliance | black GUI is standard; install via `wine msiexec /i` |

`gdiplus`, the `d2d1` DLL override, and `editor_force_dnd` were removed from the automatic fixes: they are no longer needed, are prefix-wide, can break plugins that work without them, and `editor_force_dnd` breaks file drag-and-drop into REAPER. Apply them by hand only for a plugin that specifically needs them.

Re-run `--tweaks` after every new plugin.

## Plugin folders and vendor data

There is no custom plugin store. A Windows plugin is installed into the wine prefix made for
it (`~/.wine-vst`), in the folders a Windows installer uses by default:

| Format | Path inside the prefix |
|---|---|
| VST3 | `Program Files/Common Files/VST3` |
| CLAP | `Program Files/Common Files/CLAP` |
| VST2 | `Program Files/Steinberg/VSTPlugins` |

32-bit installers target `Program Files (x86)`; those folders are symlinks to the same three
canonical folders, so both layouts hold the same files. `yabridgectl` registers the canonical
folders and writes Linux chainloaders under `~/.vst3/yabridge`, `~/.clap/yabridge` and
`~/.vst/yabridge`. Native Linux plugins (VST2/VST3/CLAP/LV2) live directly in `~/.vst`,
`~/.vst3`, `~/.clap` and `~/.lv2`. Every host scans those standard paths, so no DAW needs a
plugin-folder setting and no symlink farm is involved.

### A plugin runs in the prefix it was installed in

A Windows plugin is **not self-contained**. Several vendors ship a thin loader next to the real
code, and the real code lives at a path compiled into the binary, or in a registry key:

- **Kilohearts** — every `kHs*.vst3` is a ~240 KB stub that calls `LoadLibrary` for
  `HeartCore`, a 74 MB DLL the installer drops under `ProgramData/Kilohearts`.
- **iZotope** — the bundles read `Cores/` and `Presets/` from `Program Files/iZotope` and
  report them missing when the path is absent.
- **Sonible** — the analyser reads per-product neural models under `Common Files/sonible`.
- **Arturia** — resources live under `ProgramData/Arturia/<Product>`, with the path stored in
  `HKLM\Software\Arturia`.

yabridge starts the plugin from the bundle's real path inside `~/.wine-vst`, so it runs in the
prefix where the installer wrote those files and registry keys. That is why there is nothing to
mirror: a plugin runs where it was installed. Installing it in a different prefix is a
different install.

A plugin folder may also carry non-plugin dependency DLLs (Sonible ships
`sonible_onnxruntime_v1-15-1.dll` beside its VST3s). yabridge's `sync` puts a Windows plugin
inside `Contents/x86_64-win/` and loads it there; the manager links such a sibling DLL next to
the file yabridge loads so the PE import table resolves. Plugins that import only Wine builtins
are untouched.

### Local patches on top of upstream yabridge

The runtime is built from upstream `master`, so any fix we need before it lands lives in
`patches/*.patch`. Every build resets the clone, applies each patch that still applies (one that
doesn't is skipped with a warning rather than failing the build), and records a hash of the patch
set in `yabridge-driver.json` — so editing or adding a patch triggers a rebuild on the next
`yabridge-ensure`, and a machine that already has the patched build is left alone.

`patches/yabridge-popup-menus.patch` is upstream PR #544: a `WH_CBT` hook clears `WS_SYSMENU`
from captionless, non-resizable popup windows so Wine maps them as override-redirect instead of
letting the window manager grab them. Without it, plugin preset/context menus (Valhalla, JUCE,
Toontrack) open as managed windows on Hyprland and KWin: the menu loses its mouse grab, so
hovering no longer moves the selection and only the arrow keys work. `YABRIDGE_NO_POPUP_FIX=1`
disables the hook for one host. Drop the patch file once the PR is merged and released.

## The manager

Renamed from "VST Manager" when it started handling both plugin universes. `Installed
plugins`, `Install a plugin from file`, `Uninstall a plugin`, `Plugin fixes`, `Cleanup
inconsistencies` and `Launch a standalone executable` are common to both and sit on the first
menu. `Windows VST Plugins (Wine)` is a submenu for the Wine-only leftovers — prefix
management, executable visibility, the Hide VST2 / Hide 32-bit filters.

| Binary | Role |
|---|---|
| `mosquito-audio-plugin-manager` | dispatcher. No arguments = the TUI; `status`, `install`, `launch` run one step |
| `mosquito-audio-plugin-manager-tui` | the compiled Go/Bubble Tea interface — the only interface |
| `mosquito-audio-plugin-manager-actions` | the non-interactive backend the TUI calls |

```bash
mosquito-audio-plugin-manager                  # interactive
mosquito-audio-plugin-manager status           # one-shot report, no UI
mosquito-audio-plugin-manager install foo.exe
mosquito-audio-plugin-manager launch foo.exe
```

All the logic lives in `lib-audio-plugin-manager-core.sh` and the
`lib-audio-plugin-manager-*.sh` parts it sources, shared by the TUI and the backend so
they cannot disagree. Shared paths (prefix, VST roots, state, quarantine) come from
`apm-paths.bash`, sourced by the core, the setup scripts and the DAW runtime wrappers;
`VST_STATE_DIR` (or `APM_WINE_PREFIX` / `MOSQUITOMARCHY_VST_PREFIX`) overrides the
defaults. The TUI execs in place from a terminal, or opens its own window
(foot, else xterm) when launched from a menu.

A **machine-scoped state log**, `$XDG_STATE_HOME/audio-plugin-manager/audio-plugin-manager-state.json`
(default `~/.local/state/audio-plugin-manager/`), records what was installed, its prefix and its
move history. Older state next to the repo checkout is migrated once on first use. Writes are
serialized with `flock` on `.state.lock` in the same folder. Copied to another machine the log
is ignored and reinitialised; it is git-ignored.

Native Windows apps (`iexplore`, `wmplayer`, `wordpad`, `edge`, `webview2`…) and uninstallers are
never offered as plugins.

## Prefixes, and which one a DAW must use

There are three prefixes on a typical machine, and they are **not** interchangeable:

| Prefix | Belongs to | Wine build |
|---|---|---|
| `~/.wine-vst` | the plugin manager — where Windows plugins are installed | patched `wine-d2d1-nspa` (DComp) |
| `~/.wine-ableton` | Ableton Live | stock `wine-staging` |
| `~/.wine` | **games** — DXVK, winetricks | stock `wine-staging` |

### A plugin is not prefix-independent

This is the single most important thing to know about this stack, and it is not a Wine
limitation. A Windows plugin bundle is not self-contained: its loader hands its vendor's shared
DLL to `LoadLibrary` by name, at a path compiled into the binary. Run the host under a prefix
that lacks those and the plugin reports its own data missing — *"Could not load HeartCore"*,
*"missing impulse response files"* — while the plugin files themselves are perfectly fine in the
prefix's standard folder. Only the registry entry or the prefix-internal path carries the answer.

### A DAW that runs under the wrong prefix will abort

yabridge's Wine host process can die during start-up, and when it does yabridge does what its
own source says it does: the blocking `accept()` has no cancellation, so it calls
`std::terminate()` and takes the whole DAW with it. A REAPER project can die that way.

The trigger seen in practice: the patched wine first on `PATH` while `WINEPREFIX` was unset, so
REAPER fell through to `~/.wine` — the **gaming** prefix, last initialised by stock
wine-staging. Wine answers a version switch by rewriting every builtin DLL (`wineboot -u`), and
yabridge's host died inside that. 61 of the 63 aborts in that window were REAPER's plugin
scanner, one process per wrapped plugin, every one identical.

So `~/.local/bin/reaper-launch` and `~/.local/bin/bitwig-studio` **pin `WINEPREFIX`** rather than
leaving it to the environment, and both wrappers are generated from
`code/lib/wine-runtime-daw.bash`. If you hand-edit one and drop the export, the crash comes
back. `~/.wine` stays the gaming prefix, which is what it was created for.

> **Do not merge the prefixes into one.** Serum 2's DirectComposition editor needs the patched
> build; DXVK and winetricks need stock. One prefix means one Wine build, so you would trade a
> REAPER abort for either a Serum 2 crash or broken games. Windows plugins live in `~/.wine-vst`,
> which keeps that build dedicated to them.

### Which runtime a DAW needs

A wine VST3 editor that builds a DirectComposition surface — Serum 2 — **cannot be created under
stock wine-staging**; it dies during editor creation. Only the patched fork has working DComp, so
a DAW launched with the system wine cannot open that editor even though the plugin is installed
and yabridged correctly. This was hand-fixed once in `~/.local/bin/reaper`, a wrapper nothing
launched, while the desktop entry pointed somewhere else — so the fix looked applied and was
not. Both launchers are generated now.

### Naming the plugin behind a Wine host crash (crash watch)

When a bridged Windows plugin kills its yabridge Wine host, yabridge writes a line containing
`The Wine host process has exited unexpectedly` to the log named by `YABRIDGE_DEBUG_FILE`. APM's
generated DAW wrappers (`~/.local/bin/reaper-launch`, `~/.local/bin/bitwig-studio`,
`~/.local/bin/ableton-live-native`) export
`YABRIDGE_DEBUG_FILE=$HOME/.local/state/audio-plugin-manager/yabridge.log` before starting the
DAW, so the host that died is attributed to its plugin: the `[<plugin>-<instance>]` tag is split
at the last `-` (plugin names themselves may contain `-`), and a missing or unparseable tag is
counted as `unknown plugin`. Only the newest 8 MiB of the log are read, so a huge log does not
slow the manager down.

The crash count appears beside the plugin in the plugin list and in its `i` detail popup.
Settings has a row to turn the log on/off (the wrapper reads the preference at launch, so
already-open DAWs keep their setting) and a row to clear
`~/.local/state/audio-plugin-manager/yabridge.log`.

**Wrapper-only:** the variable is exported by the generated wrappers above. A DAW started from a
hand-edited or third-party launcher that bypasses them loses the variable, so its crashes are
not recorded. The setup/apply step regenerates existing wrappers that lack the export.

## The two universes

**Windows VST, via Wine/yabridge** — installed by running its installer in a prefix. The
dedicated `~/.wine-vst` is created automatically when nothing is installed yet, or you can
choose a new `~/.wine-<name>`. Uninstalls **quarantine** rather than delete, into
`~/.cache/audio-plugin-manager-quarantine/` (an older `~/.cache/vst-quarantine/` tree is
still counted and emptied from Settings).

**Native Linux (LV2 / CLAP / native VST3)** — no Wine, no prefix, no bridge. Any host scans a
fixed set of folders at startup, so install/uninstall/enable-disable only ever means putting a
bundle where hosts look, or renaming it out of the way. Never a package operation, and no sudo
anywhere in the flow.

Scan and install roots are the standard **user** paths `~/.vst`, `~/.vst3`, `~/.clap`,
`~/.lv2` — this tool never installs into `/usr`. System paths are shown read-only in the list,
pointing you at `pacman` rather than acting on them.

yabridge's Linux wrappers for Windows plugins live in the `yabridge/` subfolder of those same
roots (`~/.vst3/yabridge`, `~/.clap/yabridge`, `~/.vst/yabridge`). They are not separate
plugins: each one already appears as its Windows original, so the native scan ignores them and
the `~/.vst/yabridge` chainloaders are skipped by the VST2 scan.

An LV2 folder only counts as a plugin if its `manifest.ttl` actually declares an `lv2:Plugin`
or a subclass, which is what excludes the spec bundles that ship with the `lv2` package itself
(`atom.lv2`, `core.lv2`…) and also end in `.lv2`.

## Where DAWs must look

Nothing per-DAW is required, and the manager never edits a DAW's config.

| DAW | Configuration |
|---|---|
| **REAPER** | nothing — REAPER scans `~/.vst`, `~/.vst3`, `/usr/lib/vst{,3}`, `/usr/local/lib/vst{,3}`, `~/.clap`, `~/.lv2` by default. The REAPER module ships its own `reaper.ini` with those paths. |
| **Ableton Live (Linux)** | nothing — native Live scans `~/.vst3` recursively and finds the yabridge wrappers there. VST2 is not supported by that build. |
| **Bitwig Studio** | nothing — Bitwig scans the same standard folders by default. |

Those paths hold both native plugins and the **yabridge chainloaders** `yabridgectl` writes, so
a native Linux host loads Windows plugins through them with no extra setup.

## First launch

On a machine with no preferences yet, a short wizard runs first:

1. **Confirmation** — explains that plugins live in the standard system folders and offers
   *Configure* (prepare yabridge) or *Skip*.
2. **yabridge** — the fixed runtime is built (meson/ninja installed if absent), the prefix's
   plugin folders are registered with `yabridgectl`, and the chainloaders are synced into
   `~/.vst*` and `~/.clap`. A failure is named with its log path instead of leaving the first
   install silently unbridged.

## The plugin list

One unified list, `[origin/format]  name` — `[vst/vst2]`, `[native/lv2]`. Plugins installed by a
Windows installer are grouped under their wine-program folder, with the same nesting as the
Uninstall screen.

- `s` cycles the sort (vendor / name / format / install date); the top line only names the
  current sort mode, all keys live in the bottom shortcut bar
- `shift+F` opens the live filter zone **above the bottom shortcut bar** (the same shape as
  mosquitOmarchy's Setup/Uninstall filter). Matching rows are flattened to `Vendor › Plugin`
  leaves, so a hit inside a closed folder is still visible. `F` or `Esc` closes and restores the
  full tree. The same search works in Uninstall, Launch a standalone executable and the
  Plugin-fixes chooser
- `Enter` or `Tab` toggles the highlighted plugin, or a whole folder row
- `←` `→` folds/unfolds the folder the cursor is in
- `i` shows a row's detail; a plugin killed by its yabridge Wine host also shows its crash
  count here (and beside the row), see *Naming the plugin behind a Wine host crash*
- leaving with changes prompts Save / Discard

A hidden plugin stays managed but is excluded from DAW scans: a `.hidden` filename suffix plus a
yabridge resync for VST, the `.disabled` suffix for native. Every host recognises the exact
`.lv2` / `.clap` / `.vst3` suffix when scanning, so the rename hides a bundle without touching
its contents, and dropping the suffix brings it back.

**Install a plugin from file** takes one picker and auto-detects: a `.exe`/`.msi` goes through
the wine-prefix wizard, while a raw bundle, a `.zip`/`.tar`/`.tar.gz`/`.tgz` or a Makeself `.run`
installs natively. A `.run` is opened as a payload, never executed: only plugin bundles inside it
are installed, not the vendor's `install.sh` and its desktop entries.
You do not say which kind it is up front. Archives are searched four levels deep for moveable
formats — `.lv2`, `.clap`, `.vst3` bundles **and Linux VST2 `.so` files** — and **every** plugin
found is installed (registering each in the log); a format already present is skipped so the
others still land. A bare `.so` counts as a plug-in only when it exports `VSTPluginMain` or
`GetPluginFactory`, so the copy of the same binary inside a VST3 bundle is not installed twice.
A Linux VST2 `.so` is grouped with the native plugins (`Native` folder), so a plugin shipped
as both VST2 and VST3 appears once with `so,vst3` in its format list instead of in two folders.
VST2 plug-ins keep their sibling `<name>.res` resource folder (skins, factory banks); older
`.so` files get their executable stack cleared when `patchelf` is available. Preset folders that
travel with the plug-in are copied under `$XDG_DATA_HOME/<name>/presets` and linked beside the
VST2 binary so the plug-in's browser finds them. An archive holding a Windows installer
(`.exe`/`.msi`) is refused **before anything is copied**: nothing is installed and the TUI says
to extract the archive and install the plugin manually — the manager cannot know which files an
installer would place where. A successful install confirms on the TUI's status line; nothing is
sent to the desktop notification daemon.

LV2 bundles read as plain folders to file explorers (superfile and Nautilus both show
`foo.lv2` as a directory), so if you enter one and pick anything inside, the install climbs
back up to the nearest `.lv2` / `.clap` / `.vst3` ancestor — innermost first — and installs
that bundle as a whole. Proven: `manifest.ttl` declares the plugin → the bundle lands in
`~/.lv2` (or `~/.clap` / `~/.vst3`) → uninstall quarantines the whole bundle cleanly, never
a stray file from inside it.

**Uninstall** is a multi-select — `Tab` to check several, `Enter` to remove them in one batch,
or `Enter` on a single row with nothing checked. Native bundles go to
`~/.cache/audio-plugin-manager-quarantine/<timestamp>-uninstall/`. Nothing is deleted.

**Hide VST2** / **Hide 32-bit** filter the list. Bitness is read with `file -b` on the `.dll`
(`PE32` = 32-bit, `PE32+` = 64-bit), so it is only meaningful for VST2 — a real VST3 bundle is a
directory.

## Launch an executable in the default prefix

*Windows VST Plugins → Launch an executable in the default prefix* runs a Windows program
inside the default wine prefix without going through a DAW. Two ways to pick the file:

- **Browse to a file…** — opens the file manager (nautilus/superfile/zenity, whichever the
  picker preference resolves to) so you can navigate the prefix's own filesystem. The file
  manager only *designates the file*: the manager stays on top and does the wine launch
  itself, so the program runs in the right prefix rather than whichever prefix the file
  manager happens to associate with `.exe`.
- **List the executables already in the prefix** — every `.exe` under the prefix's `drive_c`,
  excluding the emulated `windows/` system folder (on a real prefix that folder alone holds
  ~200 system exes), sorted by name with the folder path as the sub-line.

The default prefix is the same one installs target (see *Default wine prefix* in Settings).
The launched program's window is floated by the same Hyprland rule as a plugin editor.

A known plugin manager opened here (Kilohearts, Mercurial Tones Hub) takes the Kilohearts
route instead of being detached: a watcher waits for the window to close, then registers what
it installed. A WebView2 manager also gets a runtime linked into that prefix from one that
already has it, and `WEBVIEW2_BROWSER_EXECUTABLE_FOLDER` is set for the launch — a plugin MSI
never installs WebView2 itself. Without another prefix carrying the runtime, the manager still
launches but reports it missing.

While a manager is open, a new `.exe`/`.msi` appearing under the downloads folder is moved
out of its reach and run through the same install path as *Install a plugin from file*, so the
plugin files land in the standard plugin folders and are registered. Installers already present
when the manager opened are left alone; the close sweep still catches anything installed directly.

## Plugin fixes

Some Wine plugins misbehave under Hyprland in ways that are not the plugin's fault: the editor
window comes up unclickable, or its hover tooltips steal input. **Plugin fixes** asks which
plugin, then shows the catalog in two sections — generic fixes in their own folders, and
plugin-specific ones below a separator, grouped by **product name alone**. Those stay visible
for every plugin, since the same Wine issue shows up elsewhere.

`Tab` or `x` toggles, `Enter` applies the newly checked and removes the unchecked-but-applied
in one pass. Already-applied fixes are pre-checked, and the plugin chooser marks plugins that
carry at least one with an accent `●`.

A fix is recorded **per product, not per plugin file**, and the rules match the editor window's
*title* — the same window for a product's VST2 and VST3 copies — so one tick covers both formats
and you never apply it twice. Only a genuinely single-format fix (a patch rewriting a `.vst2`
binary) declares it, and its row is tagged `[VST2 only]` / `[VST3 only]` so the restriction is
visible rather than implied. `i` spells it out on the info popup.

Each fix is a marked, idempotent block in `~/.config/hypr/hyprland.lua`
(`-- >>> mosquito_fix_<id>` … `-- <<< mosquito_fix_<id>`), followed by `hyprctl reload`. The
applied state lives in `~/.config/audio-plugin-manager/fixes.json` and the Lua is always
regenerated from it, so re-applying never stacks duplicate rules and removing the last plugin
for a fix removes its block. The product list is deduplicated case-insensitively: a state that
drifted to both `CrispyTuner` and `crispytuner` collapses to one entry and one rule on the next
apply, and re-applying restores the product's own capitalisation.

| Fix | Default | Scope | What it does |
|---|---|---|---|
| Wine plugin GUI input | **on** | per plugin | Forces the editor window to float, stay unblurred and take XWayland input even when the plugin asks not to. Matched on the window **title** — these editors report an empty class, so a class rule is generic and hitless. |
| Install the Microsoft C++ runtime in the DAW prefixes | **on** | per plugin | Some plugins need a Microsoft DLL that Wine only stubs — smart:gate's only import that smartEQ4 does not have is `MSVCP140_ATOMIC_WAIT.dll`. Prefixes are detected, never assumed. |
| Ableton/Wine hover tooltips | on | once | Keeps the tooltip windows floating, unblurred, animation-free and unfocused, so hovering stops stealing input. Applied once, independent of the plugin. |
| Stop the cursor recentering | off | **global** | Hyprland 0.56.2 has **no per-window warp rule**, so this is a `cursor:no_warps` + `cursor:persistent_warps` **global** option. It affects every app, so it is never applied automatically — enable it only after confirming the recentering is Hyprland focus-warp and not Wine's own pointer handling. Tagged `[global]`. |

**The wine GUI-input fix is applied by default**, which it originally was not. It was only ever
applied to a fix that was *already* marked applied — so on a first install, nothing — and a
plugin that needs it, which is every wine editor opened under a window manager, never got it.
That is why the fixes page showed it unapplied and why *"does this plugin need fixes?"* kept
answering no for a plugin that did. A Settings row turns it off, and with it off nothing is
written without being asked.

The two filesystem/runtime fixes render **no window rule**, so `hyprland.lua` is left alone
instead of gaining an empty block. They act inside `fix_apply`.

### The offer at the end of an install is only made when there is something to offer

After a successful install the TUI may ask *"Plugin installed. Apply fixes for … now?"* — but
only when a real fix is **pending**. A plugin whose entire catalog is the input fix that applies
to every plugin anyway has, by then, already had it; the page would open to a single row that is
already ticked, and the question would read as *"this plugin needs fixes?"* for a plugin that
has nothing left to need. Already-applied fixes are not pending, and the always-applied input
fix does not count towards it.

Known plugins get their required fixes applied automatically on first install (the dependency
map is `known_plugin_fixes()` in the core lib), so a fresh install works out of the box.

`x` on the Uninstall screen opens the highlighted row's containing folder in the file manager.
The launcher warns once when it is not running under Hyprland, since the window rules and GUI
fixes are written for it.

## Known traps

Each of these was diagnosed on a real machine and cost real time. They are listed because the
symptom never points at the cause.

**A Wine installer/file chooser crashes when scrolling** — `hypr-kinetic-scroll` emits synthetic
momentum frames after the pointer leaves; while an installer creates and destroys chooser
windows, those frames can land on a dead window. The plugin has no wildcard class rule for
arbitrary `<installer>.exe` windows, so APM calls its Lua `disable_default()` for the duration of
the installer and `enable_default()` afterwards (also via an EXIT trap, so a killed install does
not leave it off). User per-app rules are preserved. No scroll workaround is needed once the
installer has closed.

**`yabridgectl sync` says "Found N leftover files … rerun with --prune"** — that is a warning,
not a VST2 failure. The listed files are dependency DLLs placed inside suite bundles (iZotope
`Meter Tap 3.dll`, Sonible's ONNX runtime…) precisely because yabridge would not resolve them
otherwise. `--prune` would delete them and break those suites, so APM does not use it. Check the
actual format line in `yabridgectl status`: `Arturia/Analog Lab V.dll :: VST2, 64-bit, synced`
means the VST2 is fine.

**Desktop or Start Menu shortcuts left by an installer** — Wine maps its Desktop to `$HOME`
here, so an installer with "create a desktop shortcut" checked leaves e.g. `~/Analog Lab V.lnk`
and `~/Analog Lab V.desktop`. Windows installers also drop Start Menu `.lnk` files (per-user and
all-users `ProgramData`): "Uninstall X", manuals, the standalone app. APM snapshots the desktop
and the Start Menu before/after an install and removes only the `.lnk`/`.desktop`/`.url` files
that install created — plus the vendor Start Menu folder it emptied. AAX copies are likewise deleted
after every install/uninstall (Pro Tools is not installed).

**A raw `X::` drive link is missing after cleanup** — expected. Wine recreates `X::` for every
block device on each start; they show as blank drive letters in some installers and cannot be
permanently removed from `dosdevices`. Cleanup therefore ignores them and only removes real
duplicate/broken drive letters. An installer that asks for a file may still show blank device
letters; that is Wine enumeration, not a leftover APM alias.

**"Could not load HeartCore"** — Kilohearts. Not a broken install, not a reinstall problem. The
`kHs*.vst3` are stubs that load a 74 MB DLL from `ProgramData/Kilohearts`, inside the prefix.
Running the DAW under a prefix that lacks it produces this. See *Prefixes*.

**"missing impulse response files"** — iZotope, in Ableton while fine in REAPER. Same class:
`Program Files/iZotope` is empty or absent in that prefix. Note that an **empty directory is not
a missing one** — an install that created the path and never filled it looks the same from the
outside.

**"One of the files this plug-in needs cannot be found, please reinstall"** — iZotope, and the
message is a lie about the cause. It is the plugin's own wording when its **registry**
`CorePath` is empty. Reinstalling cannot help, because the installer writes that key into the
prefix it is pointed at.

**A plugin that no DAW lists, but `regsvr32` loads fine** — a `LoadLibrary` test is not a
plugin test. It proves the image maps; it never instantiates the component class and never reads
a data file. The message only appears once the plugin is actually used.

**A repackaged plugin that will not load, in either VST2 or VST3** — check for mangled imports.
Some repacks rename Windows system DLLs and ship their own copies; if those copies are not
installed, the plugin cannot load. Look for imports that are not real DLL names.

**A scan that finds nothing and writes nothing** — check the date on Ableton's
`PluginScanDb.txt`. If it predates recent scans while `Preferences.cfg` is current, the
directory is writable and Ableton is finding nothing new. Empty a plugin's own data requirements
first: the failing vendor usually resolves its data through the registry, not the filesystem.

**`wine client error: version mismatch`** — a wineserver of a different build than your client
holds the prefix. Check what each running wineserver serves before killing anything; a stray
one on the wrong prefix is also the condition behind the REAPER abort above.

**A Hyprland rule that silently stopped applying** — check `hyprctl configerrors`. A Lua syntax
error anywhere in the config kills **every rule after it**, and the file looks fine everywhere
else. When injecting a block into a config from a shell script, never extract it by
pattern-matching comment markers: those same markers appear in the injecting script's own
`sed`/`grep` command, and the range ends there. Keep the block in its own file with no shell in
it, and verify the result parses before writing it.

## Settings

| Setting | Notes |
|---|---|
| **Default install file directory** | where the install picker starts. A preference only. |
| **Default wine prefix** | the prefix installs target and *Launch an executable* runs in. **Automatic** by default: a prefix that already owns plugins, else `~/.wine-vst`. Choosing a specific one is **confirmation-gated** with a warning — the manager's defaults keep plugin installs out of the prefix your regular Windows apps use, so pointing it at a shared prefix (`~/.wine`) makes plugin installers write there too. Existing plugins are never moved; only new installs follow. Can be set back to *Automatic*. |
| **Redundant wine drive letters** | a row on *Windows VST Plugins* shows only what the cleanup can actually fix: **duplicate letters** and **letters whose target is gone**. Raw-only `X::` links are ignored — Wine recreates one for every block device on each start (verified), so counting them made the dialog ask for a cleanup that could never converge. An **idle** wineserver is stopped automatically; a prefix with real clients (a DAW, a running plugin host) is reported as `N pending — close it first` instead of being skipped and then wrongly answered with "already clean". The cleanup also runs on the target prefix before and after every install. `c:`/`z:`, letters referenced by registry state, and all real data are kept. Removals are logged to `~/.config/audio-plugin-manager/drive-aliases.log`. |
| **Empty wine prefix temp folders** | a row directly under the drive-letter cleanup on *Windows VST Plugins*. Empties the contents of `<prefix>/drive_c/windows/temp` and each user's `AppData/Local/Temp` in every detected prefix; the folders themselves stay and nothing outside them is touched. Prefixes with a running client are skipped. Permanent (no quarantine), behind a confirmation, logged to `~/.config/audio-plugin-manager/prefix-temp-cleanup.log`. |
| **File picker** | superfile, or the native/zenity chain. Shared by both install flows. |
| **Plugin window handler** | `Classic (float + decorations)` or `Hyprland-managed`. Rewrites the **global** wine-editor window rules, so it is confirmation-gated; affects only windows opened from now on, and a per-plugin fix still overrides it. Also on `x` in the plugin list. |
| **Crash log (yabridge)** | Turns the generated DAW wrappers' `YABRIDGE_DEBUG_FILE` export on/off (read by the wrapper at launch, so no rewrite is needed and already-open DAWs keep their setting) and clears `~/.local/state/audio-plugin-manager/yabridge.log`. Counts appear in the plugin list and detail popup. **Only works for DAWs started through the generated wrappers** — a hand-edited launcher loses the variable. |
| **Rewrite applied fixes when installing** | when *On*, a fix **already applied** to that plugin is rewritten silently on each install (so a rule you hand-edited is restored). When *Off*, nothing is applied without being asked. Independent of the row below. |
| **Ask "apply fixes now?" after an install** | the *discovery* step for a newly-installed plugin: shows the fixes page for the freshly installed plugin — or the whole vendor category when the whole suite was installed. *No* only **skips opening the page**; it never undoes a fix that was already written by the row above. |
| **Rescan for untracked plugins** | re-runs the reconcile check that also runs once at startup. Native plugins need no equivalent — a directory scan is always current. |

A deployed `~/.config/audio-plugin-manager/README.md` mirrors the current settings and is
regenerated on every change.

## Cleanup inconsistencies

A confirm-gated, fully non-destructive pass that treats the log and the files as ground truth
without ever removing a real file or a log entry:

- **missing** plugins (tracked, file gone) are kept with an emptied file list, so the nag stops
  until you reinstall or remove them explicitly
- **untracked** files on disk are registered, so they show as installed and stop being offered
  as orphans
- a file tracked under several keys is reduced to its single best owner
- **dangling menu entries** — a generated `.desktop` whose `.exe` is gone — are removed, since
  the launcher could only fail

## Wine menu cleanup

Windows plugin installers write `Uninstall` / `Manual` shortcuts into their prefix's Start Menu,
and Wine republishes each as a launcher entry under `Wine / Programs / <vendor>` — the wrong
entry for something this module installs *and* uninstalls, sitting next to the
`vst-standalone-*.desktop` it publishes itself.

The cleanup runs after each install and uninstall, scoped to the one prefix that just ran, and
at the end of both setup scripts scoped to the prefixes this stack owns (`~/.wine-vst*`). It also
prunes the empty `.directory` publishers. `~/.wine` is never swept in bulk — that is where you run
your own Windows apps — and the `NoDisplay=true` file associations are never touched.

Full detail, and the standalone version: [`code/modules/Tweaks/tweak-wine-menu.sh`](../../../Tweaks/README.md).

## Install the manager

```bash
code/modules/mosquito/audio-stack/apm/setup-audio-plugin-manager.sh           # interactive
code/modules/mosquito/audio-stack/apm/setup-audio-plugin-manager.sh -y        # unattended
```

Deploys the dispatcher, the core and the compiled TUI to `~/.local/bin`, installs the icon, the
Hyprland float rule and APM's own `mosquito.audio-plugin-manager` overlay, and removes every pre-rename artifact
(the "VST Manager" binaries, desktop entry, icon and Hyprland block, and the older superseded
`vst-install` wrapper).
